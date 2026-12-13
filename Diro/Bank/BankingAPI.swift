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

    struct Balance: Decodable { let available: String }
    struct Account: Decodable { let id: UUID; let number: String; let name: String; let currency: String; let status: String; let balance: Balance }
    struct Beneficiary: Decodable {
        let id: UUID; let name: String; let type: String; let iban: String?; let bic: String?; let bankName: String?
        let countryCode: String; let currency: String; let screeningStatus: String
    }
    struct Quote: Decodable {
        let id: UUID; let sellCurrency: String; let buyCurrency: String; let sellAmount: String; let buyAmount: String
        let customerRate: String; let fee: String; let expiresAtUtc: Date
    }
    struct Transfer: Decodable { let id: UUID; let reference: String; let status: String; let statusReason: String? }
    struct Card: Decodable { let id: UUID; let last4: String; let expiry: String; let status: String; let form: String }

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
        try await call("quotes", method: "POST", body: ["sellCurrency": sell, "buyCurrency": buy, "sellAmount": "\(amount)"])
    }

    /// `type` "fx" (between your own accounts, with a quote) or "external" (to a beneficiary).
    static func transfer(type: String, from: UUID, toAccountNumber: String? = nil, beneficiary: UUID? = nil,
                         amount: Decimal, quote: UUID? = nil, description: String, idempotencyKey: UUID) async throws -> Transfer {
        var body: [String: String] = ["type": type, "fromAccountId": from.uuidString, "amount": "\(amount)",
                                      "description": description, "idempotencyKey": idempotencyKey.uuidString]
        if let toAccountNumber = toAccountNumber { body["toAccountNumber"] = toAccountNumber }
        if let beneficiary = beneficiary { body["beneficiaryId"] = beneficiary.uuidString }
        if let quote = quote { body["quoteId"] = quote.uuidString }
        return try await call("transfers", method: "POST", body: body, idempotencyKey: idempotencyKey)
    }

    static func orderVirtualCard(account: UUID) async throws -> Card {
        try await call("cards", method: "POST", body: ["accountId": account.uuidString, "form": "virtual"])
    }

    // MARK: Plumbing

    private struct Empty: Decodable {}
    private struct ErrorBody: Decodable { struct E: Decodable { let message: String? }; let error: E? }

    private static func call<T: Decodable>(_ path: String, method: String = "GET", body: [String: String]? = nil,
                                           idempotencyKey: UUID? = nil) async throws -> T {
        guard let base = DiracoServices.diroAccountBaseURL, let ref = DiracoServices.bankingCustomerReference else { throw Failure.notConnected }
        guard let token = await DiracoServices.diroAccessToken() else { throw Failure.signedOut }
        let url = base.appendingPathComponent("api/v1/banking/customers").appendingPathComponent(ref).appendingPathComponent(path)
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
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
            if let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error?.message { throw Failure.refused(message) }
            throw Failure.http(status)
        }
        if status == 204 || data.isEmpty, let empty = Empty() as? T { return empty }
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
