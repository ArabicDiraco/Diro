import Foundation

/// What Diraco Pay banking sends (`/api/v1/banking/customers/{ref}/…`). Amounts are decimal strings.
/// Field names follow the backend's DTOs (BankingDtos.cs), camelCase.
public enum BankingDTO {
    public struct Balance: Codable, Sendable, Equatable { public let available: String; public let ledger: String?; public let held: String? }

    public struct Account: Codable, Sendable, Equatable {
        public let id: UUID
        public let number: String
        public let name: String
        public let currency: String
        public let kind: String?
        public let status: String
        public let balance: Balance
    }

    public struct Activity: Codable, Sendable, Equatable {
        public let postingId: UUID
        public let transactionId: UUID
        public let transactionReference: String
        public let kind: String
        public let description: String
        public let amount: String
        public let currency: String
        public let balanceAfter: String?
        public let accountId: UUID
        public let postedAtUtc: Date
        public let transferId: UUID?
        public let cardId: UUID?
    }

    public struct Page<T: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
        public let items: [T]
        public let total: Int?
        public let page: Int?
        public let pageSize: Int?
    }

    public struct Overview: Codable, Sendable, Equatable {
        public let accounts: [Account]
        public let recent: [Activity]
        public let pendingApprovals: Int?
        public let unreadNotifications: Int?
    }

    public struct Beneficiary: Codable, Sendable, Equatable {
        public let id: UUID
        public let name: String
        public let type: String
        public let accountNumber: String?
        public let iban: String?
        public let bic: String?
        public let bankName: String?
        public let countryCode: String
        public let currency: String
        public let screeningStatus: String
    }

    public struct Quote: Codable, Sendable, Equatable {
        public let id: UUID
        public let sellCurrency: String
        public let buyCurrency: String
        public let sellAmount: String
        public let buyAmount: String
        public let midRate: String
        public let customerRate: String
        public let spreadBasisPoints: Int?
        public let fee: String
        public let expiresAtUtc: Date
    }

    public struct TransferEvent: Codable, Sendable, Equatable {
        public let fromStatus: String
        public let toStatus: String
        public let reason: String?
        public let atUtc: Date
    }

    public struct Transfer: Codable, Sendable, Equatable {
        public let id: UUID
        public let reference: String
        public let type: String
        public let fromAccountId: UUID
        public let toAccountNumber: String?
        public let beneficiaryName: String?
        public let amount: String
        public let currency: String
        public let creditAmount: String?
        public let creditCurrency: String?
        public let fxRate: String?
        public let fee: String
        public let description: String?
        public let status: String
        public let statusReason: String?
        public let rail: String?
        public let providerReference: String?
        public let canCancel: Bool?
        public let createdAtUtc: Date
        public let completedAtUtc: Date?
        public let history: [TransferEvent]?

        /// The history as `StatusHistory`, skipping moves that aren't allowed.
        public var statusHistory: StatusHistory {
            var h = StatusHistory(start: createdAtUtc)
            for e in (history ?? []).sorted(by: { $0.atUtc < $1.atUtc }) {
                h.move(to: TransferStatus(backend: e.toStatus), at: e.atUtc, note: e.reason)
            }
            let now = TransferStatus(backend: status)
            if h.current != now { h.move(to: now, at: completedAtUtc ?? h.events.last?.at ?? createdAtUtc, note: statusReason) }
            return h
        }
    }

    public struct Card: Codable, Sendable, Equatable {
        public let id: UUID
        public let accountId: UUID
        public let holderName: String?
        public let form: String
        public let brand: String?
        public let last4: String
        public let expiry: String
        public let status: String
        public let dailyLimit: String?
        public let monthlyLimit: String?
        public let onlinePayments: Bool?
        public let contactless: Bool?
        public let currency: String?
    }

    public struct Notification: Codable, Sendable, Equatable {
        public let id: UUID
        public let type: String
        public let title: String
        public let body: String
        public let read: Bool
        public let createdAtUtc: Date
    }

    public struct ErrorBody: Codable, Sendable, Equatable {
        public struct Detail: Codable, Sendable, Equatable { public let code: String?; public let message: String? }
        public let error: Detail?
    }

    /// ISO 8601 with or without fractions; .NET may send 7 fraction digits and no zone.
    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = parseDate(s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(s)"))
        }
        return d
    }()

    public static func parseDate(_ input: String) -> Date? {
        var s = input
        if s.range(of: #"(Z|[+-]\d\d:\d\d)$"#, options: .regularExpression) == nil { s += "Z" }
        // Trim fractions to milliseconds for ISO8601DateFormatter.
        if let r = s.range(of: #"\.\d+"#, options: .regularExpression) {
            let digits = s[r].dropFirst()
            s.replaceSubrange(r, with: "." + String((digits + "000").prefix(3)))
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}
