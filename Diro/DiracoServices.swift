import DiracoAPI
import DiracoAuth
import DiracoPay
import Foundation
import UIKit

/// The DIRACO SDKs (Packages/DiracoKit) as the app uses them.
///
/// Only public addresses go here. Keys and client secrets never ship in the app:
/// the Diraco Pay service key stays on the Diro server, and the SSO client secret
/// stays on the sign-in broker (see Packages/DiracoKit/README.md).
enum DiracoServices {

    // MARK: Configuration (fill in your addresses)

    /// DIRACO API, for example `https://api.diraco.com`. Nil skips the API calls.
    static let apiBaseURL: URL? = nil

    /// Diro checkout, where payment links are paid. Replace with your Diro address.
    static let checkoutBaseURL = URL(string: "https://diro.diraco.com")!

    /// Sign-in broker (your server holding the SSO client secret). Nil turns sign-in off.
    static let authBrokerURL: URL? = nil

    /// The DIRACO auth platform (forgot password, sign up, account settings).
    static let authSiteURL = URL(string: "https://auth.diraco.com")!

    /// Callback registered for this app at auth.diraco.com.
    static let authCallbackURL = URL(string: "diro://auth/callback")!

    // MARK: Clients

    static let api: DiracoAPIClient? = apiBaseURL.map { DiracoAPIClient(baseURL: $0) }

    static let pay = DiracoPay(checkoutBaseURL: checkoutBaseURL)

    // MARK: Links that open the app

    /// The payment link in an address that opened the app, or nil:
    /// - `https://diro.diraco.com/l/{code}` (universal link; old `https://pay.diraco.com/l/{code}` links too),
    /// - `diro://l/{code}` ("Open in the app" on the checkout).
    /// Only the code is kept; the checkout address is rebuilt from `checkoutBaseURL`, so a link can't send
    /// people to another site. `diro://auth/…` is the sign-in callback and is not a payment link.
    static func paymentLink(from url: URL) -> PaymentLink? {
        switch url.scheme?.lowercased() {
        case "diro":
            guard url.host?.lowercased() == "l" else { return nil }
            let parts = url.path.split(separator: "/")
            guard parts.count == 1 else { return nil }
            return PaymentLink(String(parts[0]))
        case "https":
            let hosts = [checkoutBaseURL.host, pay.siteURL.host].compactMap { $0?.lowercased() }
            guard let host = url.host?.lowercased(), hosts.contains(host) else { return nil }
            return PaymentLink(url: url)
        default:
            return nil
        }
    }

    static let auth: DiracoAuth? = authBrokerURL.map { broker in
        DiracoAuth(configuration: .init(
            startURL: broker.appendingPathComponent("auth/mobile/start"),
            tokenURL: broker.appendingPathComponent("auth/mobile/token"),
            callbackURL: authCallbackURL,
            accountURL: authSiteURL
        ))
    }

    /// Signs in with auth.diraco.com in a secure browser sheet over `window`.
    /// Returns nil when sign-in is not configured (no broker address).
    @MainActor
    static func signIn(over window: UIWindow?, email: String? = nil) async throws -> DiracoUser? {
        guard let auth else { return nil }
        return try await auth.signIn(presentingFrom: window, email: email).user
    }

    // MARK: Demo (console only, like the rest of the app)

    static func runDemo() {
        print("=== Diro: DIRACO SDKs (DiracoKit \(DiracoKitVersion.current)) ===")

        let sample = "https://pay.diraco.com/l/DEMO42"
        if let link = PaymentLink(sample) {
            print("[Pay]  link \(sample) -> checkout \(pay.checkoutURL(for: link))")
        }

        if let user = auth?.currentSession?.user {
            print("[Auth] signed in as \(user.name ?? user.email ?? user.id)")
        } else {
            print("[Auth] \(auth == nil ? "not configured (set authBrokerURL)" : "signed out")")
        }

        guard let api else {
            print("[API]  not configured (set apiBaseURL)")
            return
        }
        Task {
            do {
                let status = try await api.status()
                print("[API]  status = \(status.status), version \(status.version)")
                let news = try await api.news(pageSize: 3)
                for article in news.items { print("[API]  news: \(article.title)") }
            } catch {
                print("[API]  error: \(error)")
            }
        }
    }
}
