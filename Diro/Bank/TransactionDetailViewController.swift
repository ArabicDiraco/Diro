import UIKit

/// One transaction in full: amount, who, when, how, reference and status, a PDF receipt, and Report this
/// transaction, after which the dispute or refund case is followed here step by step.
final class TransactionDetailViewController: AccountScreen {
    private let transactionID: UUID
    private let holder: String

    init(_ t: WalletStore.Transaction, holder: String? = nil) {
        transactionID = t.id
        self.holder = holder ?? "Sandbox user"
        super.init(title: "Details")
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var transaction: WalletStore.Transaction? { store.transactions.first { $0.id == transactionID } }

    /// The receipt lines, also used for the PDF.
    private func lines(_ t: WalletStore.Transaction) -> [(String, String)] {
        let when = DateFormatter.localizedString(from: t.date, dateStyle: .long, timeStyle: .short)
        let kind: String
        switch t.kind {
        case .topUp: kind = "Money added"
        case .payment: kind = "Card or link payment"
        case .withdrawal: kind = "Withdrawal"
        case .transfer: kind = "Transfer to a contact"
        case .received: kind = "Received with your pay link"
        }
        return [
            ("Type", kind),
            ("Date", when),
            (t.amount >= 0 ? "From" : "Paid with", t.detail),
            ("Status", "Completed"),
            ("Reference", t.reference),
            ("Fee", "Free"),
        ]
    }

    override func render() {
        guard let t = transaction else {
            add(Bank.label("This transaction is no longer here.", .regular, 15, color: Bank.muted, lines: 0), 0)
            return
        }
        let incoming = t.amount >= 0

        // The top: icon, amount, title.
        let disc = UIView()
        disc.backgroundColor = incoming ? Bank.greenSoft : Bank.blueSoft
        disc.layer.cornerRadius = 28
        let icon = UIImageView(image: Bank.symbol(incoming ? "arrow.down.left" : (t.kind == .transfer ? "paperplane" : "bag"), 22))
        icon.tintColor = incoming ? Bank.green : Bank.ink
        icon.translatesAutoresizingMaskIntoConstraints = false
        disc.addSubview(icon)
        NSLayoutConstraint.activate([
            disc.widthAnchor.constraint(equalToConstant: 56), disc.heightAnchor.constraint(equalToConstant: 56),
            icon.centerXAnchor.constraint(equalTo: disc.centerXAnchor), icon.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
        ])
        let amount = Bank.label(store.signed(t.amount), .heavy, 34, color: incoming ? Bank.green : Bank.text, style: .largeTitle)
        amount.adjustsFontSizeToFitWidth = true
        let title = Bank.label(t.title, .bold, 17, color: Bank.text, style: .headline, lines: 0)
        title.textAlignment = .center
        let top = Bank.vstack([disc, amount, title], spacing: 10, alignment: .center)

        let rows: [UIView] = lines(t).map { pair -> UIView in
            if pair.0 == "Reference" {
                let copy = SmallButton("Copy") { [weak self] b in self?.copyReference(t.reference, button: b) }
                return AccountRow(icon: nil, title: pair.1, detail: pair.0, trailing: copy)
            }
            return AccountRow(icon: nil, title: pair.1, detail: pair.0)
        }

        let pdf = BankButton("Download PDF receipt", icon: "icon-doc", size: 15)
        pdf.addAction(UIAction { [weak self] _ in self?.shareReceipt(t, from: pdf) }, for: .touchUpInside)

        add(top, 24)
        add(SoftGroup(rows), 16)
        add(pdf, 28)

        if let d = store.disputes[t.id] {
            add(caption("YOUR REPORT · \(d.caseNumber)"), 8)
            add(disputeTimeline(d), 12)
            add(Bank.label("Sandbox: the case stays under review. For real, Diraco Pay support decides and you get a notification.",
                           .regular, 13, color: Bank.muted, style: .footnote, lines: 0), 0)
        } else {
            add(caption("SOMETHING WRONG?"), 8)
            add(SoftGroup([
                AccountRow(icon: "icon-info", title: "Report this transaction", detail: "Not recognised, wrong amount, a refund that didn't come") { [weak self] in
                    self?.report(t)
                },
            ]), 0)
        }
    }

    /// Sent → Under review → Decided, with the current stage in blue.
    private func disputeTimeline(_ d: WalletStore.Dispute) -> UIView {
        let opened = DateFormatter.localizedString(from: d.opened, dateStyle: .medium, timeStyle: .short)
        let stages = [("Report sent", opened), ("Under review", "Usually within 5 working days"), ("Decision and refund", "If it's in your favour, the money comes back here")]
        let rows: [UIView] = stages.enumerated().map { item -> UIView in
            let reached = item.offset <= d.stage
            let dot = UIView()
            dot.backgroundColor = reached ? Bank.blue : .white
            dot.layer.cornerRadius = 7
            dot.widthAnchor.constraint(equalToConstant: 14).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 14).isActive = true
            let t = Bank.label(item.element.0, .bold, 15, color: reached ? Bank.text : Bank.muted)
            let s = Bank.label(item.element.1, .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
            let row = Bank.hstack([dot, Bank.vstack([t, s], spacing: 2)], spacing: 12, alignment: .top)
            row.isAccessibilityElement = true
            row.accessibilityLabel = "\(item.element.0), \(reached ? "done" : "not yet"). \(item.element.1)"
            return row
        }
        let reason = Bank.label("Reason: \(d.reason.rawValue)\(d.note.isEmpty ? "" : " · \(d.note)")", .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
        return PanelView(Bank.vstack(rows + [reason], spacing: 14), padding: 16, color: Bank.panel, radius: 16)
    }

    private func report(_ t: WalletStore.Transaction) {
        let form = FormViewController(
            title: "Report",
            intro: "Tell us what's wrong with \(store.signed(t.amount)) · \(t.title). If you don't recognise it, freeze your card first.",
            choices: WalletStore.Dispute.Reason.allCases.map(\.rawValue),
            fields: [.init(label: "More details (optional)", multiline: true, required: false)],
            submit: "Send report"
        ) { [weak self] choice, values in
            let reason = WalletStore.Dispute.Reason(rawValue: choice ?? "") ?? .notRecognised
            self?.store.report(t.id, reason: reason, note: values.first ?? "")
            ProfileStore.shared.add(.security, "Report received", "We're looking into \(t.title). We'll let you know.")
        }
        navigationController?.pushViewController(form, animated: true)
    }

    private func shareReceipt(_ t: WalletStore.Transaction, from source: UIView) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Diro-receipt-\(t.reference).pdf")
        do {
            try StatementPDF.receipt(t, store: store, holder: holder, lines: lines(t)).write(to: url)
            share([url], from: source)
        } catch {
            notice("Receipt", "The receipt couldn't be made. Please try again.")
        }
    }

    private func copyReference(_ reference: String, button: UIButton) {
        UIPasteboard.general.string = reference
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let old = button.configuration?.attributedTitle
        button.configuration?.attributedTitle = AttributedString("Copied", attributes: AttributeContainer([.font: Bank.font(.semibold, 13, .footnote)]))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { button.configuration?.attributedTitle = old }
    }
}
