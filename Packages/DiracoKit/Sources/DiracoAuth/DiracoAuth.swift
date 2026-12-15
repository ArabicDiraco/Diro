#if canImport(AuthenticationServices) && canImport(Combine)
import AuthenticationServices
import Combine
import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Sign in with DIRACO in an iOS or macOS app.
///
/// ```swift
/// let auth = DiracoAuth(configuration: .init(
///     clientID: "my-ios-app",
///     redirectURI: URL(string: "com.example.myapp:/oauth/callback")!))
///
/// try await auth.signIn()                  // shows DIRACO's sign-in (AUTHENTIC) in a sheet
/// auth.session?.user.email                 // the signed-in user
/// let token = try await auth.accessToken() // for your API; refreshed when needed
/// await auth.signOut()
/// ```
///
/// The session is kept in the Keychain and restored at launch. Observe `session` in SwiftUI.
@MainActor
public final class DiracoAuth: ObservableObject {
    /// The signed-in user and tokens, or nil.
    @Published public private(set) var session: DiracoSession?
    public let client: DiracoAuthClient
    public var configuration: DiracoConfiguration { client.configuration }
    private let store: DiracoSessionStore
    private var refreshing: Task<DiracoSession, Error>?
    private var webSession: ASWebAuthenticationSession?
    private var anchorProvider: AnchorProvider?

    public init(configuration: DiracoConfiguration, store: DiracoSessionStore = KeychainSessionStore(), urlSession: URLSession = .shared) {
        client = DiracoAuthClient(configuration: configuration, urlSession: urlSession)
        self.store = store
        session = store.load()
    }

    public var isSignedIn: Bool { session != nil }
    public var user: DiracoUser? { session?.user }

    /// Shows DIRACO's sign-in in a secure browser sheet and waits for the user.
    /// - Parameter ephemeral: true to not share cookies with Safari (the user signs in every time).
    @discardableResult
    public func signIn(ephemeral: Bool = false) async throws -> DiracoSession {
        let request = try await client.makeSignInRequest()
        let callback = try await openInSheet(request.url, ephemeral: ephemeral)
        let signedIn = try await client.completeSignIn(callbackURL: callback, request: request)
        update(signedIn)
        return signedIn
    }

    /// A valid access token for your API (`Authorization: Bearer …`), refreshed a minute before it expires.
    public func accessToken() async throws -> String {
        guard let current = session else { throw DiracoAuthError(.notSignedIn, "Not signed in") }
        if !current.tokens.needsRefresh { return current.tokens.accessToken }
        return try await refresh().tokens.accessToken
    }

    /// Refreshes the tokens now. On `invalidGrant` (revoked, or used elsewhere) the user is signed out.
    @discardableResult
    public func refresh() async throws -> DiracoSession {
        if let refreshing { return try await refreshing.value }
        guard let current = session else { throw DiracoAuthError(.notSignedIn, "Not signed in") }
        let task = Task { try await client.refresh(current) }
        refreshing = task
        defer { refreshing = nil }
        do {
            let fresh = try await task.value
            update(fresh)
            return fresh
        } catch let error as DiracoAuthError where error.code == .invalidGrant {
            update(nil)
            throw error
        }
    }

    /// Checks with DIRACO that the user still has access, and updates their profile.
    @discardableResult
    public func reloadUser() async throws -> DiracoUser {
        let token = try await accessToken()
        let fresh = try await client.userInfo(accessToken: token)
        if var current = session {
            current.user.email = fresh.email ?? current.user.email
            current.user.emailVerified = fresh.emailVerified ?? current.user.emailVerified
            current.user.name = fresh.name ?? current.user.name
            current.user.username = fresh.username ?? current.user.username
            current.user.picture = fresh.picture ?? current.user.picture
            update(current)
        }
        return fresh
    }

    /// Signs out of the app and ends the grant at DIRACO.
    /// - Parameter everywhere: also open DIRACO's sign-out page, ending the browser session (shows the sheet briefly;
    ///   needs `postLogoutRedirectURI`).
    public func signOut(everywhere: Bool = false) async {
        guard let current = session else { return }
        update(nil)
        if let refreshToken = current.tokens.refreshToken { try? await client.revoke(refreshToken) }
        if everywhere, configuration.postLogoutRedirectURI != nil, let idToken = current.tokens.idToken,
           let url = try? await client.logoutURL(idToken: idToken) {
            _ = try? await openInSheet(url, ephemeral: false, scheme: configuration.postLogoutRedirectURI?.scheme)
        }
    }

    private func update(_ value: DiracoSession?) {
        session = value
        store.save(value)
    }

    private func openInSheet(_ url: URL, ephemeral: Bool, scheme: String? = nil) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let web = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme ?? configuration.callbackScheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: DiracoAuthError(.cancelled, "Sign-in cancelled"))
                } else {
                    continuation.resume(throwing: DiracoAuthError(.network, error?.localizedDescription ?? "Sign-in failed"))
                }
            }
            let provider = AnchorProvider(anchor: Self.currentWindow())
            web.presentationContextProvider = provider
            web.prefersEphemeralWebBrowserSession = ephemeral
            anchorProvider = provider
            webSession = web
            if !web.start() {
                continuation.resume(throwing: DiracoAuthError(.configuration, "Could not open the sign-in sheet"))
            }
        }
    }
}

extension DiracoAuth {
    /// The app's key window, to present the sign-in sheet over.
    static func currentWindow() -> ASPresentationAnchor {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first ?? ASPresentationAnchor()
        #else
        return NSApplication.shared.keyWindow ?? ASPresentationAnchor()
        #endif
    }
}

/// Hands the sign-in sheet the window captured on the main actor when it opened.
private final class AnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    let anchor: ASPresentationAnchor
    init(anchor: ASPresentationAnchor) { self.anchor = anchor }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor }
}
#endif
