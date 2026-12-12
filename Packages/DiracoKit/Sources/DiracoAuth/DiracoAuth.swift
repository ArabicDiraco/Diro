@_exported import DiracoCore
import Foundation
#if canImport(AuthenticationServices)
import AuthenticationServices
#endif

/// The person signed in at auth.diraco.com (`PryselUser` from `@prysel/sso`).
public struct DiracoUser: Codable, Sendable, Equatable {
    public let id: String
    public let email: String?
    public let emailVerified: Bool?
    public let name: String?
    public let username: String?
    public let picture: String?
    public let mobile: String?
    public let role: String?
}

/// Sign-in with the central DIRACO auth platform (ArabicDiraco.auth, Prysel SSO).
///
/// The SSO endpoints `/api/sso/sessions` and `/api/sso/token` need the app's client
/// secret, which must never ship in an app. So the app talks to a small server of
/// its own (the *broker*, see README.md) that holds the secret:
///
/// 1. The app opens `startURL?state=…` in a secure browser sheet.
/// 2. The broker creates the SSO session with `redirect_uri = callbackURL`
///    (for example `diro://auth/callback`) and redirects to auth.diraco.com.
/// 3. The person signs in and approves; auth.diraco.com redirects to
///    `diro://auth/callback?code=…&state=…`, which closes the sheet.
/// 4. The app checks `state` and posts the code to `tokenURL`; the broker
///    exchanges it with the secret and answers `{ "user": …, "scopes": "…" }`.
/// 5. The user is kept in the Keychain.
public final class DiracoAuth: @unchecked Sendable {
    public struct Configuration: Sendable {
        /// Broker address that starts sign-in, for example `https://diro.example.com/auth/mobile/start`.
        public var startURL: URL
        /// Broker address that exchanges the code, for example `https://diro.example.com/auth/mobile/token`.
        public var tokenURL: URL
        /// Callback registered for the app at auth.diraco.com, for example `diro://auth/callback`.
        public var callbackURL: URL
        /// Account settings page at the auth platform.
        public var accountURL: URL?
        /// Scopes to ask for, for example `profile email`.
        public var scopes: String

        public init(startURL: URL, tokenURL: URL, callbackURL: URL, accountURL: URL? = nil, scopes: String = "profile email") {
            self.startURL = startURL
            self.tokenURL = tokenURL
            self.callbackURL = callbackURL
            self.accountURL = accountURL
            self.scopes = scopes
        }

        public var callbackScheme: String { callbackURL.scheme ?? "" }
    }

    public struct Session: Codable, Sendable, Equatable {
        public let user: DiracoUser
        public let scopes: String?
    }

    public let configuration: Configuration
    private let http: HTTPClient
    private let store: KeychainStore

    public init(configuration: Configuration, http: HTTPClient = HTTPClient(), keychainService: String = "com.diraco.auth") {
        self.configuration = configuration
        self.http = http
        self.store = KeychainStore(service: keychainService)
    }

    /// The signed-in session kept from an earlier sign-in, if any.
    public var currentSession: Session? {
        guard let data = store.read(account: "session") else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    /// The address to open for sign-in, with a fresh `state`. `email` is passed on as
    /// `login_hint`, so the sign-in page can fill it in.
    public func signInRequest(state: String = PKCE.randomURLSafeString(), email: String? = nil) -> (url: URL, state: String) {
        var c = URLComponents(url: configuration.startURL, resolvingAgainstBaseURL: false)!
        c.queryItems = (c.queryItems ?? []) + [
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "redirect_uri", value: configuration.callbackURL.absoluteString),
            URLQueryItem(name: "scopes", value: configuration.scopes),
        ]
        if let email, !email.isEmpty {
            c.queryItems?.append(URLQueryItem(name: "login_hint", value: email))
        }
        return (c.url!, state)
    }

    /// Checks the callback and exchanges its code at the broker, then stores the session.
    @discardableResult
    public func completeSignIn(callbackURL: URL, state: String) async throws -> Session {
        let code = try CallbackParser.code(from: callbackURL, expectedState: state)
        var req = URLRequest(url: configuration.tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "code": code,
            "redirect_uri": configuration.callbackURL.absoluteString,
        ])
        let session = try await http.json(Session.self, for: req)
        store.write(try JSONEncoder().encode(session), account: "session")
        return session
    }

    #if canImport(AuthenticationServices) && (os(iOS) || os(macOS))
    /// Runs the whole sign-in in a secure browser sheet over `anchor`.
    @MainActor
    @discardableResult
    public func signIn(presentingFrom anchor: ASPresentationAnchor?, email: String? = nil) async throws -> Session {
        let request = signInRequest(email: email)
        let web = WebSignIn(anchor: anchor)
        let callback = try await web.start(url: request.url, callbackScheme: configuration.callbackScheme)
        return try await completeSignIn(callbackURL: callback, state: request.state)
    }
    #endif

    /// Forgets the session on this device.
    public func signOut() {
        store.delete(account: "session")
    }
}
