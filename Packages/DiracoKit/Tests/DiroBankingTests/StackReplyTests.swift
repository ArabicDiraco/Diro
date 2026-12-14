import XCTest
@testable import DiroBanking

/// Real replies from a test gateway in front of Keycloak, Formance Ledger, Kafka and Apache Fineract
/// (see docs/BACKEND-STACK-CHECK.md), decoded with the app's own `BankingDTO.decoder`.
final class StackReplyTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try BankingDTO.decoder.decode(T.self, from: Data(json.utf8))
    }

    func testFormanceOverview() throws {
        let o = try decode(BankingDTO.Overview.self, #"{"accounts":[{"id":"00410200-66b7-44d9-a7d5-67ffea4fe11c","number":"000000000001","name":"Main","currency":"AED","kind":"current","status":"active","balance":{"available":"5000.00","ledger":"5000.00","held":"0.00"}},{"id":"f0aae409-8c8f-4ec9-9ea3-19f80b7f711f","number":"000000000002","name":"Travel","currency":"EUR","kind":"current","status":"active","balance":{"available":"0.00","ledger":"0.00","held":"0.00"}}],"recent":[{"postingId":"944c903e-fa36-5697-ab03-ba9e72f6b3ce","transactionId":"6f606ce6-34ad-5c01-b8f1-87feab7fe315","transactionReference":"TX-00000001","kind":"incoming","description":"Salary","amount":"5000.00","currency":"AED","balanceAfter":"5000.00","accountId":"00410200-66b7-44d9-a7d5-67ffea4fe11c","postedAtUtc":"2026-12-14T20:51:09.43082Z","transferId":null,"cardId":null}],"pendingApprovals":0,"unreadNotifications":0}"#)
        XCTAssertEqual(o.accounts.count, 2)
        XCTAssertEqual(o.accounts.first { $0.currency == "AED" }?.balance.available, "5000.00")
        XCTAssertEqual(o.recent.first?.amount, "5000.00")
    }

    func testFormanceAccounts() throws {
        let a = try decode([BankingDTO.Account].self, #"[{"id":"00410200-66b7-44d9-a7d5-67ffea4fe11c","number":"000000000001","name":"Main","currency":"AED","kind":"current","status":"active","balance":{"available":"3749.50","ledger":"3749.50","held":"0.00"}},{"id":"f0aae409-8c8f-4ec9-9ea3-19f80b7f711f","number":"000000000002","name":"Travel","currency":"EUR","kind":"current","status":"active","balance":{"available":"0.00","ledger":"0.00","held":"0.00"}}]"#)
        XCTAssertEqual(Amounts.fromWire(a.first { $0.currency == "AED" }?.balance.available), Decimal(string: "3749.50"))
        _ = try decode(BankingDTO.Account.self, #"{"id":"00410200-66b7-44d9-a7d5-67ffea4fe11c","number":"000000000001","name":"Main","currency":"AED","kind":"current","status":"active","balance":{"available":"0.00","ledger":"0.00","held":"0.00"}}"#)
    }

    /// Formance sends six fraction digits ("…41.814752Z"); Diro's parser keeps the order.
    func testFormanceActivityWithMicrosecondDates() throws {
        let p = try decode(BankingDTO.Page<BankingDTO.Activity>.self, #"{"items":[{"postingId":"1fb9320a-354a-53ef-844c-77fe2f39f3fe","transactionId":"1379cfdd-171d-54de-912e-344e2f8d2702","transactionReference":"TX-00000005","kind":"posting","description":"","amount":"100.00","currency":"AED","balanceAfter":"3749.50","accountId":"00410200-66b7-44d9-a7d5-67ffea4fe11c","postedAtUtc":"2026-12-14T20:51:09.699147Z","transferId":null,"cardId":null},{"postingId":"26aeebb0-336e-5a44-bb60-ff8752980de7","transactionId":"a2dc8406-567c-5f13-87bf-11e5ba49e3ec","transactionReference":"TRF-B6362CC6","kind":"transfer","description":"Rent share","amount":"-100.00","currency":"AED","balanceAfter":"3649.50","accountId":"00410200-66b7-44d9-a7d5-67ffea4fe11c","postedAtUtc":"2026-12-14T20:51:09.674388Z","transferId":"b6362cc6-379a-4d00-904e-5926762c034a","cardId":null},{"postingId":"5e3ffc93-83f0-552c-8fc3-5c529a83fc01","transactionId":"fc4d5a6a-b4ff-59dc-a271-6ba285fb0c45","transactionReference":"TRF-AB4F8513","kind":"transfer","description":"Rent share","amount":"-1250.50","currency":"AED","balanceAfter":"3749.50","accountId":"00410200-66b7-44d9-a7d5-67ffea4fe11c","postedAtUtc":"2026-12-14T20:51:09.520783Z","transferId":"ab4f8513-8027-45db-af51-d0e108e37158","cardId":null},{"postingId":"944c903e-fa36-5697-ab03-ba9e72f6b3ce","transactionId":"6f606ce6-34ad-5c01-b8f1-87feab7fe315","transactionReference":"TX-00000001","kind":"incoming","description":"Salary","amount":"5000.00","currency":"AED","balanceAfter":"5000.00","accountId":"00410200-66b7-44d9-a7d5-67ffea4fe11c","postedAtUtc":"2026-12-14T20:51:09.43082Z","transferId":null,"cardId":null}],"total":4,"page":1,"pageSize":50}"#)
        XCTAssertEqual(p.items.map(\.amount), ["100.00", "-100.00", "-1250.50", "5000.00"])
        XCTAssertEqual(p.items.last?.balanceAfter, "5000.00")
        XCTAssertNotNil(p.items[2].transferId)
        XCTAssertTrue(zip(p.items, p.items.dropFirst()).allSatisfy { $0.postedAtUtc >= $1.postedAtUtc })
    }

    func testFormanceTransfers() throws {
        let done = try decode(BankingDTO.Transfer.self, #"{"id":"ab4f8513-8027-45db-af51-d0e108e37158","reference":"TRF-AB4F8513","type":"internal","fromAccountId":"00410200-66b7-44d9-a7d5-67ffea4fe11c","toAccountNumber":"000000000003","beneficiaryName":null,"amount":"1250.50","currency":"AED","creditAmount":"1250.50","creditCurrency":"AED","fxRate":null,"fee":"0.00","description":"Rent share","status":"completed","statusReason":null,"rail":"book","providerReference":null,"canCancel":false,"createdAtUtc":"2026-12-14T20:51:09.505Z","completedAtUtc":"2026-12-14T20:51:09.560Z","history":[{"fromStatus":"created","toStatus":"screening","reason":null,"atUtc":"2026-12-14T20:51:09.530Z"},{"fromStatus":"screening","toStatus":"completed","reason":null,"atUtc":"2026-12-14T20:51:09.560Z"}]}"#)
        XCTAssertEqual(done.statusHistory.current, .completed)
        XCTAssertEqual(done.canCancel, false)
        let cancelled = try decode(BankingDTO.Transfer.self, #"{"id":"b6362cc6-379a-4d00-904e-5926762c034a","reference":"TRF-B6362CC6","type":"internal","fromAccountId":"00410200-66b7-44d9-a7d5-67ffea4fe11c","toAccountNumber":"000000000003","beneficiaryName":null,"amount":"100.00","currency":"AED","creditAmount":"100.00","creditCurrency":"AED","fxRate":null,"fee":"0.00","description":"Rent share","status":"cancelled","statusReason":"Cancelled by you","rail":"book","providerReference":null,"canCancel":false,"createdAtUtc":"2026-12-14T20:51:09.661Z","completedAtUtc":"2026-12-14T20:51:09.707Z","history":[{"fromStatus":"created","toStatus":"screening","reason":null,"atUtc":"2026-12-14T20:51:09.683Z"},{"fromStatus":"screening","toStatus":"cancelled","reason":"Cancelled by you","atUtc":"2026-12-14T20:51:09.707Z"}]}"#)
        XCTAssertEqual(cancelled.statusHistory.current, .cancelled)
        XCTAssertEqual(cancelled.statusHistory.events.map(\.status), [.created, .screening, .cancelled])
        XCTAssertEqual(done.statusHistory.events.map(\.status), TransferStatus.steps(for: .book))
        XCTAssertEqual(TransferStatus(backend: cancelled.history?.first?.toStatus ?? ""), .screening)
        let page = try decode(BankingDTO.Page<BankingDTO.Transfer>.self, #"{"items":[{"id":"b6362cc6-379a-4d00-904e-5926762c034a","reference":"TRF-B6362CC6","type":"internal","fromAccountId":"00410200-66b7-44d9-a7d5-67ffea4fe11c","toAccountNumber":"000000000003","beneficiaryName":null,"amount":"100.00","currency":"AED","creditAmount":"100.00","creditCurrency":"AED","fxRate":null,"fee":"0.00","description":"Rent share","status":"cancelled","statusReason":"Cancelled by you","rail":"book","providerReference":null,"canCancel":false,"createdAtUtc":"2026-12-14T20:51:09.661Z","completedAtUtc":"2026-12-14T20:51:09.707Z","history":[{"fromStatus":"created","toStatus":"screening","reason":null,"atUtc":"2026-12-14T20:51:09.683Z"},{"fromStatus":"screening","toStatus":"cancelled","reason":"Cancelled by you","atUtc":"2026-12-14T20:51:09.707Z"}]},{"id":"ab4f8513-8027-45db-af51-d0e108e37158","reference":"TRF-AB4F8513","type":"internal","fromAccountId":"00410200-66b7-44d9-a7d5-67ffea4fe11c","toAccountNumber":"000000000003","beneficiaryName":null,"amount":"1250.50","currency":"AED","creditAmount":"1250.50","creditCurrency":"AED","fxRate":null,"fee":"0.00","description":"Rent share","status":"completed","statusReason":null,"rail":"book","providerReference":null,"canCancel":false,"createdAtUtc":"2026-12-14T20:51:09.505Z","completedAtUtc":"2026-12-14T20:51:09.560Z","history":[{"fromStatus":"created","toStatus":"screening","reason":null,"atUtc":"2026-12-14T20:51:09.530Z"},{"fromStatus":"screening","toStatus":"completed","reason":null,"atUtc":"2026-12-14T20:51:09.560Z"}]}],"total":2,"page":1,"pageSize":50}"#)
        XCTAssertEqual(page.items.count, 2)
    }

    func testFineractAsCore() throws {
        let a = try decode([BankingDTO.Account].self, #"[{"id":"123e37f9-4885-549b-b1c0-157157cf8978","number":"000000003","name":"Diro current account AED 31546","currency":"AED","kind":"savings","status":"active","balance":{"available":"650.00","ledger":"650.00","held":"0.00"}}]"#)
        XCTAssertEqual(a.first?.balance.available, "650.00")
        let p = try decode(BankingDTO.Page<BankingDTO.Activity>.self, #"{"items":[{"postingId":"c168b54b-b603-5ecd-a7f0-c9a4a0ce4145","transactionId":"c168b54b-b603-5ecd-a7f0-c9a4a0ce4145","transactionReference":"FIN-00000007","kind":"withdrawal","description":"Withdrawal","amount":"-250.00","currency":"AED","balanceAfter":"650.00","accountId":"123e37f9-4885-549b-b1c0-157157cf8978","postedAtUtc":"2026-12-14T00:00:00Z","transferId":null,"cardId":null},{"postingId":"c5caebb9-a1ee-50d4-a057-9ef1c4e8939b","transactionId":"c5caebb9-a1ee-50d4-a057-9ef1c4e8939b","transactionReference":"FIN-00000006","kind":"withdrawal","description":"Withdrawal","amount":"-100.00","currency":"AED","balanceAfter":"900.00","accountId":"123e37f9-4885-549b-b1c0-157157cf8978","postedAtUtc":"2026-12-14T00:00:00Z","transferId":null,"cardId":null},{"postingId":"5f4da0be-45f7-5680-8726-7c248a92decf","transactionId":"5f4da0be-45f7-5680-8726-7c248a92decf","transactionReference":"FIN-00000005","kind":"deposit","description":"Deposit","amount":"1000.00","currency":"AED","balanceAfter":"1000.00","accountId":"123e37f9-4885-549b-b1c0-157157cf8978","postedAtUtc":"2026-12-14T00:00:00Z","transferId":null,"cardId":null}],"total":3,"page":1,"pageSize":50}"#)
        XCTAssertEqual(p.items.first?.balanceAfter, "650.00")
    }
}
