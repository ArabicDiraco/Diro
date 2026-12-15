import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The protocol side of Sign in with DIRACO (OpenID Connect, authorization code + PKCE, public client).
/// Works without UI: `DiracoAuth` adds the sign-in sheet and Keychain storage on top of it.
public actor DiracoAuthClient {
    public let configuration: DiracoConfiguration
    private let session: URLSession
    private var metadata: Metadata?
    private var keys: [JWK] = []
    private var keysFetched = Date.distantPast

    struct Metadata {
        let authorization: URL
        let token: URL
        let userinfo: URL
        let jwks: URL
        let revocation: URL?
        let endSession: URL?
    }

    public init(configuration: DiracoConfiguration, urlSession: URLSession = .shared) {
        self.configuration = configuration
        self.session = urlSession
    }

    // MARK: Sign in

    /// Step 1: the URL to open in a browser sheet, plus what `completeSignIn` needs to check the answer.
    public func makeSignInRequest() async throws -> DiracoSignInRequest {
        let m = try await discovery()
        let state = PKCE.random()
        let nonce = PKCE.random()
        let verifier = PKCE.random()
        var scopes = configuration.scopes
        if !scopes.contains("openid") { scopes.insert("openid", at: 0) }
        var components = URLComponents(url: m.authorization, resolvingAgainstBaseURL: false)!
        components.queryItems = (components.queryItems ?? []) + [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: configuration.clientID),
            URLQueryItem(name: "redirect_uri", value: configuration.redirectURI.absoluteString),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge", value: PKCE.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        guard let url = components.url else { throw DiracoAuthError(.configuration, "Could not build the sign-in URL") }
        return DiracoSignInRequest(url: url, state: state, nonce: nonce, codeVerifier: verifier)
    }

    /// Step 2: DIRACO sent the browser to your redirect URI. Checks it, exchanges the code, verifies the ID token.
    public func completeSignIn(callbackURL: URL, request: DiracoSignInRequest) async throws -> DiracoSession {
        let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
        guard value("state") == request.state else {
            throw DiracoAuthError(.stateMismatch, "The answer does not belong to this sign-in")
        }
        if let iss = value("iss"), iss != configuration.issuerString {
            throw DiracoAuthError(.stateMismatch, "The answer came from another issuer")
        }
        if let error = value("error") {
            let message = value("error_description") ?? error
            throw DiracoAuthError(error == "access_denied" ? .accessDenied : .server, message)
        }
        guard let code = value("code") else { throw DiracoAuthError(.server, "No authorization code in the answer") }
        let tokens = try await tokenRequest([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": configuration.redirectURI.absoluteString,
            "code_verifier": request.codeVerifier,
        ])
        guard let idToken = tokens.idToken else { throw DiracoAuthError(.invalidToken, "No ID token") }
        let claims = try await verify(idToken, nonce: request.nonce)
        return DiracoSession(user: DiracoUser(claims: claims), tokens: tokens)
    }

    // MARK: Tokens

    /// New tokens (needs `offline_access`). The old refresh token stops working.
    public func refresh(_ current: DiracoSession) async throws -> DiracoSession {
        guard let refreshToken = current.tokens.refreshToken else {
            throw DiracoAuthError(.invalidGrant, "No refresh token: sign in again")
        }
        var tokens = try await tokenRequest(["grant_type": "refresh_token", "refresh_token": refreshToken])
        if tokens.refreshToken == nil { tokens.refreshToken = refreshToken }
        var user = current.user
        if let idToken = tokens.idToken {
            let fresh = DiracoUser(claims: try await verify(idToken, nonce: nil))
            guard fresh.id == user.id else { throw DiracoAuthError(.invalidToken, "Refresh returned another user") }
            user = fresh
        }
        return DiracoSession(user: user, tokens: tokens)
    }

    /// The user's current profile from DIRACO; fails once they signed out everywhere or lost access.
    public func userInfo(accessToken: String) async throws -> DiracoUser {
        let m = try await discovery()
        var request = URLRequest(url: m.userinfo)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, status) = try await send(request)
        guard status == 200, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DiracoAuthError(.invalidToken, "DIRACO refused the access token", status: status)
        }
        return DiracoUser(claims: json)
    }

    /// Ends the grant on DIRACO's side (the refresh token, and with it the session for this app).
    public func revoke(_ token: String) async throws {
        let m = try await discovery()
        guard let url = m.revocation else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form(["token": token, "client_id": configuration.clientID])
        _ = try await send(request)
    }

    /// The URL that signs the user out of DIRACO in the browser too (optional; open it in the sign-in sheet).
    public func logoutURL(idToken: String) async throws -> URL? {
        let m = try await discovery()
        guard let endSession = m.endSession else { return nil }
        var components = URLComponents(url: endSession, resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "id_token_hint", value: idToken), URLQueryItem(name: "client_id", value: configuration.clientID)]
        if let after = configuration.postLogoutRedirectURI {
            items.append(URLQueryItem(name: "post_logout_redirect_uri", value: after.absoluteString))
        }
        components.queryItems = (components.queryItems ?? []) + items
        return components.url
    }

    // MARK: Internals

    func discovery() async throws -> Metadata {
        if let metadata { return metadata }
        let url = URL(string: configuration.issuerString + "/.well-known/openid-configuration")!
        let (data, status) = try await send(URLRequest(url: url))
        guard status == 200, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DiracoAuthError(.server, "Could not read DIRACO's configuration", status: status)
        }
        guard json["issuer"] as? String == configuration.issuerString else {
            throw DiracoAuthError(.configuration, "Issuer mismatch: expected \(configuration.issuerString)")
        }
        func endpoint(_ key: String) -> URL? { (json[key] as? String).flatMap(URL.init(string:)) }
        guard let auth = endpoint("authorization_endpoint"), let token = endpoint("token_endpoint"),
              let userinfo = endpoint("userinfo_endpoint"), let jwks = endpoint("jwks_uri")
        else { throw DiracoAuthError(.server, "DIRACO's configuration is incomplete") }
        let m = Metadata(authorization: auth, token: token, userinfo: userinfo, jwks: jwks,
                         revocation: endpoint("revocation_endpoint"), endSession: endpoint("end_session_endpoint"))
        metadata = m
        return m
    }

    private func signingKeys(refresh: Bool) async throws -> [JWK] {
        if !refresh, !keys.isEmpty, Date().timeIntervalSince(keysFetched) < 300 { return keys }
        let m = try await discovery()
        let (data, status) = try await send(URLRequest(url: m.jwks))
        guard status == 200, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["keys"] as? [[String: Any]]
        else { throw DiracoAuthError(.server, "Could not read DIRACO's signing keys", status: status) }
        keys = list.compactMap(JWK.init)
        keysFetched = Date()
        return keys
    }

    private func verify(_ token: String, nonce: String?) async throws -> [String: Any] {
        do {
            return try JWT.verify(token, keys: try await signingKeys(refresh: false), issuer: configuration.issuerString,
                                  audience: configuration.clientID, nonce: nonce)
        } catch let error as DiracoAuthError where error.message == "Unknown signing key" {
            // DIRACO rotated its keys: fetch them once more.
            return try JWT.verify(token, keys: try await signingKeys(refresh: true), issuer: configuration.issuerString,
                                  audience: configuration.clientID, nonce: nonce)
        }
    }

    private func tokenRequest(_ params: [String: String]) async throws -> DiracoTokens {
        let m = try await discovery()
        var request = URLRequest(url: m.token)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var body = params
        body["client_id"] = configuration.clientID
        request.httpBody = Self.form(body)
        let (data, status) = try await send(request)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard status == 200, let access = json["access_token"] as? String else {
            let error = json["error"] as? String ?? "server_error"
            let message = json["error_description"] as? String ?? error
            throw DiracoAuthError(error == "invalid_grant" ? .invalidGrant : .server, message, status: status)
        }
        let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue ?? 600
        return DiracoTokens(accessToken: access, idToken: json["id_token"] as? String, refreshToken: json["refresh_token"] as? String,
                            expiresAt: Date().addingTimeInterval(expiresIn), scope: json["scope"] as? String)
    }

    private static func form(_ params: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(params.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").utf8)
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        try await withCheckedThrowingContinuation { continuation in
            session.dataTask(with: request) { data, response, error in
                if let error {
                    continuation.resume(throwing: DiracoAuthError(.network, error.localizedDescription))
                } else {
                    continuation.resume(returning: (data ?? Data(), (response as? HTTPURLResponse)?.statusCode ?? 0))
                }
            }.resume()
        }
    }
}
