@_exported import DiracoCore
import Foundation
#if canImport(AuthenticationServices)
import AuthenticationServices
#endif

#if canImport(AuthenticationServices) && (os(iOS) || os(macOS))
/// Opens a sign-in page in the system's secure browser sheet
/// (`ASWebAuthenticationSession`) and returns the callback URL.
/// Use it from the main thread.
public final class WebSignIn: NSObject, ASWebAuthenticationPresentationContextProviding, @unchecked Sendable {
    /// `false` (default) shares cookies with Safari, so people already signed in
    /// at auth.diraco.com do not sign in again.
    public var prefersEphemeralSession = false

    private weak var anchor: ASPresentationAnchor?
    private var session: ASWebAuthenticationSession?

    /// - Parameter anchor: the window to present over (the app's key window).
    public init(anchor: ASPresentationAnchor?) {
        self.anchor = anchor
    }

    @MainActor
    public func start(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { [weak self] callback, error in
                self?.session = nil
                if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: DiracoError.cancelled)
                } else if let error {
                    continuation.resume(throwing: DiracoError.authorizationFailed(error.localizedDescription))
                } else if let callback {
                    continuation.resume(returning: callback)
                } else {
                    continuation.resume(throwing: DiracoError.authorizationFailed("no callback"))
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = prefersEphemeralSession
            self.session = session
            if !session.start() {
                self.session = nil
                continuation.resume(throwing: DiracoError.authorizationFailed("could not open the sign-in sheet"))
            }
        }
    }

    @MainActor
    public func cancel() {
        session?.cancel()
        session = nil
    }

    // Called by the system on the main thread.
    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? ASPresentationAnchor()
    }
}
#endif
