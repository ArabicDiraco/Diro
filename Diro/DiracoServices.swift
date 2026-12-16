import DiracoAPI
import DiracoAuth
import DiracoPay
import Foundation
import UIKit

/// The DIRACO SDKs (Packages/DiracoKit) as the app uses them.
///
/// Only public addresses go here. Keys and client secrets never ship in the app: the Diraco Pay service key
/// stays on the Diro server, and Sign in with DIRACO is a public client with PKCE, which has no secret at all.
enum DiracoServices {

    // MARK: Configuration (fill in your addresses)

    /// DIRACO API, for example `https://api.diraco.com`. Nil skips the API calls.
    static let apiBaseURL: URL? = nil

    /// Diro checkout, where payment links are paid. Replace with your Diro address.
    static let checkoutBaseURL = URL(string: "https://diro.diraco.com")!

    /// Sign in with DIRACO: this app's registration on the DIRACO Auth server (public client, PKCE, no secret).
    /// Each DIRACO app has its own client id; Diro on iPhone is `diraco-diro-ios`. Registered with:
    ///   npm run register-app -- --id diraco-diro-ios --name "Diro" --company "Arabic Diraco" --public --require-pkce \
    ///     --callback com.diraco.diro:/oauth/callback --post-logout com.diraco.diro:/oauth/signed-out
    static let authClientID = "diraco-diro-ios"
    static let authCallbackURL = URL(string: "com.diraco.diro:/oauth/callback")!
    static let authSignedOutURL = URL(string: "com.diraco.diro:/oauth/signed-out")!

    /// The DIRACO auth platform (forgot password, sign up, account settings).
    static let authSiteURL = URL(string: "https://auth.diraco.com")!

    /// Diraco Pay backend for receiving money (`/api/v1/diro/accounts/…`), and your account reference there.
    /// Nil keeps Receive money in the sandbox (sample pay link, "Simulate a payment").
    static let diroAccountBaseURL: URL? = nil
    static let diroAccountReference: String? = nil
    /// Your customer reference in Diraco Pay banking (`/api/v1/banking/customers/{ref}`), on the same backend.
    /// Nil keeps accounts, exchange, beneficiaries, transfers abroad and virtual cards in the sandbox.
    static let bankingCustomerReference: String? = nil
    /// "test" until DIRO is approved for live payments.
    static let diroMode = "test"
    /// Passkeys: the relying party (auth.diraco.com) and the auth API that makes and checks the challenges
    /// (`/api/v1/auth/passkeys/…`, see docs/BACKEND-AND-COMPLIANCE.md). Nil until the auth site supports passkeys;
    /// the app also needs `webcredentials:auth.diraco.com` (in Diro.entitlements) and the site's
    /// apple-app-site-association listing this app.
    static let passkeyRelyingParty: String? = nil
    static let authAPIBaseURL: URL? = nil

    /// A short-lived Diraco Pay token for the signed-in person, from the app's own server (the sign-in broker),
    /// which makes it with the service key (`POST /api/v1/diraco-pay/session`). The key never ships in the app.
    /// The broker must send `"access": "full"`: without it the backend gives a read-only token (the one the
    /// website uses) and refuses every change with 403 `read_only`, because changes are made only in this app.
    /// Nil until the broker offers it.
    static func diroAccessToken() async -> String? {
        nil
    }

    // MARK: Clients

    static let api: DiracoAPIClient? = apiBaseURL.map { DiracoAPIClient(baseURL: $0) }

    static let pay = DiracoPay(checkoutBaseURL: checkoutBaseURL)

    // MARK: Log in with AUTHENTIC (through Diraco Pay)

    /// "Log in with AUTHENTIC": Diraco Pay starts and verifies the sign-in (it holds the AUTHENTIC client
    /// secret, the app never does) and hands this app a session token for its `/api/app/*` calls.
    /// AUTHENTIC sends the person back to `diro://authentic/return` (registered in Info.plist).
    static let authentic = DiracoPayAuthentic(baseURL: pay.siteURL)

    /// The Diraco Pay session from "Log in with AUTHENTIC", in the Keychain on this phone only.
    static let paySessionStore = DiracoPaySessionStore()

    /// Posted when AUTHENTIC sends the person back to the app, so the sign-in screen asks Diraco Pay right away.
    static let authenticReturned = Notification.Name("DiroAuthenticReturned")

    /// Posted when the Diraco Pay session has ended (the Wireless Gateway was refused): sign out and show the sign-in.
    static let signInAgain = Notification.Name("DiroSignInAgain")

    /// The person signed in with AUTHENTIC, as Diraco Pay knows them (checked with the session token).
    @MainActor
    static func authenticUser(for session: DiracoPayAuthentic.Session) async -> DiracoUser {
        let me = try? await authentic.me(session)
        return DiracoUser(id: session.userID, email: me?.email ?? session.email, name: me?.displayName,
                          amr: ["hwk", "face"])
    }

    /// Forgets every session on this phone: Sign in with DIRACO and the Diraco Pay session from AUTHENTIC.
    @MainActor
    static func signOut() async {
        paySessionStore.save(nil)
        await auth.signOut()
    }

    // MARK: Links that open the app

    /// The Diro checkout page for an address that opened the app, or nil when it isn't one:
    /// - `/l/{code}`: a Diraco Pay payment link or QR code (also the old `https://pay.diraco.com/l/{code}`),
    /// - `/t/{token}`: someone's personal pay link (20 lowercase letters and digits), with an optional `?amount=`,
    /// - `/r/{id}`: a payment request (`req_…` or `plink_…`),
    /// on the Diro or Pay site as a universal link, or as `diro://l/…`, `diro://t/…`, `diro://r/…`.
    /// Only the checked code, token or ID is kept, and the address is rebuilt on `checkoutBaseURL`, so a link can't
    /// send people to another site. Sign-in callbacks (`com.diraco.diro:/oauth/…`) are caught by the sign-in sheet and never come here.
    static func checkoutURL(forIncoming url: URL) -> URL? {
        let kind: String
        let value: String
        switch url.scheme?.lowercased() {
        case "diro":
            let parts = url.path.split(separator: "/").map(String.init)
            guard let host = url.host?.lowercased(), parts.count == 1 else { return nil }
            kind = host
            value = parts[0]
        case "https":
            let hosts = [checkoutBaseURL.host, pay.siteURL.host].compactMap { $0?.lowercased() }
            guard let host = url.host?.lowercased(), hosts.contains(host) else { return nil }
            let parts = url.path.split(separator: "/").map(String.init)
            guard parts.count == 2 else { return nil }
            kind = parts[0]
            value = parts[1]
        default:
            return nil
        }
        switch kind {
        case "l":
            guard let link = PaymentLink(value) else { return nil }
            return pay.checkoutURL(for: link)
        case "t":
            guard value.range(of: "^[0-9a-z]{20}$", options: .regularExpression) != nil else { return nil }
            var c = URLComponents(url: checkoutBaseURL.appendingPathComponent("t").appendingPathComponent(value), resolvingAgainstBaseURL: false)
            let amount = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "amount" }?.value ?? ""
            if amount.range(of: #"^\d{1,6}(\.\d{1,2})?$"#, options: .regularExpression) != nil {
                c?.queryItems = [URLQueryItem(name: "amount", value: amount)]
            }
            return c?.url
        case "r":
            guard value.range(of: "^(req|plink)_[A-Za-z0-9]{8,64}$", options: .regularExpression) != nil else { return nil }
            return checkoutBaseURL.appendingPathComponent("r").appendingPathComponent(value)
        default:
            return nil
        }
    }

    /// Sign in with DIRACO (ArabicDiraco.auth, `Packages/DiracoKit/Sources/DiracoAuth`). The session is kept in the
    /// Keychain on this phone only and restored at launch; `auth.accessToken()` refreshes it when needed.
    @MainActor
    static let auth = DiracoAuth(configuration: .init(
        clientID: authClientID,
        redirectURI: authCallbackURL,
        postLogoutRedirectURI: authSignedOutURL
    ))

    /// Shows DIRACO's sign-in (confirmed with the AUTHENTIC app) in a secure browser sheet over the key window.
    @MainActor
    static func signIn() async throws -> DiracoUser {
        try await auth.signIn().user
    }

    // MARK: Demo (console only, like the rest of the app)

    @MainActor
    static func runDemo() {
        print("=== Diro: DIRACO SDKs (DiracoKit \(DiracoKitVersion.current)) ===")

        let sample = "https://pay.diraco.com/l/DEMO42"
        if let link = PaymentLink(sample) {
            print("[Pay]  link \(sample) -> checkout \(pay.checkoutURL(for: link))")
        }

        if let user = auth.user {
            print("[Auth] signed in as \(user.name ?? user.email ?? user.id)")
        } else {
            print("[Auth] signed out (client \(authClientID))")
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
