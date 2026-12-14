import XCTest
@testable import DiroBanking

/// Real replies from a test gateway in front of Keycloak, Formance Ledger, Kafka and Apache Fineract
/// (see docs/BACKEND-STACK-CHECK.md), decoded with the app's own `BankingDTO.decoder`.
final class StackReplyTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try BankingDTO.decoder.decode(T.self, from: Data(json.utf8))
    }

    func testFormanceOverview() throws {
        let o = try decode(BankingDTO.Overview.self, #"{"accounts":[{"id":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","number":"000000000001","name":"Main","currency":"AED","kind":"current","status":"active","balance":{"available":"5000.00","ledger":"5000.00","held":"0.00"}},{"id":"875a55e1-a9cb-48d7-89ac-6aa1945c5659","number":"000000000002","name":"Travel","currency":"EUR","kind":"current","status":"active","balance":{"available":"0.00","ledger":"0.00","held":"0.00"}}],"recent":[{"postingId":"b16c5d2b-dd66-520b-9e0c-74248a761c6f","transactionId":"a9bfb235-1f71-5408-84cb-356162ae5f14","transactionReference":"TX-00000001","kind":"incoming","description":"Salary","amount":"5000.00","currency":"AED","balanceAfter":"5000.00","accountId":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","postedAtUtc":"2026-12-14T20:54:28.079142Z","transferId":null,"cardId":null}],"pendingApprovals":0,"unreadNotifications":0}"#)
        XCTAssertEqual(o.accounts.count, 2)
        XCTAssertEqual(o.accounts.first { $0.currency == "AED" }?.balance.available, "5000.00")
        XCTAssertEqual(o.recent.first?.amount, "5000.00")
    }

    func testFormanceAccounts() throws {
        let a = try decode([BankingDTO.Account].self, #"[{"id":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","number":"000000000001","name":"Main","currency":"AED","kind":"current","status":"active","balance":{"available":"3749.50","ledger":"3749.50","held":"0.00"}},{"id":"875a55e1-a9cb-48d7-89ac-6aa1945c5659","number":"000000000002","name":"Travel","currency":"EUR","kind":"current","status":"active","balance":{"available":"0.00","ledger":"0.00","held":"0.00"}}]"#)
        XCTAssertEqual(Amounts.fromWire(a.first { $0.currency == "AED" }?.balance.available), Decimal(string: "3749.50"))
        _ = try decode(BankingDTO.Account.self, #"{"id":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","number":"000000000001","name":"Main","currency":"AED","kind":"current","status":"active","balance":{"available":"0.00","ledger":"0.00","held":"0.00"}}"#)
    }

    /// Formance sends six fraction digits ("…41.814752Z"); Diro's parser keeps the order.
    func testFormanceActivityWithMicrosecondDates() throws {
        let p = try decode(BankingDTO.Page<BankingDTO.Activity>.self, #"{"items":[{"postingId":"d5bd4133-0545-59f6-8b62-ddbee48597f0","transactionId":"5c631904-6f13-5002-bdae-1a6db1eb4d59","transactionReference":"TX-00000005","kind":"posting","description":"","amount":"100.00","currency":"AED","balanceAfter":"3749.50","accountId":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","postedAtUtc":"2026-12-14T20:54:28.333781Z","transferId":null,"cardId":null},{"postingId":"a0668cc9-025e-53c6-b9ad-869ba873170c","transactionId":"5f01723e-1463-5597-b5aa-30968c35bf37","transactionReference":"TRF-846EB3B3","kind":"transfer","description":"Rent share","amount":"-100.00","currency":"AED","balanceAfter":"3649.50","accountId":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","postedAtUtc":"2026-12-14T20:54:28.304853Z","transferId":"846eb3b3-f1dd-4716-99c7-21cfd70ab6e3","cardId":null},{"postingId":"9a49aeb3-8eff-5409-8b76-f95dd198fa53","transactionId":"25dafb1f-b32a-535d-92be-0f121c4ddbbf","transactionReference":"TRF-EF78DCAC","kind":"transfer","description":"Rent share","amount":"-1250.50","currency":"AED","balanceAfter":"3749.50","accountId":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","postedAtUtc":"2026-12-14T20:54:28.163781Z","transferId":"ef78dcac-8a37-4631-bd92-8c525c33fad1","cardId":null},{"postingId":"b16c5d2b-dd66-520b-9e0c-74248a761c6f","transactionId":"a9bfb235-1f71-5408-84cb-356162ae5f14","transactionReference":"TX-00000001","kind":"incoming","description":"Salary","amount":"5000.00","currency":"AED","balanceAfter":"5000.00","accountId":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","postedAtUtc":"2026-12-14T20:54:28.079142Z","transferId":null,"cardId":null}],"total":4,"page":1,"pageSize":50}"#)
        XCTAssertEqual(p.items.map(\.amount), ["100.00", "-100.00", "-1250.50", "5000.00"])
        XCTAssertEqual(p.items.last?.balanceAfter, "5000.00")
        XCTAssertNotNil(p.items[2].transferId)
        XCTAssertTrue(zip(p.items, p.items.dropFirst()).allSatisfy { $0.postedAtUtc >= $1.postedAtUtc })
    }

    func testFormanceTransfers() throws {
        let done = try decode(BankingDTO.Transfer.self, #"{"id":"ef78dcac-8a37-4631-bd92-8c525c33fad1","reference":"TRF-EF78DCAC","type":"internal","fromAccountId":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","toAccountNumber":"000000000003","beneficiaryName":null,"amount":"1250.50","currency":"AED","creditAmount":"1250.50","creditCurrency":"AED","fxRate":null,"fee":"0.00","description":"Rent share","status":"completed","statusReason":null,"rail":"book","providerReference":null,"canCancel":false,"createdAtUtc":"2026-12-14T20:54:28.149Z","completedAtUtc":"2026-12-14T20:54:28.202Z","history":[{"fromStatus":"created","toStatus":"screening","reason":null,"atUtc":"2026-12-14T20:54:28.173Z"},{"fromStatus":"screening","toStatus":"processing","reason":null,"atUtc":"2026-12-14T20:54:28.202Z"},{"fromStatus":"processing","toStatus":"completed","reason":null,"atUtc":"2026-12-14T20:54:28.202Z"}]}"#)
        XCTAssertEqual(done.statusHistory.current, .completed)
        XCTAssertEqual(done.canCancel, false)
        let cancelled = try decode(BankingDTO.Transfer.self, #"{"id":"846eb3b3-f1dd-4716-99c7-21cfd70ab6e3","reference":"TRF-846EB3B3","type":"internal","fromAccountId":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","toAccountNumber":"000000000003","beneficiaryName":null,"amount":"100.00","currency":"AED","creditAmount":"100.00","creditCurrency":"AED","fxRate":null,"fee":"0.00","description":"Rent share","status":"cancelled","statusReason":"Cancelled by you","rail":"book","providerReference":null,"canCancel":false,"createdAtUtc":"2026-12-14T20:54:28.292Z","completedAtUtc":"2026-12-14T20:54:28.342Z","history":[{"fromStatus":"created","toStatus":"screening","reason":null,"atUtc":"2026-12-14T20:54:28.313Z"},{"fromStatus":"screening","toStatus":"cancelled","reason":"Cancelled by you","atUtc":"2026-12-14T20:54:28.342Z"}]}"#)
        XCTAssertEqual(cancelled.statusHistory.current, .cancelled)
        XCTAssertEqual(cancelled.statusHistory.events.map(\.status), [.created, .screening, .cancelled])
        XCTAssertEqual(done.statusHistory.events.map(\.status), [.created, .screening, .processing, .completed])
        XCTAssertEqual(TransferStatus(backend: cancelled.history?.first?.toStatus ?? ""), .screening)
        let page = try decode(BankingDTO.Page<BankingDTO.Transfer>.self, #"{"items":[{"id":"846eb3b3-f1dd-4716-99c7-21cfd70ab6e3","reference":"TRF-846EB3B3","type":"internal","fromAccountId":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","toAccountNumber":"000000000003","beneficiaryName":null,"amount":"100.00","currency":"AED","creditAmount":"100.00","creditCurrency":"AED","fxRate":null,"fee":"0.00","description":"Rent share","status":"cancelled","statusReason":"Cancelled by you","rail":"book","providerReference":null,"canCancel":false,"createdAtUtc":"2026-12-14T20:54:28.292Z","completedAtUtc":"2026-12-14T20:54:28.342Z","history":[{"fromStatus":"created","toStatus":"screening","reason":null,"atUtc":"2026-12-14T20:54:28.313Z"},{"fromStatus":"screening","toStatus":"cancelled","reason":"Cancelled by you","atUtc":"2026-12-14T20:54:28.342Z"}]},{"id":"ef78dcac-8a37-4631-bd92-8c525c33fad1","reference":"TRF-EF78DCAC","type":"internal","fromAccountId":"f5c61f6f-a2c6-4e30-ad22-913d4b4e36cd","toAccountNumber":"000000000003","beneficiaryName":null,"amount":"1250.50","currency":"AED","creditAmount":"1250.50","creditCurrency":"AED","fxRate":null,"fee":"0.00","description":"Rent share","status":"completed","statusReason":null,"rail":"book","providerReference":null,"canCancel":false,"createdAtUtc":"2026-12-14T20:54:28.149Z","completedAtUtc":"2026-12-14T20:54:28.202Z","history":[{"fromStatus":"created","toStatus":"screening","reason":null,"atUtc":"2026-12-14T20:54:28.173Z"},{"fromStatus":"screening","toStatus":"processing","reason":null,"atUtc":"2026-12-14T20:54:28.202Z"},{"fromStatus":"processing","toStatus":"completed","reason":null,"atUtc":"2026-12-14T20:54:28.202Z"}]}],"total":2,"page":1,"pageSize":50}"#)
        XCTAssertEqual(page.items.count, 2)
    }

    func testFineractAsCore() throws {
        let a = try decode([BankingDTO.Account].self, #"[{"id":"703560d0-2b93-5304-994c-ee0c653ddce6","number":"000000005","name":"Diro current account AED 19366","currency":"AED","kind":"savings","status":"active","balance":{"available":"650.00","ledger":"650.00","held":"0.00"}}]"#)
        XCTAssertEqual(a.first?.balance.available, "650.00")
        let p = try decode(BankingDTO.Page<BankingDTO.Activity>.self, #"{"items":[{"postingId":"117476d2-0166-57e5-95da-9d8d5edd4ff7","transactionId":"117476d2-0166-57e5-95da-9d8d5edd4ff7","transactionReference":"FIN-00000011","kind":"withdrawal","description":"Withdrawal","amount":"-250.00","currency":"AED","balanceAfter":"650.00","accountId":"703560d0-2b93-5304-994c-ee0c653ddce6","postedAtUtc":"2026-12-14T00:00:00Z","transferId":null,"cardId":null},{"postingId":"51474b39-02a9-59b9-bb8d-478ff371c157","transactionId":"51474b39-02a9-59b9-bb8d-478ff371c157","transactionReference":"FIN-00000010","kind":"withdrawal","description":"Withdrawal","amount":"-100.00","currency":"AED","balanceAfter":"900.00","accountId":"703560d0-2b93-5304-994c-ee0c653ddce6","postedAtUtc":"2026-12-14T00:00:00Z","transferId":null,"cardId":null},{"postingId":"6a834944-73ce-5f95-8b95-b6061544551c","transactionId":"6a834944-73ce-5f95-8b95-b6061544551c","transactionReference":"FIN-00000009","kind":"deposit","description":"Deposit","amount":"1000.00","currency":"AED","balanceAfter":"1000.00","accountId":"703560d0-2b93-5304-994c-ee0c653ddce6","postedAtUtc":"2026-12-14T00:00:00Z","transferId":null,"cardId":null}],"total":3,"page":1,"pageSize":50}"#)
        XCTAssertEqual(p.items.first?.balanceAfter, "650.00")
    }
}
