import Foundation

/// How your app is registered with DIRACO.
public struct DiracoConfiguration: Sendable {
    /// The client id the DIRACO administrator gave your app (registered with `--public`: no secret in the app).
    public var clientID: String
    /// Where DIRACO sends the user back, exactly as registered, e.g. `com.example.myapp:/oauth/callback`
    /// (a scheme in reverse-domain form that your app owns).
    public var redirectURI: URL
    /// The DIRACO Auth server. Default: `https://api.auth.diraco.com`.
    public var issuer: URL
    /// `openid` is always sent. `offline_access` gives a refresh token, so the user stays signed in.
    public var scopes: [String]
    /// Where DIRACO sends the browser after signing out, if registered (`--post-logout`).
    public var postLogoutRedirectURI: URL?

    public init(
        clientID: String,
        redirectURI: URL,
        issuer: URL = URL(string: "https://api.auth.diraco.com")!,
        scopes: [String] = ["openid", "profile", "email", "offline_access"],
        postLogoutRedirectURI: URL? = nil
    ) {
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.issuer = issuer
        self.scopes = scopes
        self.postLogoutRedirectURI = postLogoutRedirectURI
    }

    var issuerString: String {
        var s = issuer.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// The custom scheme of the redirect URI, for the web authentication session.
    var callbackScheme: String? { redirectURI.scheme }
}

/// The signed-in DIRACO user.
public struct DiracoUser: Codable, Equatable, Sendable {
    /// Stable DIRACO user id (`sub`).
    public var id: String
    public var email: String?
    public var emailVerified: Bool?
    public var name: String?
    public var username: String?
    public var picture: URL?
    /// Your app's roles for this user (set on the DIRACO side).
    public var roles: [String]?
    /// How the user signed in, e.g. `["hwk", "face", "mfa"]` for the AUTHENTIC app with Face ID.
    public var amr: [String]?
    /// `urn:diraco:acr:mfa` when the sign-in used two factors.
    public var acr: String?
    public var authTime: Date?
    public var sessionID: String?

    public init(id: String, email: String? = nil, emailVerified: Bool? = nil, name: String? = nil, username: String? = nil,
                picture: URL? = nil, roles: [String]? = nil, amr: [String]? = nil, acr: String? = nil,
                authTime: Date? = nil, sessionID: String? = nil) {
        self.id = id
        self.email = email
        self.emailVerified = emailVerified
        self.name = name
        self.username = username
        self.picture = picture
        self.roles = roles
        self.amr = amr
        self.acr = acr
        self.authTime = authTime
        self.sessionID = sessionID
    }

    init(claims c: [String: Any]) {
        self.init(
            id: c["sub"] as? String ?? "",
            email: c["email"] as? String,
            emailVerified: c["email_verified"] as? Bool,
            name: c["name"] as? String,
            username: c["preferred_username"] as? String,
            picture: (c["picture"] as? String).flatMap(URL.init(string:)),
            roles: (c["roles"] as? [String]) ?? (c["role"] as? String).map { [$0] },
            amr: c["amr"] as? [String],
            acr: c["acr"] as? String,
            authTime: (c["auth_time"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
            sessionID: c["sid"] as? String
        )
    }
}

/// Tokens from DIRACO. Keep them in the Keychain (`KeychainSessionStore` does).
public struct DiracoTokens: Codable, Equatable, Sendable {
    /// Send as `Authorization: Bearer …` to your API; it lives 10 minutes.
    public var accessToken: String
    public var idToken: String?
    /// Present with the `offline_access` scope; each refresh replaces it.
    public var refreshToken: String?
    public var expiresAt: Date
    public var scope: String?

    public init(accessToken: String, idToken: String?, refreshToken: String?, expiresAt: Date, scope: String?) {
        self.accessToken = accessToken
        self.idToken = idToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.scope = scope
    }

    /// True a minute before the access token expires.
    public var needsRefresh: Bool { Date().addingTimeInterval(60) >= expiresAt }
}

/// A signed-in user and their tokens.
public struct DiracoSession: Codable, Equatable, Sendable {
    public var user: DiracoUser
    public var tokens: DiracoTokens

    public init(user: DiracoUser, tokens: DiracoTokens) {
        self.user = user
        self.tokens = tokens
    }
}

/// A sign-in in progress: open `url` in a browser, keep the rest to finish when DIRACO returns.
public struct DiracoSignInRequest: Codable, Equatable, Sendable {
    public let url: URL
    public let state: String
    public let nonce: String
    public let codeVerifier: String
}

public struct DiracoAuthError: Error, Equatable, Sendable, CustomStringConvertible {
    public enum Code: String, Sendable {
        /// The user cancelled the sign-in sheet.
        case cancelled
        /// The user declined on DIRACO's consent screen.
        case accessDenied = "access_denied"
        /// The callback did not belong to this sign-in (possible attack): start again.
        case stateMismatch = "state_mismatch"
        /// A token failed verification (signature, issuer, audience, expiry or nonce).
        case invalidToken = "invalid_token"
        /// The refresh token was used or revoked: sign in again.
        case invalidGrant = "invalid_grant"
        /// Not signed in.
        case notSignedIn = "not_signed_in"
        case network
        case server
        case configuration
    }

    public let code: Code
    public let message: String
    public let status: Int?

    public init(_ code: Code, _ message: String, status: Int? = nil) {
        self.code = code
        self.message = message
        self.status = status
    }

    public var description: String { "DiracoAuthError(\(code.rawValue)): \(message)" }
}
