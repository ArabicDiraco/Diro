import Foundation

/// Account plans and monthly fees from Diraco Pay (`…/customers/{ref}/billing`). Field names follow the
/// backend's DTOs (BillingModel.cs). Prices are never in the app: they always come from here.
public enum BillingDTO {
    public struct Feature: Codable, Sendable, Equatable { public let key: String; public let label: String }

    public struct Plan: Codable, Sendable, Equatable {
        public let id: UUID
        public let key: String
        public let name: String
        public let audience: String
        public let accountType: String
        /// nil for a price agreed per contract (`customPrice`).
        public let monthlyFee: String?
        public let customPrice: Bool
        public let currency: String
        public let pricingVersion: Int
        public let features: [Feature]
        public let disclosures: [String: String]
        public let conditions: String?
        public let requiresReview: Bool
        public let status: String
        public let sortOrder: Int

        public var isFree: Bool { monthlyFee.flatMap(Amounts.fromWire) == 0 }
    }

    public struct Quote: Codable, Sendable, Equatable {
        public let plan: Plan
        public let monthlyFee: String?
        public let billingFrequency: String
        public let firstBillingDate: String?
        public let effectiveFrom: String
        public let isChange: Bool
        public let currentPlan: String?
        public let currentFee: String?
        public let notes: [String]
    }

    public struct Invoice: Codable, Sendable, Equatable {
        public let id: UUID
        public let reference: String
        public let period: String
        public let billingDate: String
        public let planName: String
        public let planKey: String
        public let pricingVersion: Int
        public let amount: String
        public let currency: String
        /// paid, pending, failed, overdue, waived or cancelled.
        public let status: String
        public let attempts: Int
        public let nextAttemptAtUtc: Date?
        public let paidAtUtc: Date?
        public let waiverReason: String?

        /// The customer can pay it by hand now.
        public var isPayable: Bool { ["pending", "failed", "overdue"].contains(status) }
    }

    public struct Subscription: Codable, Sendable, Equatable {
        public let id: UUID
        /// pending_activation, pending_review, active or cancelled.
        public let status: String
        public let plan: Plan
        public let monthlyFee: String
        public let pricingVersion: Int
        public let nextBillingDate: String?
        public let billingDay: Int
        public let activatedAtUtc: Date?
        public let consentAtUtc: Date
        public let pendingPlan: String?
        public let pendingFee: String?
        public let pendingFrom: String?
        public let activeDiscount: String?
    }

    public struct Overview: Codable, Sendable, Equatable {
        public let subscription: Subscription?
        public let invoices: [Invoice]
        public let amountDue: String?
        public let notes: [String]
    }

    /// "2027-01-15" → a date at noon UTC, for showing; nil when it isn't one.
    public static func day(_ text: String?) -> Date? {
        guard let text = text else { return nil }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}
