import XCTest
@testable import DiroBanking

private var utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9) -> Date {
    utc.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
}

final class AmountsTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(Amounts.parse("12,50"), Decimal(string: "12.5"))
        XCTAssertEqual(Amounts.parse(" 300 "), 300)
        XCTAssertNil(Amounts.parse("1.234"))
        XCTAssertNil(Amounts.parse("1.2.3"))
        XCTAssertNil(Amounts.parse("abc"))
        XCTAssertNil(Amounts.parse("0"))
        XCTAssertNil(Amounts.parse("-5"))
        XCTAssertNil(Amounts.parse(""))
    }

    func testWireAndRounding() {
        XCTAssertEqual(Amounts.wire(Decimal(string: "1250.5")!), "1250.50")
        XCTAssertEqual(Amounts.wire(Decimal(string: "0.125")!), "0.12")   // half to even
        XCTAssertEqual(Amounts.wire(Decimal(string: "0.135")!), "0.14")
        XCTAssertEqual(Amounts.fromWire("86.50"), Decimal(string: "86.5"))
        XCTAssertNil(Amounts.fromWire(nil))
    }
}

final class IBANTests: XCTestCase {
    func testValidExamples() {
        for iban in ["DE89370400440532013000", "GB29 NWBK 6016 1331 9268 19", "AE070331234567890123456", "NL91ABNA0417164300"] {
            XCTAssertTrue(IBAN.isValid(iban), iban)
        }
    }

    func testInvalid() {
        XCTAssertFalse(IBAN.isValid("DE89370400440532013001"))   // check digits
        XCTAssertFalse(IBAN.isValid("AE07033123456789012345"))   // AE needs 23
        XCTAssertFalse(IBAN.isValid("1234"))
        XCTAssertFalse(IBAN.isValid("DE8937040044053201300Ä"))
    }

    func testFormatAndMask() {
        XCTAssertEqual(IBAN.formatted("ae070331234567890123456"), "AE07 0331 2345 6789 0123 456")
        XCTAssertEqual(IBAN.masked("DE89370400440532013000"), "DE89 •••• 3000")
        XCTAssertEqual(IBAN.country("gb29nwbk60161331926819"), "GB")
    }

    func testBIC() {
        XCTAssertTrue(BIC.isValid("COBADEFF"))
        XCTAssertTrue(BIC.isValid("NWBKGB2LXXX"))
        XCTAssertFalse(BIC.isValid("COBADEF"))
        XCTAssertFalse(BIC.isValid("12BADEFFXXX"))
        XCTAssertEqual(BIC.country("NWBKGB2LXXX"), "GB")
    }
}

final class FXTests: XCTestCase {
    func testQuoteAEDtoEUR() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let q = try FX.quote(sell: .aed, buy: .eur, amount: 1_000, now: now)
        XCTAssertEqual(q.rate, Decimal(string: "0.25"))           // 0.995 / 3.98
        XCTAssertEqual(q.buyAmount, 250)
        XCTAssertEqual(q.fee, 0)
        XCTAssertEqual(q.total, 1_000)
        XCTAssertEqual(q.spreadCost, 5)                             // 1000 − 250 / (1/3.98)
        XCTAssertEqual(q.expires, now.addingTimeInterval(30))
        XCTAssertFalse(q.isExpired(at: now.addingTimeInterval(29)))
        XCTAssertTrue(q.isExpired(at: now.addingTimeInterval(30)))
        XCTAssertEqual(q.secondsLeft(at: now.addingTimeInterval(10.5)), 19)
    }

    func testQuoteUSDtoAEDRoundsHalfEven() throws {
        let q = try FX.quote(sell: .usd, buy: .aed, amount: 100)
        XCTAssertEqual(q.rate, Decimal(string: "3.654138"))
        XCTAssertEqual(q.buyAmount, Decimal(string: "365.41"))
    }

    func testSmallAmountFeeAndErrors() throws {
        XCTAssertEqual(try FX.quote(sell: .aed, buy: .usd, amount: 50).fee, 2)
        XCTAssertThrowsError(try FX.quote(sell: .aed, buy: .aed, amount: 50)) { XCTAssertEqual($0 as? FXError, .sameCurrency) }
        XCTAssertThrowsError(try FX.quote(sell: .aed, buy: .usd, amount: 5)) { XCTAssertEqual($0 as? FXError, .belowMinimum(10)) }
        var rates = FXRates.sample
        rates.aedPerUnit[.gbp] = nil
        XCTAssertThrowsError(try FX.quote(sell: .gbp, buy: .aed, amount: 50, rates: rates)) { XCTAssertEqual($0 as? FXError, .missingRate) }
    }

    func testPairs() {
        XCTAssertEqual(FX.pairs().count, 12)
        XCTAssertFalse(FX.pairs().contains { $0.0 == $0.1 })
    }
}

final class TransferTests: XCTestCase {
    func testRails() {
        XCTAssertEqual(Rail.options(country: "AE", currency: .aed, amountAED: 1_000), [.instant, .uaefts])
        XCTAssertEqual(Rail.options(country: "AE", currency: .aed, amountAED: 80_000), [.uaefts])
        XCTAssertEqual(Rail.options(country: "AE", currency: .usd, amountAED: 100), [.swift])
        XCTAssertEqual(Rail.options(country: "DE", currency: .eur, amountAED: 100), [.swift])
    }

    func testFees() {
        XCTAssertEqual(TransferFee.price(rail: .instant).total, 0)
        XCTAssertEqual(TransferFee.price(rail: .uaefts).total, 2)
        XCTAssertEqual(TransferFee.price(rail: .swift, charges: .sha).total, 15)
        XCTAssertEqual(TransferFee.price(rail: .swift, charges: .our).total, 50)
        XCTAssertEqual(TransferFee.price(rail: .swift, charges: .ben).total, 0)
    }

    func testStatusMachine() {
        var h = StatusHistory(start: day(2026, 12, 1))
        XCTAssertTrue(h.move(to: .screening))
        XCTAssertFalse(h.move(to: .completed))       // can't skip processing after screening
        XCTAssertTrue(h.move(to: .processing))
        XCTAssertTrue(h.move(to: .sent))
        XCTAssertFalse(h.move(to: .cancelled))       // too late to cancel
        XCTAssertTrue(h.move(to: .completed))
        XCTAssertTrue(h.move(to: .refunded))
        XCTAssertFalse(h.move(to: .completed))       // final
        XCTAssertEqual(h.events.map(\.status), [.created, .screening, .processing, .sent, .completed, .refunded])
        XCTAssertTrue(TransferStatus.screening.canCancel)
        XCTAssertFalse(TransferStatus.processing.canCancel)
    }

    func testBackendWords() {
        XCTAssertEqual(TransferStatus(backend: "pending_approval"), .awaitingApproval)
        XCTAssertEqual(TransferStatus(backend: "Completed"), .completed)
        XCTAssertEqual(TransferStatus(backend: "sent_to_rail"), .sent)
        XCTAssertEqual(TransferStatus(backend: "rejected"), .failed)
        XCTAssertEqual(TransferStatus(backend: "something new"), .processing)
    }

    func testSteps() {
        XCTAssertEqual(TransferStatus.steps(for: .swift), [.created, .screening, .processing, .sent, .completed])
        XCTAssertEqual(TransferStatus.steps(for: .instant).last, .completed)
    }

    func testUETRIsLowercaseUUID() {
        let u = TransferReference.uetr()
        XCTAssertNotNil(UUID(uuidString: u))
        XCTAssertEqual(u, u.lowercased())
        XCTAssertTrue(TransferReference.make().hasPrefix("DRO-"))
    }
}

final class CashflowTests: XCTestCase {
    private let entries = [
        CashEntry(date: day(2026, 12, 2), amount: 5_000, category: "Salary"),
        CashEntry(date: day(2026, 12, 3), amount: -412.75, category: "Bills"),
        CashEntry(date: day(2026, 12, 5), amount: -214.30, category: "Groceries"),
        CashEntry(date: day(2026, 12, 9), amount: -86.50, category: "Groceries"),
        CashEntry(date: day(2026, 12, 10), amount: -1_000, category: "Exchange", isInternal: true),
        CashEntry(date: day(2026, 11, 20), amount: -398.10, category: "Bills"),
        CashEntry(date: day(2026, 11, 2), amount: 5_000, category: "Salary"),
    ]

    func testMonthSummary() {
        let s = Cashflow.summary(of: entries, month: day(2026, 12, 13), calendar: utc)
        XCTAssertEqual(s.income, 5_000)
        XCTAssertEqual(s.spending, Decimal(string: "713.55"))
        XCTAssertEqual(s.net, Decimal(string: "4286.45"))
        XCTAssertEqual(s.byCategory.map(\.category), ["Bills", "Groceries"])
        XCTAssertEqual(s.byCategory[1].amount, Decimal(string: "300.8"))
        XCTAssertEqual(s.byCategory[1].count, 2)
    }

    func testSeries() {
        let months = Cashflow.series(of: entries, months: 3, until: day(2026, 12, 13), calendar: utc)
        XCTAssertEqual(months.count, 3)
        XCTAssertEqual(months.map(\.spending), [0, Decimal(string: "398.1")!, Decimal(string: "713.55")!])
        XCTAssertEqual(Cashflow.averageSpending(months), Decimal(string: "555.82"))   // 555.825, half to even
    }

    func testBudget() {
        let b = Budget(category: "Groceries", limit: 500)
        XCTAssertEqual(b.state(spent: 399), .fine)
        XCTAssertEqual(b.state(spent: 400), .nearLimit)
        XCTAssertEqual(b.state(spent: 500), .nearLimit)
        XCTAssertEqual(b.state(spent: 501), .over)
        XCTAssertEqual(b.left(spent: 120), 380)
        XCTAssertEqual(b.fraction(spent: 750), 1)
        XCTAssertEqual(Budget.projected(spent: 300, on: day(2026, 12, 10), calendar: utc), 930)
    }
}

final class RecurrenceTests: XCTestCase {
    func testMonthlyKeepsTheDay() {
        let jan31 = day(2027, 1, 31)
        let feb = Recurrence.monthly.next(after: jan31, anchorDay: 31, calendar: utc)
        XCTAssertEqual(utc.component(.day, from: feb), 28)
        let mar = Recurrence.monthly.next(after: feb, anchorDay: 31, calendar: utc)
        XCTAssertEqual(utc.component(.day, from: mar), 31)
    }

    func testDue() {
        let due = Recurrence.monthly.due(first: day(2027, 1, 31), made: 0, times: nil, now: day(2027, 4, 1), calendar: utc)
        XCTAssertEqual(due.map { utc.component(.day, from: $0) }, [31, 28, 31])
        XCTAssertEqual(Recurrence.monthly.due(first: day(2027, 1, 31), made: 2, times: nil, now: day(2027, 4, 1), calendar: utc).count, 1)
        XCTAssertEqual(Recurrence.weekly.due(first: day(2027, 1, 1), made: 0, times: 2, now: day(2027, 3, 1), calendar: utc).count, 2)
        XCTAssertEqual(Recurrence.once.due(first: day(2027, 1, 1), made: 0, times: 1, now: day(2027, 3, 1), calendar: utc).count, 1)
        XCTAssertTrue(Recurrence.once.due(first: day(2027, 5, 1), made: 0, times: 1, now: day(2027, 3, 1), calendar: utc).isEmpty)
    }
}

final class IdempotencyTests: XCTestCase {
    func testSameKeyRunsOnce() {
        let r = IdempotencyRegistry<String>()
        let key = UUID()
        guard case .proceed = r.claim(key) else { return XCTFail("first claim") }
        guard case .inFlight = r.claim(key) else { return XCTFail("double tap") }
        r.finish(key, "DRO-1")
        guard case .done(let ref) = r.claim(key) else { return XCTFail("retry") }
        XCTAssertEqual(ref, "DRO-1")
    }

    func testReleaseAllowsRetry() {
        let r = IdempotencyRegistry<String>()
        let key = UUID()
        _ = r.claim(key)
        r.release(key)
        guard case .proceed = r.claim(key) else { return XCTFail("retry after failure") }
    }
}

final class TOTPTests: XCTestCase {
    private let secret = Data("12345678901234567890".utf8)

    func testBase32() {
        XCTAssertEqual(TOTP.base32(secret), "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
        XCTAssertEqual(TOTP.base32Decode("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), secret)
        XCTAssertNil(TOTP.base32Decode("1!"))
    }

    #if canImport(CryptoKit)
    /// RFC 6238 appendix B (SHA-1), last six digits.
    func testRFC6238Vectors() {
        XCTAssertEqual(TOTP.code(secret: secret, at: Date(timeIntervalSince1970: 59)), "287082")
        XCTAssertEqual(TOTP.code(secret: secret, at: Date(timeIntervalSince1970: 1_111_111_109)), "081804")
        XCTAssertEqual(TOTP.code(secret: secret, at: Date(timeIntervalSince1970: 1_234_567_890)), "005924")
        XCTAssertEqual(TOTP.code(secret: secret, at: Date(timeIntervalSince1970: 2_000_000_000)), "279037")
        XCTAssertEqual(TOTP.code(secret: secret, at: Date(timeIntervalSince1970: 59), digits: 8), "94287082")
    }

    func testVerifyAllowsOneStepDrift() {
        let now = Date(timeIntervalSince1970: 1_234_567_890)
        let previous = TOTP.code(secret: secret, at: now.addingTimeInterval(-30))
        XCTAssertTrue(TOTP.verify(previous, secret: secret, at: now))
        XCTAssertFalse(TOTP.verify(TOTP.code(secret: secret, at: now.addingTimeInterval(-90)), secret: secret, at: now))
        XCTAssertFalse(TOTP.verify("12345", secret: secret, at: now))
        XCTAssertEqual(TOTP.newSecret().count, 20)
    }
    #endif

    func testProvisioningURI() {
        let url = TOTP.provisioningURI(secret: secret, account: "sara@example.com")?.absoluteString ?? ""
        XCTAssertTrue(url.hasPrefix("otpauth://totp/Diro:sara@example.com?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), url)
        XCTAssertTrue(url.contains("issuer=Diro"))
    }
}

final class DTOTests: XCTestCase {
    func testDotNetDates() {
        XCTAssertEqual(BankingDTO.parseDate("2026-12-13T10:00:00Z"), day(2026, 12, 13, 10))
        XCTAssertEqual(BankingDTO.parseDate("2026-12-13T10:00:00.1234567")?.timeIntervalSince1970 ?? 0,
                       day(2026, 12, 13, 10).timeIntervalSince1970 + 0.123, accuracy: 0.0005)
        XCTAssertEqual(BankingDTO.parseDate("2026-12-13T14:00:00+04:00"), day(2026, 12, 13, 10))
        XCTAssertNil(BankingDTO.parseDate("yesterday"))
    }

    func testTransferDecodesWithHistory() throws {
        let json = """
        {"id":"8C1D5F0E-3F2B-4C1A-9E51-0A6C1B2D3E4F","reference":"TRF-1001","type":"external","customerId":"8C1D5F0E-3F2B-4C1A-9E51-0A6C1B2D3E40",
         "fromAccountId":"8C1D5F0E-3F2B-4C1A-9E51-0A6C1B2D3E41","fromAccountNumber":"1001","toAccountNumber":null,"beneficiaryName":"Hans Becker",
         "amount":"800.00","currency":"AED","creditAmount":"200.00","creditCurrency":"EUR","fxRate":"0.25","fee":"15.00","description":"Family support",
         "status":"sent","statusReason":null,"rail":"swift","providerReference":"UETR-x","transactionId":null,"needsMyApproval":false,"canCancel":false,
         "createdAtUtc":"2026-12-13T08:00:00.0000000","completedAtUtc":null,
         "history":[{"fromStatus":"created","toStatus":"screening","reason":null,"actorType":"system","atUtc":"2026-12-13T08:00:01Z"},
                    {"fromStatus":"screening","toStatus":"processing","reason":null,"actorType":"system","atUtc":"2026-12-13T08:00:05Z"},
                    {"fromStatus":"processing","toStatus":"sent","reason":null,"actorType":"rail","atUtc":"2026-12-13T09:00:00Z"}]}
        """
        let t = try BankingDTO.decoder.decode(BankingDTO.Transfer.self, from: Data(json.utf8))
        XCTAssertEqual(t.beneficiaryName, "Hans Becker")
        XCTAssertEqual(Amounts.fromWire(t.amount), 800)
        XCTAssertEqual(t.statusHistory.events.map(\.status), [.created, .screening, .processing, .sent])
        XCTAssertEqual(t.statusHistory.current, .sent)
    }

    func testAccountAndPage() throws {
        let json = """
        {"items":[{"id":"8C1D5F0E-3F2B-4C1A-9E51-0A6C1B2D3E41","number":"AE070331234567890123456","name":"Current","currency":"AED","kind":"current",
          "status":"active","balance":{"ledger":"250.00","available":"250.00","held":"0.00","ledgerMinor":25000,"availableMinor":25000,"heldMinor":0},
          "createdAtUtc":"2026-01-01T00:00:00Z"}],"total":1,"page":1,"pageSize":25}
        """
        let page = try BankingDTO.decoder.decode(BankingDTO.Page<BankingDTO.Account>.self, from: Data(json.utf8))
        XCTAssertEqual(page.items.first?.balance.available, "250.00")
        XCTAssertEqual(page.total, 1)
    }
}

final class LoadStateTests: XCTestCase {
    func testCaptions() {
        let now = Date(timeIntervalSince1970: 10_000)
        XCTAssertNil(LoadState.sandbox.caption(now: now))
        XCTAssertEqual(LoadState.loaded(now.addingTimeInterval(-30)).caption(now: now), "Up to date")
        XCTAssertEqual(LoadState.loaded(now.addingTimeInterval(-180)).caption(now: now), "Updated 3 min ago")
        XCTAssertEqual(LoadState.offline(since: nil).caption(now: now), "You're offline")
        XCTAssertEqual(Backoff.delay(attempt: 1), 2)
        XCTAssertEqual(Backoff.delay(attempt: 10), 60)
    }
}
