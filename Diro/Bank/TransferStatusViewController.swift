import DiroBanking
import UIKit

/// Your transfers and exchanges, newest first, each with where it is now.
final class TransfersListViewController: AccountScreen {
    init() { super.init(title: "Transfers") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let engine = PaymentEngine.shared
        let newTransfer = BankButton("New transfer", icon: "paperplane", size: 15)
        newTransfer.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(BeneficiariesViewController(), animated: true)
        }, for: .touchUpInside)
        add(newTransfer, 24)

        let list = engine.payments
        guard !list.isEmpty else {
            add(EmptyStateView(icon: "paperplane", title: "No transfers yet",
                               message: "Send money to a bank in the UAE or abroad and follow it here, step by step, with proof of payment."), 0)
            return
        }
        let active = list.filter { !$0.status.isFinal }
        let done = list.filter { $0.status.isFinal }
        if !active.isEmpty {
            add(caption("ON THE WAY"), 8)
            add(SoftGroup(active.map { self.row($0) }), 24)
        }
        if !done.isEmpty {
            add(caption("DONE"), 8)
            add(SoftGroup(done.map { self.row($0) }), 16)
        }
        add(MoneyUI.footnote(MoneyUI.sandboxNote), 0)
    }

    private func row(_ p: PaymentEngine.Payment) -> UIView {
        let when = DateFormatter.localizedString(from: p.created, dateStyle: .medium, timeStyle: .short)
        let amount = Bank.label("\(p.currency) \(store.amount(p.amount))", .bold, 15, color: Bank.text)
        let detail = "\(TransferStatusViewController.statusWord(p)) · \(p.kind == .transfer ? p.rail.title : p.kind.rawValue) · \(when)"
        return AccountRow(icon: p.kind == .exchange ? "chevron.up.chevron.down" : "paperplane", title: p.payee, detail: detail,
                          trailing: amount) { [weak self] in
            self?.navigationController?.pushViewController(TransferStatusViewController(p.id), animated: true)
        }
    }
}

/// One transfer: the amount and who gets it, a timeline of its steps, the details, proof of payment, and Cancel
/// while it's still being checked.
final class TransferStatusViewController: AccountScreen {
    private let id: UUID

    init(_ id: UUID) {
        self.id = id
        super.init(title: "Transfer")
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func statusWord(_ p: PaymentEngine.Payment) -> String { p.status.title }

    override func render() {
        guard let p = PaymentEngine.shared.payment(id) else {
            add(EmptyStateView(icon: "questionmark", title: "Transfer not found", message: "It may still be loading. Pull down to refresh."), 0)
            return
        }
        title = p.kind == .exchange ? "Exchange" : (p.kind == .refund ? "Refund" : "Transfer")

        // Amount, who, and the status as a coloured label.
        let (fg, bg) = Self.colors(p.status)
        let hero = Bank.vstack([
            Bank.label("\(p.currency) \(store.amount(p.amount))", .heavy, 34, color: Bank.text, style: .largeTitle),
            Bank.label("To \(p.payee)", .bold, 16, color: Bank.text, lines: 0),
            Bank.hstack([MoneyUI.pill(p.status.title, fg, bg), UIView()]),
        ], spacing: 8)
        add(PanelView(hero, padding: 20, color: Bank.panel, radius: 20), 12)
        if p.status == .onHold {
            add(PanelView(Bank.label("We're checking this payment, as UAE rules ask for some transfers. This usually takes less than a working day. You don't need to do anything; we'll tell you when it moves.",
                                     .regular, 14, color: Bank.amberText, lines: 0), padding: 16, color: Bank.amber, radius: 16), 12)
        }
        add(PanelView(timeline(p), padding: 16, color: Bank.panel, radius: 16), 24)

        add(caption("DETAILS"), 8)
        add(SoftGroup(Self.lines(p, wallet: store).map { line -> UIView in
            AccountRow(icon: nil, title: line.0, trailing: Bank.label(line.1, .semibold, 14, color: Bank.text, lines: 2), chevron: false)
        }), 24)

        let proof = BankButton("Proof of payment", icon: "arrow.down.doc", size: 15)
        proof.addAction(UIAction { [weak self, weak proof] _ in
            guard let self = self, let proof = proof else { return }
            self.shareProof(p, from: proof)
        }, for: .touchUpInside)
        add(proof, 10)
        if let uetr = p.uetr {
            let copy = BankButton("Copy SWIFT tracker (UETR)", style: .outline, size: 15)
            copy.addAction(UIAction { [weak copy] _ in
                UIPasteboard.general.string = uetr
                copy?.configuration?.attributedTitle = AttributedString("Copied", attributes: AttributeContainer([.font: Bank.font(.bold, 15, .headline)]))
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }, for: .touchUpInside)
            add(copy, 10)
        }
        if p.status.canCancel && p.kind == .transfer {
            let cancel = BankButton("Cancel transfer", style: .outline, size: 15)
            cancel.configuration?.baseForegroundColor = Bank.red
            cancel.configuration?.background.strokeColor = Bank.red
            cancel.addAction(UIAction { [weak self] _ in self?.askCancel(p) }, for: .touchUpInside)
            add(cancel, 10)
        }
        add(MoneyUI.footnote(p.status.isFinal ? MoneyUI.sandboxNote
                                              : "\(p.rail.arrival). You can cancel while it's being checked. \(MoneyUI.sandboxNote)"), 0)
    }

    /// The steps for its rail: done (filled), now (ring), still to come (grey); a hold, failure or cancel shows where it happened.
    private func timeline(_ p: PaymentEngine.Payment) -> UIView {
        let time = DateFormatter()
        time.dateStyle = .short
        time.timeStyle = .short
        var rows: [UIView] = []
        let events = p.history.events
        for (i, e) in events.enumerated() {
            let isNow = i == events.count - 1 && !p.status.isFinal
            rows.append(step(e.status.title, detail: [time.string(from: e.at), e.note].compactMap { $0 }.joined(separator: " · "),
                             state: isNow ? .now : (e.status.isProblem || e.status == .cancelled ? .problem : .done)))
        }
        if !p.status.isFinal {
            let seen = Set(events.map(\.status))
            for s in TransferStatus.steps(for: p.rail) where !seen.contains(s) {
                rows.append(step(s.title, detail: s == .completed ? p.rail.arrival : nil, state: .later))
            }
        }
        return Bank.vstack(rows, spacing: 14)
    }

    private enum StepState { case done, now, later, problem }

    private func step(_ title: String, detail: String?, state: StepState) -> UIView {
        let dot = UIView()
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 14).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 14).isActive = true
        dot.layer.cornerRadius = 7
        switch state {
        case .done: dot.backgroundColor = Bank.green
        case .problem: dot.backgroundColor = Bank.red
        case .now:
            dot.backgroundColor = Bank.page
            dot.layer.borderWidth = 4
            dot.layer.borderColor = Bank.blue.cgColor
        case .later: dot.backgroundColor = Bank.line
        }
        var texts: [UIView] = [Bank.label(title, state == .later ? .regular : .bold, 15, color: state == .later ? Bank.muted : Bank.text)]
        if let detail = detail, !detail.isEmpty {
            texts.append(Bank.label(detail, .regular, 13, color: Bank.muted, style: .footnote, lines: 0))
        }
        let row = Bank.hstack([dot, Bank.vstack(texts, spacing: 2)], spacing: 12, alignment: .firstBaseline)
        row.alignment = .top
        row.isAccessibilityElement = true
        row.accessibilityLabel = ([title] + (detail.map { [$0] } ?? [])).joined(separator: ", ")
            + (state == .now ? ", now" : state == .later ? ", still to come" : "")
        return row
    }

    static func colors(_ s: TransferStatus) -> (UIColor, UIColor) {
        switch s {
        case .completed, .refunded: return (Bank.green, Bank.greenSoft)
        case .failed, .returned, .cancelled: return (Bank.red, Bank.panel)
        case .onHold: return (Bank.amberText, Bank.amber)
        default: return (Bank.blue, Bank.blueSoft)
        }
    }

    /// The details on the page and in the proof of payment.
    static func lines(_ p: PaymentEngine.Payment, wallet: WalletStore) -> [(String, String)] {
        var l: [(String, String)] = [("Date", DateFormatter.localizedString(from: p.created, dateStyle: .medium, timeStyle: .short))]
        if !p.payeeAccount.isEmpty {
            l.append((p.payeeAccount.count > 14 ? "IBAN" : "Account", IBAN.formatted(p.payeeAccount)))
        }
        if let bic = p.bic { l.append(("BIC / SWIFT", bic)) }
        if let bank = p.bank { l.append(("Bank", [bank, p.country.map(MoneyStore.countryName)].compactMap { $0 }.joined(separator: ", "))) }
        if p.kind == .transfer { l.append(("Sent by", p.rail.title)) }
        if let charges = p.charges { l.append(("Charges", "\(charges.rawValue) · \(charges.title)")) }
        if let rate = p.rate { l.append(("Rate", "1 \(p.debitCurrency) = \(rate) \(p.currency)")) }
        l.append(("Fee", "\(p.debitCurrency) \(wallet.amount(p.fee))"))
        l.append(("You paid", "\(p.debitCurrency) \(wallet.amount(p.debit))"))
        if let purpose = p.purpose { l.append(("Purpose", purpose)) }
        if let note = p.note { l.append(("Reference for them", note)) }
        l.append(("Diro reference", p.reference))
        if let uetr = p.uetr { l.append(("UETR", uetr)) }
        return l
    }

    private func shareProof(_ p: PaymentEngine.Payment, from source: UIView) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Diro-proof-\(p.reference).pdf")
        let holder = DiracoServices.auth?.currentSession?.user.name ?? "Diro customer"
        do {
            try StatementPDF.proof(p, store: store, holder: holder, lines: Self.lines(p, wallet: store)).write(to: url)
            share([url], from: source)
        } catch {
            notice("Proof of payment", "The document couldn't be made. Please try again.")
        }
    }

    private func askCancel(_ p: PaymentEngine.Payment) {
        let a = UIAlertController(title: "Cancel this transfer?",
                                  message: "\(p.debitCurrency) \(store.amount(p.debit)) comes back to your account.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Keep it", style: .cancel))
        a.addAction(UIAlertAction(title: "Cancel transfer", style: .destructive) { [weak self] _ in
            Task {
                do { try await PaymentEngine.shared.cancel(p.id) } catch {
                    await MainActor.run { if let self = self { MoneyUI.errorAlert(error, on: self) } }
                }
            }
        })
        present(a, animated: true)
    }
}
