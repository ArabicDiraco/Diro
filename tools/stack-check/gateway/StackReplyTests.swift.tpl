import XCTest
@testable import DiroBanking

/// Real replies from a test gateway in front of Keycloak, Formance Ledger, Kafka and Apache Fineract
/// (see docs/BACKEND-STACK-CHECK.md), decoded with the app's own `BankingDTO.decoder`.
final class StackReplyTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try BankingDTO.decoder.decode(T.self, from: Data(json.utf8))
    }

    func testFormanceOverview() throws {
        let o = try decode(BankingDTO.Overview.self, #"{{overview}}"#)
        XCTAssertEqual(o.accounts.count, 2)
        XCTAssertEqual(o.accounts.first { $0.currency == "AED" }?.balance.available, "5000.00")
        XCTAssertEqual(o.recent.first?.amount, "5000.00")
    }

    func testFormanceAccounts() throws {
        let a = try decode([BankingDTO.Account].self, #"{{accounts}}"#)
        XCTAssertEqual(Amounts.fromWire(a.first { $0.currency == "AED" }?.balance.available), Decimal(string: "3749.50"))
        _ = try decode(BankingDTO.Account.self, #"{{open-account}}"#)
    }

    /// Formance sends six fraction digits ("…41.814752Z"); Diro's parser keeps the order.
    func testFormanceActivityWithMicrosecondDates() throws {
        let p = try decode(BankingDTO.Page<BankingDTO.Activity>.self, #"{{activity}}"#)
        XCTAssertEqual(p.items.map(\.amount), ["100.00", "-100.00", "-1250.50", "5000.00"])
        XCTAssertEqual(p.items.last?.balanceAfter, "5000.00")
        XCTAssertNotNil(p.items[2].transferId)
        XCTAssertTrue(zip(p.items, p.items.dropFirst()).allSatisfy { $0.postedAtUtc >= $1.postedAtUtc })
    }

    func testFormanceTransfers() throws {
        let done = try decode(BankingDTO.Transfer.self, #"{{transfer}}"#)
        XCTAssertEqual(done.statusHistory.current, .completed)
        XCTAssertEqual(done.canCancel, false)
        let cancelled = try decode(BankingDTO.Transfer.self, #"{{transfer-cancelled}}"#)
        XCTAssertEqual(cancelled.statusHistory.current, .cancelled)
        XCTAssertEqual(cancelled.statusHistory.events.map(\.status), [.created, .screening, .cancelled])
        XCTAssertEqual(done.statusHistory.events.map(\.status), [.created, .screening, .processing, .completed])
        XCTAssertEqual(TransferStatus(backend: cancelled.history?.first?.toStatus ?? ""), .screening)
        let page = try decode(BankingDTO.Page<BankingDTO.Transfer>.self, #"{{transfers}}"#)
        XCTAssertEqual(page.items.count, 2)
    }

    func testFineractAsCore() throws {
        let a = try decode([BankingDTO.Account].self, #"{{fineract-accounts}}"#)
        XCTAssertEqual(a.first?.balance.available, "650.00")
        let p = try decode(BankingDTO.Page<BankingDTO.Activity>.self, #"{{fineract-activity}}"#)
        XCTAssertEqual(p.items.first?.balanceAfter, "650.00")
    }
}
