@_exported import DiracoCore
import Foundation

/// OAuth 2.0 Authorization Code + PKCE for the DIRACO API (RFC 6749 / RFC 7636),
/// as a public client: no client secret is sent or stored.
///
/// 1. `let request = oauth.authorizationRequest(scopes: ["news:read"])`
/// 2. Open `request.url` (for example in an ASWebAuthenticationSession) and receive the callback URL.
/// 3. `let tokens = try await oauth.exchange(callbackURL: url, for: request)`
public struct DiracoOAuth: Sendable {
    public var baseURL: URL
    public var clientID: String
    /// Registered redirect URI, for example `diro://oauth/callback`.
    public var redirectURI: URL
    /// Where people approve access. Defaults to `{baseURL}/oauth/authorize`.
    public var authorizeURL: URL
    private let http: HTTPClient

    public init(baseURL: URL, clientID: String, redirectURI: URL, authorizeURL: URL? = nil, http: HTTPClient = HTTPClient()) {
        self.baseURL = baseURL
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.authorizeURL = authorizeURL ?? baseURL.appendingPathComponent("oauth/authorize")
        self.http = http
    }

    /// A pending authorization: keep it until the callback arrives.
    public struct AuthorizationRequest: Sendable {
        public let url: URL
        public let state: String
        public let pkce: PKCE
    }

    public func authorizationRequest(scopes: [String], pkce: PKCE = PKCE(), state: String = PKCE.randomURLSafeString()) -> AuthorizationRequest {
        var c = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)!
        c.queryItems = (c.queryItems ?? []) + [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.method),
        ]
        return AuthorizationRequest(url: c.url!, state: state, pkce: pkce)
    }

    /// Checks the callback (`state`, `error`) and exchanges its code for tokens.
    public func exchange(callbackURL: URL, for request: AuthorizationRequest) async throws -> OAuthTokens {
        let code = try CallbackParser.code(from: callbackURL, expectedState: request.state)
        return try await exchange(code: code, verifier: request.pkce.verifier)
    }

    /// `POST /oauth/token` with `grant_type=authorization_code`.
    public func exchange(code: String, verifier: String) async throws -> OAuthTokens {
        try await token([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", redirectURI.absoluteString),
            ("client_id", clientID),
            ("code_verifier", verifier),
        ])
    }

    /// `POST /oauth/token` with `grant_type=refresh_token`. Refresh tokens rotate: store the new one.
    public func refresh(_ refreshToken: String) async throws -> OAuthTokens {
        try await token([
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientID),
        ])
    }

    /// `POST /oauth/revoke` (RFC 7009).
    public func revoke(_ token: String, hint: String = "refresh_token") async throws {
        var req = URLRequest(url: baseURL.appendingPathComponent("oauth/revoke"))
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = HTTPClient.formBody([("token", token), ("token_type_hint", hint), ("client_id", clientID)])
        _ = try await http.data(for: req)
    }

    private func token(_ fields: [(String, String)]) async throws -> OAuthTokens {
        var req = URLRequest(url: baseURL.appendingPathComponent("oauth/token"))
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = HTTPClient.formBody(fields)
        return try await http.json(OAuthTokens.self, for: req)
    }
}
