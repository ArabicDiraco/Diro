import AuthenticLogin
import Foundation
#if canImport(Security)
import Security
#endif

/// "Log in with AUTHENTIC" for the Diro app, through the Diraco Pay backend.
///
/// The app never holds the AUTHENTIC client secret. Diraco Pay does, and offers three calls:
///
///     POST /api/app/authentic/start              -> {handle, requestId, appLink, displayCode, expiresAt}
///     POST /api/app/authentic/finish {handle}    -> {status} or, once, {status:"approved", token, expiresAt, user}
///     GET  /api/app/me  (Authorization: Bearer)  -> {id, email, displayName, ...}
///
/// `handle` is the app's proof for `finish`: keep it in memory only. The server checks the signed approval
/// (signature, client, request id, code) before it hands out the token. The return link
/// `diro://authentic/return?authentic_request=…&authentic_status=…` is only a hint to call `finish` now.
public struct DiracoPayAuthentic: Sendable {

    public struct Started: Decodable, Equatable, Sendable {
        public let handle: String
        public let requestId: String
        public let appLink: URL
        public let displayCode: String
        public let expiresAt: Date
    }

    /// A Diraco Pay session for this app, sent as `Authorization: Bearer <token>` to `/api/app/*`.
    public struct Session: Codable, Equatable, Sendable {
        public let token: String
        public let expiresAt: Date
        public let userID: String
        public let email: String?

        public init(token: String, expiresAt: Date, userID: String, email: String?) {
            self.token = token
            self.expiresAt = expiresAt
            self.userID = userID
            self.email = email
        }

        public var isExpired: Bool { expiresAt <= Date() }
    }

    public enum Outcome: Equatable, Sendable {
        /// Still waiting for the person in the AUTHENTIC app (`pending` or `claimed`).
        case waiting
        case approved(Session)
        case rejected
        case expired
    }

    public struct Me: Decodable, Equatable, Sendable {
        public let id: String
        public let email: String?
        public let displayName: String?
    }

    public enum Failure: LocalizedError, Equatable {
        case notConfigured
        case server(Int)
        case badResponse
        case signedOut

        public var errorDescription: String? {
            switch self {
            case .notConfigured: return "Log in with AUTHENTIC isn't available yet."
            case .server: return "Couldn't reach Diraco Pay. Try again."
            case .badResponse: return "Unexpected answer from Diraco Pay."
            case .signedOut: return "Please sign in again."
            }
        }
    }

    public let baseURL: URL
    public var session: URLSession

    public init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    /// Asks Diraco Pay to start a sign-in. Open `appLink` with the AUTHENTIC app next.
    public func start() async throws -> Started {
        var request = URLRequest(url: endpoint("api/app/authentic/start"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)
        let (data, status) = try await send(request)
        if status == 503 { throw Failure.notConfigured }
        guard (200..<300).contains(status) else { throw Failure.server(status) }
        guard let started = try? Self.decoder.decode(Started.self, from: data),
              AuthenticLink.isAuthenticAppLink(started.appLink) else { throw Failure.badResponse }
        return started
    }

    /// Asks Diraco Pay how the sign-in with `handle` stands. `.approved` comes only once per sign-in.
    public func finish(handle: String) async throws -> Outcome {
        var request = URLRequest(url: endpoint("api/app/authentic/finish"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["handle": handle])
        let (data, status) = try await send(request)
        if status == 503 { throw Failure.notConfigured }
        guard [200, 400, 404].contains(status) else { throw Failure.server(status) }
        struct Reply: Decodable {
            struct User: Decodable { let id: String; let email: String? }
            let status: String
            let token: String?
            let expiresAt: Date?
            let user: User?
        }
        guard let reply = try? Self.decoder.decode(Reply.self, from: data) else { throw Failure.badResponse }
        switch reply.status {
        case "pending", "claimed":
            return .waiting
        case "approved":
            guard let token = reply.token, let expiresAt = reply.expiresAt, let user = reply.user else { throw Failure.badResponse }
            return .approved(Session(token: token, expiresAt: expiresAt, userID: user.id, email: user.email))
        case "rejected":
            return .rejected
        default:
            return .expired
        }
    }

    /// Waits until the sign-in `started` ends, asking `finish` again and again.
    ///
    /// The person is in the AUTHENTIC app meanwhile, so this app is in the background and iOS drops its connections.
    /// So: `finish` is only asked while `mayAsk` says the app is on screen, and a lost connection or a busy server is
    /// tried again instead of ending the sign-in. After the expiry it still asks once more (someone may come back late
    /// with an approval), and gives up only when `maxLateFailures` of those late calls failed too.
    /// - Parameters:
    ///   - mayAsk: whether the app is on screen now.
    ///   - pause: waits before the next question; return early when AUTHENTIC sends the person back.
    /// - Returns: `.approved`, `.rejected` or `.expired`, never `.waiting`.
    public func waitForOutcome(of started: Started, maxLateFailures: Int = 5,
                               mayAsk: () async -> Bool,
                               pause: () async throws -> Void) async throws -> Outcome {
        var lateFailures = 0
        while true {
            try Task.checkCancellation()
            if await mayAsk() {
                let late = Date() >= started.expiresAt
                do {
                    let outcome = try await finish(handle: started.handle)
                    if outcome != .waiting { return outcome }
                    if late { return .expired }
                } catch {
                    try Task.checkCancellation()
                    guard Self.isTemporary(error) else { throw error }
                    if late {
                        lateFailures += 1
                        if lateFailures >= maxLateFailures { throw error }
                    }
                }
            }
            try await pause()
        }
    }

    /// Worth asking again: no connection, or a server that is busy or restarting. Not a wrong or refused answer.
    static func isTemporary(_ error: Error) -> Bool {
        if error is URLError { return true }
        if case .server(let status)? = error as? Failure { return status == 0 || status == 429 || status >= 500 }
        return false
    }

    /// Who `session` belongs to, checked by Diraco Pay. Throws `.signedOut` when the token is no longer valid.
    public func me(_ session: Session) async throws -> Me {
        var request = URLRequest(url: endpoint("api/app/me"))
        authorize(&request, with: session)
        let (data, status) = try await send(request)
        if status == 401 { throw Failure.signedOut }
        guard (200..<300).contains(status) else { throw Failure.server(status) }
        guard let me = try? Self.decoder.decode(Me.self, from: data) else { throw Failure.badResponse }
        return me
    }

    /// Adds the bearer token to a call to Diraco Pay's `/api/app/*`. Only for `baseURL`'s host.
    public func authorize(_ request: inout URLRequest, with session: Session) {
        guard request.url?.host?.lowercased() == baseURL.host?.lowercased() else { return }
        request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
    }

    /// True for `diro://authentic/return?...`: the AUTHENTIC app sent the person back. Ask `finish` now.
    public static func isReturn(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "diro" && url.host?.lowercased() == "authentic"
            && url.path == "/return" && AuthenticLink.returnHint(from: url) != nil
    }

    private func endpoint(_ path: String) -> URL { baseURL.appendingPathComponent(path) }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = f.date(from: raw) { return date }
            f.formatOptions = [.withInternetDateTime]
            if let date = f.date(from: raw) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(raw)"))
        }
        return decoder
    }()
}

#if canImport(Security)
/// Keeps the Diraco Pay app session in the Keychain, on this device only (not in backups or iCloud).
public struct DiracoPaySessionStore: Sendable {
    public let service: String
    public let account: String

    public init(service: String = "com.diraco.pay", account: String = "app-session") {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func load() -> DiracoPayAuthentic.Session? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let session = try? JSONDecoder().decode(DiracoPayAuthentic.Session.self, from: data),
              !session.isExpired else { return nil }
        return session
    }

    public func save(_ session: DiracoPayAuthentic.Session?) {
        SecItemDelete(query as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
#endif
