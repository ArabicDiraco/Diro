import DiroBanking
import Foundation

/// Every payment that leaves (or comes back to) your accounts, with where it is now and how it got there.
///
/// Connected to Diraco Pay, the backend is the record: transfers and their status history are loaded from
/// `/banking/customers/{ref}/transfers`, cancelling asks the backend, and `BankSync` keeps them fresh. In the sandbox
/// the engine plays the rails: Aani instant arrives in seconds, UAEFTS in about a minute and SWIFT in two, so you
/// can follow a transfer, cancel it while it's being checked, and download the proof of payment.
final class PaymentEngine {
    static let shared = PaymentEngine()
    static let didChange = Notification.Name("PaymentEngineDidChange")

    enum EngineError: LocalizedError {
        case cannotCancel, cannotRefund, alreadyRefunded, busy
        var errorDescription: String? {
            switch self {
            case .cannotCancel: return "This payment has already gone to the receiving bank and can't be stopped. Ask us for a recall in Help."
            case .cannotRefund: return "Only money you received can be refunded."
            case .alreadyRefunded: return "This payment was already refunded."
            case .busy: return "Still working on it. Wait a moment."
            }
        }
    }

    struct Payment: Identifiable, Equatable {
        enum Kind: String { case transfer = "Transfer", exchange = "Exchange", refund = "Refund" }
        let id: UUID
        /// The idempotency key the payment was made with: the same key again returns this payment.
        let key: UUID
        let kind: Kind
        /// "DRO-7K2M9QXA": on the receipt and the statement.
        let reference: String
        /// SWIFT gpi tracker number (UETR), SWIFT only.
        let uetr: String?
        let rail: Rail
        let charges: Charges?
        let payee: String
        let payeeAccount: String
        let bic: String?
        let bank: String?
        let country: String?
        /// What they get.
        let amount: Decimal
        let currency: String
        /// What left your account, the fee included.
        let debit: Decimal
        let debitCurrency: String
        let fee: Decimal
        let rate: Decimal?
        let purpose: String?
        let note: String?
        let created: Date
        var history: StatusHistory
        var remoteID: UUID?
        /// Sandbox: a name with "test hold" waits for a compliance check.
        var holdForReview = false

        var status: TransferStatus { history.current }
        var isOutgoing: Bool { kind != .refund }
    }

    private(set) var payments: [Payment] = []
    /// Refunds and cancellations in flight, by key: a double tap does it once.
    private let inFlight = IdempotencyRegistry<UUID>()
    private var timer: Timer?

    func payment(_ id: UUID) -> Payment? { payments.first { $0.id == id } }

    func payment(forKey key: UUID) -> Payment? { payments.first { $0.key == key } }

    var active: [Payment] { payments.filter { !$0.status.isFinal } }

    // MARK: Recording

    /// After `MoneyStore.sendAbroad` booked the money.
    func recordTransfer(to b: MoneyStore.Beneficiary, from account: MoneyStore.Account, quote q: MoneyStore.AbroadQuote,
                        purpose: String, note: String, key: UUID, remote: BankingAPI.Transfer?) -> Payment {
        var p = Payment(id: UUID(), key: key, kind: .transfer, reference: remote?.reference ?? TransferReference.make(),
                        uetr: q.rail == .swift ? TransferReference.uetr() : nil, rail: q.rail,
                        charges: q.rail == .swift ? q.charges : nil, payee: b.name, payeeAccount: b.iban,
                        bic: b.bic.isEmpty ? nil : b.bic, bank: b.bank.isEmpty ? nil : b.bank, country: b.country,
                        amount: q.receive, currency: q.currency.rawValue, debit: q.total, debitCurrency: q.from.rawValue,
                        fee: q.fee, rate: q.from == q.currency ? nil : q.rate, purpose: purpose,
                        note: note.isEmpty ? nil : note, created: Date(), history: StatusHistory(), remoteID: remote?.id)
        if let remote = remote {
            p.history = remote.statusHistory
        } else {
            p.holdForReview = b.name.lowercased().contains("test hold")
        }
        payments.insert(p, at: 0)
        changed()
        startClock()
        return p
    }

    /// An exchange between your own accounts: booked at once.
    func recordExchange(_ q: MoneyStore.Quote) {
        var history = StatusHistory()
        history.move(to: .processing)
        history.move(to: .completed)
        payments.insert(Payment(id: UUID(), key: q.id, kind: .exchange, reference: TransferReference.make(), uetr: nil, rail: .book,
                                charges: nil, payee: "\(q.buy.name) account", payeeAccount: "", bic: nil, bank: "Diro", country: "AE",
                                amount: q.buyAmount, currency: q.buy.rawValue, debit: q.total, debitCurrency: q.sell.rawValue,
                                fee: q.fee, rate: q.rate, purpose: nil, note: nil, created: Date(), history: history), at: 0)
        changed()
    }

    // MARK: Cancel and refund

    /// Stops a transfer that hasn't gone to the rail yet; the money comes back.
    func cancel(_ id: UUID) async throws {
        guard let p = payment(id) else { return }
        guard p.status.canCancel else { throw EngineError.cannotCancel }
        switch inFlight.claim(id) {
        case .inFlight: throw EngineError.busy
        case .done: return
        case .proceed: break
        }
        do {
            try await MainActor.run { try BankSync.shared.requireOnline() }
            if let remote = p.remoteID {
                let t = try await BankingAPI.cancelTransfer(remote)
                await MainActor.run { update(id) { $0.history = t.statusHistory } }
                await MoneyStore.shared.refresh()
            } else {
                await MainActor.run {
                    update(id) { $0.history.move(to: .cancelled, note: "Cancelled by you") }
                    if let c = MoneyStore.Currency(rawValue: p.debitCurrency) {
                        MoneyStore.shared.credit(p.debit, currency: c, title: "Cancelled: to \(p.payee)", detail: "Money back")
                    }
                    ProfileStore.shared.add(.outgoing, "Transfer to \(p.payee) cancelled", "\(p.debitCurrency) \(WalletStore.shared.amount(p.debit)) is back in your account.")
                }
            }
            inFlight.finish(id, id)
        } catch {
            inFlight.release(id)
            throw error
        }
    }

    /// Sends money you received back to the person who paid. The same `key` twice refunds once.
    /// Connected, received pay-link payments are refunded by Diraco Pay (`/diro/accounts/{ref}/payments/{id}/refund`).
    @discardableResult
    func refund(_ t: WalletStore.Transaction, amount: Decimal, key: UUID) async throws -> Payment {
        if let earlier = payment(forKey: key) { return earlier }
        guard t.kind == .received || t.kind == .topUp, t.amount > 0 else { throw EngineError.cannotRefund }
        guard amount > 0, amount <= refundable(t) else { throw EngineError.alreadyRefunded }
        switch inFlight.claim(key) {
        case .inFlight: throw EngineError.busy
        case .done: if let p = payment(forKey: key) { return p } else { throw EngineError.busy }
        case .proceed: break
        }
        do {
            try await MainActor.run { try BankSync.shared.requireOnline() }
            if let remote = t.remoteID, DiroAccountService.shared.isConnected {
                try await DiroAccountService.shared.refund(paymentID: remote, amount: amount, key: key)
            }
            let p = await MainActor.run { () -> Payment in
                guard WalletStore.shared.balance >= amount else { return failedRefund(t, amount: amount, key: key) }
                _ = WalletStore.shared.book(-amount, title: "Refund to \(t.counterparty)", detail: "For \(t.reference)", kind: .transfer,
                                            category: .transfers)
                var history = StatusHistory()
                history.move(to: .processing)
                history.move(to: .completed, note: "Refunded")
                let p = Payment(id: UUID(), key: key, kind: .refund, reference: TransferReference.make(), uetr: nil, rail: .book,
                                charges: nil, payee: t.counterparty, payeeAccount: "", bic: nil, bank: nil, country: nil,
                                amount: amount, currency: WalletStore.shared.currency, debit: amount,
                                debitCurrency: WalletStore.shared.currency, fee: 0, rate: nil, purpose: "Refund of \(t.reference)",
                                note: nil, created: Date(), history: history)
                refunds[t.id, default: 0] += amount
                payments.insert(p, at: 0)
                ProfileStore.shared.add(.outgoing, "Refund sent to \(t.counterparty)", "\(p.currency) \(WalletStore.shared.amount(amount)) for \(t.reference).")
                changed()
                return p
            }
            if p.status == .failed { throw MoneyStore.MoneyError.notEnough }
            inFlight.finish(key, p.id)
            return p
        } catch {
            inFlight.release(key)
            throw error
        }
    }

    /// What's left to refund of a payment you received.
    func refundable(_ t: WalletStore.Transaction) -> Decimal { max(0, t.amount - (refunds[t.id] ?? 0)) }

    private var refunds: [UUID: Decimal] = [:]

    private func failedRefund(_ t: WalletStore.Transaction, amount: Decimal, key: UUID) -> Payment {
        var history = StatusHistory()
        history.move(to: .failed, note: "Not enough money")
        return Payment(id: UUID(), key: key, kind: .refund, reference: "", uetr: nil, rail: .book, charges: nil, payee: t.counterparty,
                       payeeAccount: "", bic: nil, bank: nil, country: nil, amount: amount, currency: WalletStore.shared.currency,
                       debit: amount, debitCurrency: WalletStore.shared.currency, fee: 0, rate: nil, purpose: nil, note: nil,
                       created: Date(), history: history)
    }

    // MARK: Sync with Diraco Pay

    /// Loads the latest transfers and their statuses. Keeps what only the phone knows (purpose, BIC).
    func sync() async throws {
        guard BankingAPI.isConnected else { return }
        let page = try await BankingAPI.transfers()
        await MainActor.run {
            for t in page.items {
                let mapped = Self.payment(from: t, keeping: payments.first { $0.remoteID == t.id })
                if let i = payments.firstIndex(where: { $0.remoteID == t.id }) {
                    let before = payments[i].status
                    payments[i] = mapped
                    if before != mapped.status { announce(mapped) }
                } else {
                    payments.append(mapped)
                }
            }
            payments.sort { $0.created > $1.created }
            changed()
        }
    }

    static func payment(from t: BankingAPI.Transfer, keeping old: Payment?) -> Payment {
        let rail = t.rail.flatMap { Rail(rawValue: $0.lowercased()) } ?? (t.type == "external" ? .swift : .book)
        let amount = Amounts.fromWire(t.amount) ?? 0
        let fee = Amounts.fromWire(t.fee) ?? 0
        let kind: Payment.Kind = t.type == "fx" ? .exchange : .transfer
        return Payment(id: old?.id ?? UUID(), key: old?.key ?? t.id, kind: kind, reference: t.reference,
                       uetr: rail == .swift ? (t.providerReference ?? old?.uetr) : nil, rail: rail, charges: old?.charges,
                       payee: t.beneficiaryName ?? t.toAccountNumber ?? "Your account", payeeAccount: t.toAccountNumber ?? old?.payeeAccount ?? "",
                       bic: old?.bic, bank: old?.bank, country: old?.country,
                       amount: Amounts.fromWire(t.creditAmount) ?? amount, currency: t.creditCurrency ?? t.currency,
                       debit: amount + fee, debitCurrency: t.currency, fee: fee, rate: Amounts.fromWire(t.fxRate),
                       purpose: old?.purpose ?? t.description, note: old?.note, created: t.createdAtUtc, history: t.statusHistory,
                       remoteID: t.id)
    }

    // MARK: Sandbox rails

    /// Seconds after creation at which a sandbox transfer reaches each step.
    private static func schedule(_ rail: Rail) -> [(TransferStatus, TimeInterval)] {
        switch rail {
        case .book, .instant: return [(.screening, 1), (.completed, 4)]
        case .uaefts: return [(.screening, 1), (.processing, 20), (.completed, 60)]
        case .swift: return [(.screening, 1), (.processing, 30), (.sent, 60), (.completed, 120)]
        }
    }

    private func startClock() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// Moves sandbox transfers along their rail. Works from the creation time, so it catches up after the app slept.
    private func tick() {
        let now = Date()
        var any = false
        for i in payments.indices where payments[i].remoteID == nil && payments[i].kind == .transfer && !payments[i].status.isFinal {
            let p = payments[i]
            if p.holdForReview {
                if p.status == .screening, now.timeIntervalSince(p.created) > 3 {
                    payments[i].history.move(to: .onHold, note: "Our compliance team is checking this payment")
                    any = true
                    announce(payments[i])
                }
                if p.status == .created, now.timeIntervalSince(p.created) > 1 {
                    payments[i].history.move(to: .screening)
                    any = true
                }
                continue
            }
            for (status, after) in Self.schedule(p.rail) where now.timeIntervalSince(p.created) >= after {
                if payments[i].history.date(of: status) == nil, payments[i].history.move(to: status, at: p.created.addingTimeInterval(after)) {
                    any = true
                    if status == .completed || status == .sent { announce(payments[i]) }
                }
            }
        }
        if any { changed() }
        if active.allSatisfy({ $0.remoteID != nil || $0.holdForReview }) {
            timer?.invalidate()
            timer = nil
        }
    }

    private func announce(_ p: Payment) {
        let amount = "\(p.currency) \(WalletStore.shared.amount(p.amount))"
        switch p.status {
        case .completed: ProfileStore.shared.add(.outgoing, "\(amount) arrived", "\(p.payee) has the money. Proof of payment is on the transfer.")
        case .sent: ProfileStore.shared.add(.outgoing, "\(amount) sent by SWIFT", "With the banks on the way to \(p.payee). Tracker: \(p.uetr ?? p.reference).")
        case .onHold: ProfileStore.shared.add(.security, "Transfer on hold", "We're checking your payment to \(p.payee). This can take a working day; you don't need to do anything.")
        case .failed, .returned: ProfileStore.shared.add(.outgoing, "Transfer to \(p.payee) \(p.status.title.lowercased())", p.history.events.last?.note ?? "The money comes back to your account.")
        default: break
        }
    }

    private func update(_ id: UUID, _ change: (inout Payment) -> Void) {
        guard let i = payments.firstIndex(where: { $0.id == id }) else { return }
        change(&payments[i])
        changed()
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
