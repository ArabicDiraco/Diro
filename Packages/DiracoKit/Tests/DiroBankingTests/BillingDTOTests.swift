import XCTest
@testable import DiroBanking

/// Replies captured from the Diraco Pay backend (BillingIntegrationTests), so the app reads what the server sends.
final class BillingDTOTests: XCTestCase {
    private let overview = #"""
{"subscription":{"id":"33237d27-f1fc-4864-9208-9af2c9f2e5f7","status":"active","plan":{"id":"1842d3af-cdb6-4777-84f6-aad7503785ef","key":"business-pro","name":"Business Pro","audience":"business","accountType":"business","monthlyFee":"99.00","customPrice":false,"currency":"AED","pricingVersion":1,"features":[{"key":"payments","label":"Pay and send money"},{"key":"receive","label":"Receive money"},{"key":"savings","label":"Savings accounts"},{"key":"debit_card","label":"Debit card"},{"key":"virtual_cards","label":"Virtual cards"},{"key":"transfers_abroad","label":"Transfers abroad"},{"key":"payment_links","label":"Payment links and QR codes"},{"key":"invoices","label":"Invoices"},{"key":"pos","label":"Card terminal and Tap to Pay (Diraco POS)"},{"key":"multi_user","label":"Several users with roles"},{"key":"dual_approval","label":"Two approvals for large payments"},{"key":"multi_currency","label":"AED, USD, EUR and more"},{"key":"payroll","label":"Salary payments"},{"key":"crypto_wallet","label":"Crypto wallet"}],"disclosures":{"billingFrequency":"Monthly, on the same day each month","firstBilling":"One month after your plan starts; the first month is included","collection":"Taken automatically from your AED account. Never more than your balance: no overdraft, no late fees.","cardIssuance":"Virtual card free; physical card and renewal: as shown when you order it","internationalTransfers":"Fee shown before you confirm each transfer","currencyConversion":"0.5% margin included in the rate shown","taxes":"Prices include 5% UAE VAT","changes":"A new plan starts at your next billing date, so you never pay twice in one month"},"conditions":null,"requiresReview":false,"status":"active","sortOrder":110},"monthlyFee":"99.00","pricingVersion":1,"nextBillingDate":"2027-02-16","billingDay":16,"activatedAtUtc":"2026-12-15T20:52:55.4605819Z","consentAtUtc":"2026-12-15T20:52:55.4605819Z","pendingPlan":null,"pendingFee":null,"pendingFrom":null,"activeDiscount":null},"invoices":[{"id":"c39570eb-a1cb-4acb-a658-f8cfd4bcdcd3","reference":"INV-BHVH7HK879","period":"2027-01","billingDate":"2027-01-16","planName":"Business Pro","planKey":"business-pro","pricingVersion":1,"amount":"99.00","currency":"AED","status":"failed","attempts":1,"nextAttemptAtUtc":"2027-01-17T02:00:00Z","paidAtUtc":null,"bankTransactionId":null,"waiverReason":null,"customerReference":"C-H8S8AXYF"}],"amountDue":"99.00","notes":["A monthly fee couldn\u0027t be taken. Add money to your AED account or pay it now; there are no late fees."]}
"""#

    private let quote = #"""
{"plan":{"id":"e5415a23-5852-4ecf-9e79-5a8a2ae11515","key":"freelancer","name":"Freelancer","audience":"business","accountType":"freelancer","monthlyFee":"35.00","customPrice":false,"currency":"AED","pricingVersion":1,"features":[{"key":"payments","label":"Pay and send money"},{"key":"receive","label":"Receive money"},{"key":"savings","label":"Savings accounts"},{"key":"debit_card","label":"Debit card"},{"key":"virtual_cards","label":"Virtual cards"},{"key":"transfers_abroad","label":"Transfers abroad"},{"key":"payment_links","label":"Payment links and QR codes"},{"key":"invoices","label":"Invoices"},{"key":"pos","label":"Card terminal and Tap to Pay (Diraco POS)"}],"disclosures":{"billingFrequency":"Monthly, on the same day each month","firstBilling":"One month after your plan starts; the first month is included","collection":"Taken automatically from your AED account. Never more than your balance: no overdraft, no late fees.","cardIssuance":"Virtual card free; physical card and renewal: as shown when you order it","internationalTransfers":"Fee shown before you confirm each transfer","currencyConversion":"0.5% margin included in the rate shown","taxes":"Prices include 5% UAE VAT","changes":"A new plan starts at your next billing date, so you never pay twice in one month"},"conditions":null,"requiresReview":false,"status":"active","sortOrder":90},"monthlyFee":"35.00","billingFrequency":"monthly","firstBillingDate":"2027-02-16","effectiveFrom":"2027-02-16","isChange":true,"currentPlan":"Business Pro","currentFee":"99.00","notes":["Your Business Pro plan stays until 2027-02-16; Freelancer starts then. You never pay twice in one month."]}
"""#

    func testOverviewDecodes() throws {
        let o = try BankingDTO.decoder.decode(BillingDTO.Overview.self, from: Data(overview.utf8))
        let sub = try XCTUnwrap(o.subscription)
        XCTAssertEqual(sub.status, "active")
        XCTAssertEqual(sub.plan.key, "business-pro")
        XCTAssertEqual(sub.plan.disclosures["taxes"], "Prices include 5% UAE VAT")
        XCTAssertTrue(sub.plan.features.contains { $0.key == "pos" })
        XCTAssertFalse(sub.plan.isFree)
        XCTAssertNotNil(BillingDTO.day(sub.nextBillingDate))
        XCTAssertEqual(o.invoices.count, 1)
        XCTAssertEqual(o.invoices[0].status, "failed")
        XCTAssertTrue(o.invoices[0].isPayable)
        XCTAssertNotNil(o.invoices[0].nextAttemptAtUtc)
        XCTAssertEqual(Amounts.fromWire(o.amountDue), 99)
    }

    func testQuoteDecodes() throws {
        let q = try BankingDTO.decoder.decode(BillingDTO.Quote.self, from: Data(quote.utf8))
        XCTAssertTrue(q.isChange)
        XCTAssertEqual(q.plan.key, "freelancer")
        XCTAssertEqual(Amounts.fromWire(q.monthlyFee), 35)
        XCTAssertEqual(q.currentPlan, "Business Pro")
        XCTAssertGreaterThan(q.plan.pricingVersion, 0)
    }

    func testDay() {
        XCTAssertNotNil(BillingDTO.day("2027-01-16"))
        XCTAssertNil(BillingDTO.day("soon"))
        XCTAssertNil(BillingDTO.day(nil))
    }
}
