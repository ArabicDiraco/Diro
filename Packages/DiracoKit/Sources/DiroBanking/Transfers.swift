import Foundation

/// How a bank transfer travels.
public enum Rail: String, Codable, Sendable, CaseIterable {
    /// Between Diro accounts: instant.
    case book
    /// UAE instant payments (Aani / IPP): seconds, AED only, up to the scheme limit.
    case instant
    /// UAE Funds Transfer System: same or next working day, AED.
    case uaefts
    /// SWIFT: abroad, any of the four currencies, 1–3 working days.
    case swift

    public var title: String {
        switch self {
        case .book: return "Diro to Diro"
        case .instant: return "UAE instant (Aani)"
        case .uaefts: return "UAE bank transfer (UAEFTS)"
        case .swift: return "SWIFT"
        }
    }

    public var arrival: String {
        switch self {
        case .book, .instant: return "In seconds"
        case .uaefts: return "Today or the next working day"
        case .swift: return "In 1–3 working days"
        }
    }

    /// The rails that can carry a transfer to this country in this currency, best first.
    public static func options(country: String, currency: Currency, amountAED: Decimal) -> [Rail] {
        if country == "AE" && currency == .aed {
            return amountAED <= instantLimitAED ? [.instant, .uaefts] : [.uaefts]
        }
        return [.swift]
    }

    /// Per payment on the instant scheme (check the current scheme rules before going live).
    public static let instantLimitAED: Decimal = 50_000
}

/// Who pays the SWIFT charges.
public enum Charges: String, Codable, Sendable, CaseIterable {
    /// You pay all charges; they get the full amount.
    case our = "OUR"
    /// You pay Diro's fee, their bank takes its own.
    case sha = "SHA"
    /// They pay all charges, taken from the amount.
    case ben = "BEN"

    public var title: String {
        switch self {
        case .our: return "I pay all charges"
        case .sha: return "We share the charges"
        case .ben: return "They pay the charges"
        }
    }

    public var detail: String {
        switch self {
        case .our: return "They get the full amount. Costs more."
        case .sha: return "You pay Diro's fee; their bank may take a fee too. The usual choice."
        case .ben: return "No fee for you; their banks take their fees from the amount."
        }
    }
}

/// What a transfer costs the sender, in AED.
public struct TransferFee: Sendable, Equatable {
    public let rail: Rail
    public let charges: Charges
    /// Diro's own fee.
    public let fee: Decimal
    /// Paid up front for the banks in between (OUR only).
    public let correspondentFee: Decimal
    public var total: Decimal { fee + correspondentFee }

    public init(rail: Rail, charges: Charges, fee: Decimal, correspondentFee: Decimal) {
        self.rail = rail
        self.charges = charges
        self.fee = fee
        self.correspondentFee = correspondentFee
    }

    /// Sample price list: Diro to Diro and instant free, UAEFTS AED 2, SWIFT AED 15 (+ AED 35 with OUR, none with BEN).
    public static func price(rail: Rail, charges: Charges = .sha) -> TransferFee {
        switch rail {
        case .book, .instant: return TransferFee(rail: rail, charges: .sha, fee: 0, correspondentFee: 0)
        case .uaefts: return TransferFee(rail: rail, charges: .sha, fee: 2, correspondentFee: 0)
        case .swift:
            switch charges {
            case .our: return TransferFee(rail: rail, charges: charges, fee: 15, correspondentFee: 35)
            case .sha: return TransferFee(rail: rail, charges: charges, fee: 15, correspondentFee: 0)
            case .ben: return TransferFee(rail: rail, charges: charges, fee: 0, correspondentFee: 0)
            }
        }
    }
}

/// Where a payment is. The backend's words map onto these (`init(backend:)`).
public enum TransferStatus: String, Codable, Sendable, CaseIterable {
    case created, screening, onHold, awaitingApproval, processing, sent, completed, failed, returned, cancelled, refunded

    public init(backend: String) {
        switch backend.lowercased().replacingOccurrences(of: "_", with: "") {
        case "created", "new", "draft": self = .created
        case "screening", "checking", "pendingscreening": self = .screening
        case "onhold", "held", "review", "compliancehold": self = .onHold
        case "awaitingapproval", "pendingapproval", "approval": self = .awaitingApproval
        case "processing", "pending", "submitted", "queued": self = .processing
        case "sent", "intransit", "senttorail", "dispatched": self = .sent
        case "completed", "complete", "succeeded", "settled", "paid", "posted": self = .completed
        case "failed", "rejected", "declined", "error": self = .failed
        case "returned", "bounced": self = .returned
        case "cancelled", "canceled", "voided": self = .cancelled
        case "refunded", "reversed": self = .refunded
        default: self = .processing
        }
    }

    public var title: String {
        switch self {
        case .created: return "Created"
        case .screening: return "Being checked"
        case .onHold: return "On hold for a check"
        case .awaitingApproval: return "Waiting for approval"
        case .processing: return "Processing"
        case .sent: return "Sent"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .returned: return "Returned"
        case .cancelled: return "Cancelled"
        case .refunded: return "Refunded"
        }
    }

    public var isFinal: Bool { [.completed, .failed, .returned, .cancelled, .refunded].contains(self) }
    public var isProblem: Bool { [.failed, .returned, .onHold].contains(self) }
    /// You can still stop it.
    public var canCancel: Bool { [.created, .screening, .awaitingApproval].contains(self) }

    /// Allowed moves; anything else is a bug or an out-of-order event and is ignored.
    public func canMove(to next: TransferStatus) -> Bool {
        if self == next { return false }
        switch self {
        case .created: return [.screening, .processing, .awaitingApproval, .cancelled, .failed].contains(next)
        case .screening: return [.onHold, .awaitingApproval, .processing, .cancelled, .failed].contains(next)
        case .onHold: return [.screening, .processing, .cancelled, .failed].contains(next)
        case .awaitingApproval: return [.processing, .cancelled, .failed].contains(next)
        case .processing: return [.sent, .completed, .failed].contains(next)
        case .sent: return [.completed, .returned, .failed].contains(next)
        case .completed: return [.refunded, .returned].contains(next)
        case .failed, .returned, .cancelled, .refunded: return false
        }
    }

    /// The steps shown on the status page for a rail, in order.
    public static func steps(for rail: Rail) -> [TransferStatus] {
        switch rail {
        case .book, .instant: return [.created, .screening, .completed]
        case .uaefts: return [.created, .screening, .processing, .completed]
        case .swift: return [.created, .screening, .processing, .sent, .completed]
        }
    }
}

public struct StatusEvent: Codable, Sendable, Equatable {
    public let status: TransferStatus
    public let at: Date
    public let note: String?

    public init(status: TransferStatus, at: Date, note: String? = nil) {
        self.status = status
        self.at = at
        self.note = note
    }
}

/// A status history that only accepts allowed moves.
public struct StatusHistory: Codable, Sendable, Equatable {
    public private(set) var events: [StatusEvent]
    public var current: TransferStatus { events.last?.status ?? .created }

    public init(start: Date = Date()) {
        events = [StatusEvent(status: .created, at: start)]
    }

    /// False when the move isn't allowed (the history is unchanged).
    @discardableResult
    public mutating func move(to status: TransferStatus, at: Date = Date(), note: String? = nil) -> Bool {
        guard current.canMove(to: status) else { return false }
        events.append(StatusEvent(status: status, at: at, note: note))
        return true
    }

    public func date(of status: TransferStatus) -> Date? { events.last { $0.status == status }?.at }
}

public enum TransferReference {
    /// "DRO-7K2M9QXA": short, no 0/O/1/I.
    public static func make() -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return "DRO-" + String((0..<8).map { _ in chars.randomElement() ?? "X" })
    }

    /// SWIFT gpi tracks a payment by its UETR: a version 4 UUID in lower case.
    public static func uetr() -> String { UUID().uuidString.lowercased() }
}
