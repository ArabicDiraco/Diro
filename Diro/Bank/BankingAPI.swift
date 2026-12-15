import DiroBanking
import Foundation

/// Client for Diraco Pay banking, `/api/v1/banking/customers/{ref}/…` (see `backend/docs/banking/API.md` in DiracoPay).
///
/// The backend owns the money: the double-entry ledger, FX quotes, sanctions screening of beneficiaries,
/// transaction monitoring, four-eyes approval, the audit log and reconciliation all happen there. The app only asks.
/// Amounts travel as decimal strings ("1250.50"). Every transfer carries an `Idempotency-Key`, so a retry after a
/// lost connection returns the first transfer instead of paying twice.
///
/// Used only when `DiracoServices.diroAccountBaseURL` and `bankingCustomerReference` are set and the sign-in broker
/// gives a token (`DiracoServices.diroAccessToken`). Until then `MoneyStore` stays in the sandbox.
enum BankingAPI {
    enum Failure: Error { case notConnected, signedOut, refused(String), http(Int) }

    static var isConnected: Bool { DiracoServices.diroAccountBaseURL != nil && DiracoServices.bankingCustomerReference != nil }

    // The wire types live in DiroBanking (tested against the backend's JSON).
    typealias Account = BankingDTO.Account
    typealias Activity = BankingDTO.Activity
    typealias Overview = BankingDTO.Overview
    typealias Beneficiary = BankingDTO.Beneficiary
    typealias Quote = BankingDTO.Quote
    typealias Transfer = BankingDTO.Transfer
    typealias Card = BankingDTO.Card
    typealias Notice = BankingDTO.Notification

    static func overview() async throws -> Overview { try await call("overview") }

    /// One page of booked money movements, newest first.
    static func activity(account: UUID? = nil, page: Int = 1, pageSize: Int = 50) async throws -> BankingDTO.Page<Activity> {
        var query = [URLQueryItem(name: "page", value: "\(page)"), URLQueryItem(name: "pageSize", value: "\(pageSize)")]
        if let account = account { query.append(URLQueryItem(name: "accountId", value: account.uuidString)) }
        return try await call("activity", query: query)
    }

    static func transfers(page: Int = 1) async throws -> BankingDTO.Page<Transfer> {
        try await call("transfers", query: [URLQueryItem(name: "page", value: "\(page)")])
    }

    /// One transfer with its status history.
    static func transfer(_ id: UUID) async throws -> Transfer { try await call("transfers/\(id.uuidString)") }

    /// Only while it hasn't gone to the payment rail yet (`TransferStatus.canCancel`).
    static func cancelTransfer(_ id: UUID) async throws -> Transfer {
        try await call("transfers/\(id.uuidString)/cancel", method: "POST", body: [:])
    }

    static func cards() async throws -> [Card] { try await call("cards") }

    /// `action`: freeze, unfreeze, activate or cancel.
    static func card(_ id: UUID, _ action: String) async throws -> Card {
        try await call("cards/\(id.uuidString)/\(action)", method: "POST", body: [:])
    }

    static func setCardLimits(_ id: UUID, daily: Decimal?, monthly: Decimal?, online: Bool?, contactless: Bool?) async throws -> Card {
        var body: [String: Any] = [:]
        if let daily = daily { body["dailyLimit"] = Amounts.wire(daily) }
        if let monthly = monthly { body["monthlyLimit"] = Amounts.wire(monthly) }
        if let online = online { body["onlinePayments"] = online }
        if let contactless = contactless { body["contactless"] = contactless }
        return try await call("cards/\(id.uuidString)", method: "PATCH", body: body)
    }

    static func notifications() async throws -> [Notice] { try await call("notifications") }

    static func markNotificationsRead() async throws {
        let _: Empty = try await call("notifications/read", method: "POST", body: [:])
    }

    static func accounts() async throws -> [Account] { try await call("accounts") }

    static func openAccount(currency: String, name: String) async throws -> Account {
        try await call("accounts", method: "POST", body: ["currency": currency, "name": name])
    }

    static func beneficiaries() async throws -> [Beneficiary] { try await call("beneficiaries") }

    /// The backend screens the name against sanctions lists; `screeningStatus` says how that went.
    static func addBeneficiary(name: String, iban: String, bic: String, bankName: String, country: String, currency: String) async throws -> Beneficiary {
        try await call("beneficiaries", method: "POST", body: ["name": name, "type": "external", "iban": iban, "bic": bic,
                                                              "bankName": bankName, "countryCode": country, "currency": currency])
    }

    static func removeBeneficiary(_ id: UUID) async throws {
        let _: Empty = try await call("beneficiaries/\(id.uuidString)", method: "DELETE")
    }

    static func quote(sell: String, buy: String, amount: Decimal) async throws -> Quote {
        try await call("quotes", method: "POST", body: ["sellCurrency": sell, "buyCurrency": buy, "sellAmount": Amounts.wire(amount)])
    }

    /// `type` "fx" (between your own accounts, with a quote) or "external" (to a beneficiary).
    static func transfer(type: String, from: UUID, toAccountNumber: String? = nil, beneficiary: UUID? = nil,
                         amount: Decimal, quote: UUID? = nil, description: String, idempotencyKey: UUID) async throws -> Transfer {
        var body: [String: Any] = ["type": type, "fromAccountId": from.uuidString, "amount": Amounts.wire(amount),
                                      "description": description, "idempotencyKey": idempotencyKey.uuidString]
        if let toAccountNumber = toAccountNumber { body["toAccountNumber"] = toAccountNumber }
        if let beneficiary = beneficiary { body["beneficiaryId"] = beneficiary.uuidString }
        if let quote = quote { body["quoteId"] = quote.uuidString }
        return try await call("transfers", method: "POST", body: body, idempotencyKey: idempotencyKey)
    }

    static func orderVirtualCard(account: UUID) async throws -> Card {
        try await call("cards", method: "POST", body: ["accountId": account.uuidString, "form": "virtual"])
    }

    // MARK: Account plan and monthly fees (prices always come from the server)

    static func billing() async throws -> BillingDTO.Overview { try await call("billing") }

    /// The plans this customer can choose (personal plans for a person, business plans for a business).
    static func billingPlans() async throws -> [BillingDTO.Plan] { try await call("billing/plans") }

    static func billingQuote(plan: String) async throws -> BillingDTO.Quote {
        try await call("billing/quote", query: [URLQueryItem(name: "plan", value: plan)])
    }

    /// Choose a first plan, or (`change`) switch from the next billing date. The customer has seen the
    /// quote for `pricingVersion` and agreed to the terms and to automatic monthly collection.
    static func choosePlan(_ key: String, pricingVersion: Int, change: Bool) async throws -> BillingDTO.Overview {
        try await call(change ? "billing/subscription/change" : "billing/subscription", method: "POST",
                       body: ["planKey": key, "pricingVersion": pricingVersion, "acceptTerms": true, "acceptAutomaticCollection": true])
    }

    static func cancelPlanChange() async throws -> BillingDTO.Overview {
        try await call("billing/subscription/change", method: "DELETE")
    }

    static func payInvoice(_ id: UUID) async throws -> BillingDTO.Invoice {
        try await call("billing/invoices/\(id.uuidString)/pay", method: "POST", body: [:])
    }

    /// The invoice as an HTML page, to save or share.
    static func invoiceDocument(_ id: UUID) async throws -> Data {
        try await raw("billing/invoices/\(id.uuidString)/document", accept: "text/html")
    }

    // MARK: Plumbing

    private struct Empty: Decodable {}

    private static func call<T: Decodable>(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: [String: Any]? = nil,
                                           idempotencyKey: UUID? = nil) async throws -> T {
        let data = try await raw(path, method: method, query: query, body: body, idempotencyKey: idempotencyKey)
        if data.isEmpty, let empty = Empty() as? T { return empty }
        return try BankingDTO.decoder.decode(T.self, from: data)
    }

    private static func raw(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: [String: Any]? = nil,
                            idempotencyKey: UUID? = nil, accept: String = "application/json") async throws -> Data {
        guard let base = DiracoServices.diroAccountBaseURL, let ref = DiracoServices.bankingCustomerReference else { throw Failure.notConnected }
        guard let token = await DiracoServices.diroAccessToken() else { throw Failure.signedOut }
        var url = base.appendingPathComponent("api/v1/banking/customers").appendingPathComponent(ref).appendingPathComponent(path)
        if !query.isEmpty, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = query
            url = parts.url ?? url
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let idempotencyKey = idempotencyKey { req.setValue(idempotencyKey.uuidString, forHTTPHeaderField: "Idempotency-Key") }
        if let body = body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw Failure.signedOut }
        guard (200..<300).contains(status) else {
            if let message = (try? BankingDTO.decoder.decode(BankingDTO.ErrorBody.self, from: data))?.error?.message { throw Failure.refused(message) }
            throw Failure.http(status)
        }
        return status == 204 ? Data() : data
    }
}
