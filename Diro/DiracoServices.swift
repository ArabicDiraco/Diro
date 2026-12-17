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

    /// Diro checkout (the DiracoDiro site), where payment links are paid. `DiroCheckoutURL` in Info.plist.
    static let checkoutBaseURL = configuredURL("DiroCheckoutURL") ?? URL(string: "https://diro.diraco.com")!

    /// The Diraco Pay site: "Log in with AUTHENTIC", the Wireless Gateway, and the app's way to the banking backend.
    /// `DiroPaySiteURL` in Info.plist. A test build can point both at a local server (http on the local network only).
    static let paySiteURL = configuredURL("DiroPaySiteURL") ?? URL(string: "https://pay.diraco.com")!

    /// An address from Info.plist: https anywhere, http only for this Mac or the local network (simulator and dev).
    private static func configuredURL(_ key: String) -> URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String, !text.isEmpty,
              let url = URL(string: text), let host = url.host?.lowercased() else { return nil }
        if url.scheme == "https" { return url }
        let local = host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local")
            || host.hasPrefix("10.") || host.hasPrefix("192.168.")
        return url.scheme == "http" && local ? url : nil
    }

    /// Sign in with DIRACO: this app's registration on the DIRACO Auth server (public client, PKCE, no secret).
    /// Each DIRACO app has its own client id; Diro on iPhone is `diraco-diro-ios`. Registered with:
    ///   npm run register-app -- --id diraco-diro-ios --name "Diro" --company "Arabic Diraco" --public --require-pkce \
    ///     --callback com.diraco.diro:/oauth/callback --post-logout com.diraco.diro:/oauth/signed-out
    static let authClientID = "diraco-diro-ios"
    static let authCallbackURL = URL(string: "com.diraco.diro:/oauth/callback")!
    static let authSignedOutURL = URL(string: "com.diraco.diro:/oauth/signed-out")!

    /// The DIRACO auth platform (forgot password, sign up, account settings).
    static let authSiteURL = URL(string: "https://auth.diraco.com")!

    /// The Diraco Pay backend as the app reaches it: through the Pay site (`/api/app/backend/api/v1/…`), which checks
    /// the app's AUTHENTIC session and forwards the call with a full-access banking token made on the server. The
    /// backend itself stays private, and its tokens and the service key never reach the phone.
    static let diroAccountBaseURL: URL? = paySiteURL.appendingPathComponent("api/app/backend")
    /// Your customer in Diraco Pay (`/api/v1/diro/accounts/{ref}` and `/api/v1/banking/customers/{ref}`), found after
    /// you log in with AUTHENTIC (`BankConnection`). Nil (signed out, or no Diro account yet) keeps the sandbox.
    static var diroAccountReference: String? { BankConnection.reference }
    static var bankingCustomerReference: String? { BankConnection.reference }
    /// "test" until DIRO is approved for live payments.
    static let diroMode = "test"
    /// Passkeys: the relying party (auth.diraco.com) and the auth API that makes and checks the challenges
    /// (`/api/v1/auth/passkeys/…`, see docs/BACKEND-AND-COMPLIANCE.md). Nil until the auth site supports passkeys;
    /// the app also needs `webcredentials:auth.diraco.com` (in Diro.entitlements) and the site's
    /// apple-app-site-association listing this app.
    static let passkeyRelyingParty: String? = nil
    static let authAPIBaseURL: URL? = nil

    /// The token for `diroAccountBaseURL`: the Diraco Pay session from "Log in with AUTHENTIC". The Pay site is the
    /// sign-in broker: it swaps this session for a short-lived backend token with `"access": "full"` (made with the
    /// service key, `POST /api/v1/diraco-pay/session`), so changes to money work from the app. Nil when signed out.
    static func diroAccessToken() async -> String? {
        guard let session = paySessionStore.load(), !session.isExpired else { return nil }
        return session.token
    }

    /// Signed in with "Log in with AUTHENTIC" on this phone, and the session is still valid.
    static var hasPaySession: Bool {
        guard let session = paySessionStore.load() else { return false }
        return !session.isExpired
    }

    // MARK: Clients

    static let api: DiracoAPIClient? = apiBaseURL.map { DiracoAPIClient(baseURL: $0) }

    static let pay = DiracoPay(checkoutBaseURL: checkoutBaseURL, siteURL: paySiteURL)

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
        BankConnection.forget()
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

/// Which Diraco Pay customer this phone works with, found after "Log in with AUTHENTIC".
///
/// Asks the backend (through the Pay site) for the person's customers, `GET /api/v1/banking/customers`, and keeps the
/// reference of their active personal customer (or else their first active one). Only that reference and its status
/// are kept, in UserDefaults: they are no secret, and every call still needs the session. Until a customer is active the
/// bank screens stay in the sandbox. Someone without one opens it in the app (`open`, Identity verification); Diraco Pay
/// checks the details before it becomes active.
enum BankConnection {
    private static let referenceKey = "DiroBankCustomerReference"
    private static let statusKey = "DiroBankCustomerStatus"
    /// Posted when the customer or its status changed, so screens that show the bank load again.
    static let changed = Notification.Name("DiroBankConnectionChanged")

    enum Status: String { case unknown, noAccount, pending, active }

    /// The active customer the bank screens use; nil while there is none (sandbox).
    static var reference: String? {
        status == .active ? UserDefaults.standard.string(forKey: referenceKey) : nil
    }

    static var status: Status {
        Status(rawValue: UserDefaults.standard.string(forKey: statusKey) ?? "") ?? .unknown
    }

    static func forget() { store(reference: nil, status: .unknown) }

    private static func store(reference: String?, status: Status) {
        let d = UserDefaults.standard
        guard d.string(forKey: referenceKey) != reference || self.status != status else { return }
        if let reference = reference { d.set(reference, forKey: referenceKey) } else { d.removeObject(forKey: referenceKey) }
        d.set(status.rawValue, forKey: statusKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    private struct Membership: Decodable {
        let reference: String
        let type: String
        let status: String
    }

    enum Failure: LocalizedError {
        case signedOut, offline, refused(String)
        var errorDescription: String? {
            switch self {
            case .signedOut: return "Log in with AUTHENTIC again."
            case .offline: return "Diraco Pay can't be reached right now. Please try again."
            case .refused(let message): return message
            }
        }
    }

    private static func request(_ method: String, body: [String: Any]? = nil) async throws -> (Data, Int) {
        guard let base = DiracoServices.diroAccountBaseURL, let token = await DiracoServices.diroAccessToken() else { throw Failure.signedOut }
        var req = URLRequest(url: base.appendingPathComponent("api/v1/banking/customers"), timeoutInterval: 20)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body = body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        guard let reply = try? await URLSession.shared.data(for: req),
              let status = (reply.1 as? HTTPURLResponse)?.statusCode else { throw Failure.offline }
        if status == 401 { throw Failure.signedOut }
        return (reply.0, status)
    }

    /// Looks the customer up again. Keeps what it knew when the network is down.
    @discardableResult
    static func refresh() async -> Status {
        do {
            let (data, code) = try await request("GET")
            guard code == 200, let list = try? JSONDecoder().decode([Membership].self, from: data) else { return status }
            let active = list.filter { $0.status == "active" }
            if let chosen = active.first(where: { $0.type == "personal" }) ?? active.first {
                store(reference: chosen.reference, status: .active)
            } else if let waiting = list.first(where: { $0.status == "pending" }) {
                store(reference: waiting.reference, status: .pending)
            } else {
                store(reference: nil, status: .noAccount)
            }
        } catch Failure.signedOut {
            forget()
        } catch {}
        return status
    }

    /// Opens a personal Diro account (`POST /api/v1/banking/customers`). It starts as pending: Diraco Pay checks the
    /// person (KYC and sanctions screening) and a compliance officer approves it.
    static func open(legalName: String, dateOfBirth: Date, country: String, phone: String?, currency: String) async throws {
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(identifier: "UTC")
        day.dateFormat = "yyyy-MM-dd"
        var body: [String: Any] = ["type": "personal", "legalName": legalName, "dateOfBirth": day.string(from: dateOfBirth),
                                   "countryCode": country, "currency": currency]
        if let phone = phone, !phone.isEmpty { body["phone"] = phone }
        let (data, code) = try await request("POST", body: body)
        guard (200..<300).contains(code) else {
            struct Problem: Decodable {
                struct Inner: Decodable { let message: String?; let details: [String: [String]]? }
                let error: Inner?
            }
            let problem = try? JSONDecoder().decode(Problem.self, from: data)
            let detail = problem?.error?.details?.values.first?.first
            throw Failure.refused(detail ?? problem?.error?.message ?? "Diraco Pay answered \(code).")
        }
        await refresh()
    }
}
