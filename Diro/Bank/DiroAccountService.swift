import Foundation

/// Receiving money through DIRO: your personal pay link (`https://<diro>/t/{token}`) and the payments made on it.
///
/// How it works for real (Diraco Pay backend, `/api/v1/diro/accounts/{reference}`):
/// - `GET  …/pay-link`  your pay link, with its secret 20-character token; `POST …/pay-link` makes it, or gives it a
///   new token so the old address stops working.
/// - Someone opens the link on the Diro site, pays, and the payment is made on your account.
/// - `GET  …/transactions` lists money in and out with who paid; the app checks it while open and adds new paid
///   payments coming in to the balance and Activity ("From …").
///
/// The backend needs a short-lived token for the signed-in person. It is made with the Diraco Pay service key
/// (`POST /api/v1/diraco-pay/session`), which never ships in the app: the app's own server (the sign-in broker)
/// does that exchange and hands the app the token through `DiracoServices.diroAccessToken`.
/// Until `DiracoServices.diroAccountBaseURL` is set, everything here is sandbox: a sample token, and
/// "Simulate a payment" on the Receive screen. No money moves.
final class DiroAccountService {
    static let shared = DiroAccountService()
    /// Posted with `userInfo["transaction"]` when money comes in (the tab bar shows a banner).
    static let didReceive = Notification.Name("DiroAccountServiceDidReceive")

    private let store = WalletStore.shared
    private var timer: Timer?
    private var checking = false
    /// Payment IDs already added, so a payment never counts twice.
    private var seen = Set<String>()

    /// True when the app talks to the Diraco Pay backend; false is the sandbox.
    var isLive: Bool {
        DiracoServices.diroAccountBaseURL != nil && DiracoServices.diroAccountReference != nil
    }

    /// `https://<diro>/t/{token}`, or with `?amount=12.50` to ask for an amount (the pay page fills it in).
    func payURL(amount: Decimal? = nil) -> URL {
        var c = URLComponents(url: DiracoServices.checkoutBaseURL.appendingPathComponent("t").appendingPathComponent(store.payToken),
                              resolvingAgainstBaseURL: false)
        if let amount = amount, amount > 0 {
            c?.queryItems = [URLQueryItem(name: "amount", value: store.plainAmount(amount))]
        }
        return c?.url ?? DiracoServices.checkoutBaseURL
    }

    // MARK: Watching for payments

    /// Checks for new payments now and then every 20 seconds while the app is open (live only).
    func startWatching() {
        guard isLive, timer == nil else { return }
        Task { await refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { await self?.refresh() }
        }
    }

    func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    /// Live: loads the pay link and the paid payments, and adds new ones to the wallet. Sandbox: nothing to do.
    @MainActor
    func refresh() async {
        guard isLive, !checking else { return }
        checking = true
        defer { checking = false }
        do {
            let link: PayLinkAnswer = try await call("pay-link")
            if let token = link.payLink?.payToken, Self.isPayToken(token) { store.setPayToken(token) }
            let page: Page<Transaction> = try await call("transactions", query: [
                URLQueryItem(name: "page", value: "1"),
                URLQueryItem(name: "pageSize", value: "25"),
            ])
            let firstLoad = seen.isEmpty
            let incoming = page.items.filter { $0.direction == "in" && $0.status == "paid" && $0.currency == store.currency }
            for p in incoming.reversed() where !seen.contains(p.id) {
                seen.insert(p.id)
                // On the first load, earlier payments are history, not news: add them quietly.
                let t = store.received(Decimal(p.amount) / 100, from: p.counterparty, note: p.description,
                                       date: p.paidAt ?? p.createdAt, remoteID: p.id)
                if !firstLoad, let t = t {
                    NotificationCenter.default.post(name: Self.didReceive, object: self, userInfo: ["transaction": t])
                }
            }
        } catch {
            print("[DIRO] receive check failed: \(error.localizedDescription)")
        }
    }

    /// Makes a new address: live asks the backend (owners and admins only); the sandbox makes a new sample token.
    @MainActor
    func newPayLink() async throws {
        if isLive {
            let link: PayLinkDTO = try await call("pay-link", method: "POST")
            if let token = link.payToken, Self.isPayToken(token) { store.setPayToken(token) }
        } else {
            store.setPayToken(Self.sampleToken())
        }
    }

    /// Sandbox only: someone pays your link.
    @MainActor
    func simulatePayment() {
        let payers = ["Omar Al Mansoori", "Layla Mansoori", "Ahmed Hassan", "Fatima Noor"]
        let amounts: [Decimal] = [25, 40, 75, 120]
        let t = store.received(amounts.randomElement() ?? 25, from: payers.randomElement() ?? "Someone", note: "Pay link",
                               date: Date(), remoteID: "sample-\(UUID().uuidString)")
        if let t = t { NotificationCenter.default.post(name: Self.didReceive, object: self, userInfo: ["transaction": t]) }
    }

    // MARK: Tokens

    /// 20 lowercase letters and digits, as the backend makes them.
    static func isPayToken(_ s: String) -> Bool {
        s.range(of: "^[0-9a-z]{20}$", options: .regularExpression) != nil
    }

    static func sampleToken() -> String {
        let chars = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        var g = SystemRandomNumberGenerator()
        return String((0..<20).map { _ in chars[Int(g.next() % UInt64(chars.count))] })
    }

    /// Same as `isLive`; the name the payment engine uses.
    var isConnected: Bool { isLive }

    /// Pays back (part of) a payment you received. Needs the Approver role on the account at Diraco Pay.
    /// `amount` in major units ("12.50"); the backend takes minor units. The same `key` twice refunds once.
    func refund(paymentID: String, amount: Decimal, key: UUID) async throws {
        var minor = amount * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &minor, 0, .plain)
        let body: [String: Any] = ["amount": NSDecimalNumber(decimal: rounded).int64Value, "reason": "requested_by_customer"]
        let _: Ignored = try await call("payments/\(paymentID)/refund", method: "POST", body: body, key: key)
    }

    // MARK: Backend

    /// Any JSON answer whose content isn't needed.
    private struct Ignored: Decodable {}

    private struct PayLinkAnswer: Decodable { let payLink: PayLinkDTO? }
    private struct PayLinkDTO: Decodable { let payToken: String?; let payUrl: String? }
    private struct Page<T: Decodable>: Decodable { let items: [T] }
    /// `DiroTransactionDto`: one payment in or out of the account.
    private struct Transaction: Decodable {
        let id: String
        let direction: String      // "in" or "out"
        let status: String         // "paid" once the money is in
        let amount: Int64          // minor units (fils, cents)
        let currency: String
        let counterparty: String   // who paid
        let description: String
        let createdAt: Date
        let paidAt: Date?
    }

    private enum ServiceError: LocalizedError {
        case notConnected, signedOut, http(Int)
        var errorDescription: String? {
            switch self {
            case .notConnected: return "Receiving isn't connected yet."
            case .signedOut: return "Sign in again to see payments."
            case .http(let code): return "Diraco Pay answered \(code)."
            }
        }
    }

    private func call<T: Decodable>(_ path: String, method: String = "GET", query: [URLQueryItem] = [],
                                    body: [String: Any] = [:], key: UUID = UUID()) async throws -> T {
        guard let base = DiracoServices.diroAccountBaseURL, let ref = DiracoServices.diroAccountReference else { throw ServiceError.notConnected }
        guard let token = await DiracoServices.diroAccessToken() else { throw ServiceError.signedOut }
        let url = base.appendingPathComponent("api/v1/diro/accounts").appendingPathComponent(ref).appendingPathComponent(path)
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "mode", value: DiracoServices.diroMode)] + query
        guard let full = c?.url else { throw ServiceError.notConnected }
        var req = URLRequest(url: full, timeoutInterval: 15)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if method == "POST" {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(key.uuidString, forHTTPHeaderField: "Idempotency-Key")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw status == 401 ? ServiceError.signedOut : ServiceError.http(status) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { d in
            let s = try d.singleValueContainer().decode(String.self)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = f.date(from: s) { return date }
            f.formatOptions = [.withInternetDateTime]
            if let date = f.date(from: s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "Date \(s)"))
        }
        return try decoder.decode(T.self, from: data)
    }
}
