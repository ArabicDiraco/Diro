import Foundation

/// "Log in with AUTHENTIC" for an iOS app such as Diro.
///
/// The app never holds the AUTHENTIC client secret. It talks to ITS OWN backend, which uses the
/// AUTHENTIC API (see `sdk/node`), with the same two calls as the web widget:
///
///     POST startURL  {"channel":"app"}  -> {id, displayCode, appLink, expiresAt}
///     GET  statusURL?id=<id>            -> {status, channel?}   pending|claimed|approved|rejected|expired
///
/// Your backend verifies the approval (signature, request, client) and only then signs the user
/// in, for example by returning or setting your own session. `channel` is "app" for this flow,
/// so the backend knows the login came from the Diro app's button, not from a QR scan on the web.
public struct AuthenticLoginClient: Sendable {
    public struct Started: Decodable, Equatable, Sendable {
        public let id: String
        public let displayCode: String
        public let appLink: URL
        public let expiresAt: Date
    }

    public struct Status: Decodable, Equatable, Sendable {
        public let status: State
        public let channel: String?

        public enum State: String, Decodable, Sendable {
            case pending, claimed, approved, rejected, expired
            public var isFinal: Bool { self == .approved || self == .rejected || self == .expired }
        }
    }

    public let startURL: URL
    public let statusURL: URL
    public var session: URLSession
    /// Add your own app auth (device token, CSRF header) to every request, if your backend needs it.
    public var prepare: @Sendable (inout URLRequest) -> Void

    public init(startURL: URL, statusURL: URL, session: URLSession = .shared,
                prepare: @escaping @Sendable (inout URLRequest) -> Void = { _ in }) {
        self.startURL = startURL
        self.statusURL = statusURL
        self.session = session
        self.prepare = prepare
    }

    public func start() async throws -> Started {
        var request = URLRequest(url: startURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"channel":"app"}"#.utf8)
        prepare(&request)
        let started: Started = try await send(request)
        guard AuthenticLink.isAuthenticAppLink(started.appLink) else { throw AuthenticLoginError.badResponse }
        return started
    }

    public func status(of id: String) async throws -> Status {
        guard var components = URLComponents(url: statusURL, resolvingAgainstBaseURL: false) else { throw AuthenticLoginError.badResponse }
        components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "id", value: id)]
        guard let url = components.url else { throw AuthenticLoginError.badResponse }
        var request = URLRequest(url: url)
        prepare(&request)
        return try await send(request)
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AuthenticLoginError.server((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            if let date = AuthenticLink.parseDate(raw) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(raw)"))
        }
        do { return try decoder.decode(T.self, from: data) } catch { throw AuthenticLoginError.badResponse }
    }
}

public enum AuthenticLoginError: LocalizedError, Equatable {
    case server(Int)
    case badResponse
    case appNotInstalled

    public var errorDescription: String? {
        switch self {
        case .server: "Couldn't start the login. Try again."
        case .badResponse: "Unexpected answer from the server."
        case .appNotInstalled: "Install AUTHENTIC from the App Store to log in."
        }
    }
}

public enum AuthenticLink {
    public static let appScheme = "authentic"

    /// Only `authentic://login/...` links are opened; anything else from the network is refused.
    public static func isAuthenticAppLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == appScheme && url.host?.lowercased() == "login"
    }

    /// What AUTHENTIC appends to your return URL. A hint only: always ask your backend for the real outcome.
    public struct ReturnHint: Equatable, Sendable {
        public let requestId: String
        public let status: String
    }

    /// Call from `.onOpenURL`. Returns nil for URLs that aren't an AUTHENTIC return.
    public static func returnHint(from url: URL) -> ReturnHint? {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let id = items.first(where: { $0.name == "authentic_request" })?.value,
              let status = items.first(where: { $0.name == "authentic_status" })?.value,
              UUID(uuidString: id) != nil else { return nil }
        return ReturnHint(requestId: id, status: status)
    }

    static func parseDate(_ raw: String) -> Date? {
        // Up to 7 fractional digits from .NET; ISO8601DateFormatter takes at most 3.
        var trimmed = raw
        if let dot = raw.firstIndex(of: "."), let end = raw[dot...].firstIndex(where: { !$0.isNumber && $0 != "." }) {
            let fraction = raw[raw.index(after: dot)..<end].prefix(3)
            trimmed = String(raw[..<dot]) + "." + fraction + String(raw[end...])
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: trimmed) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: trimmed)
    }
}
