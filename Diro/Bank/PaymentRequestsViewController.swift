import UIKit

/// Ask someone for money (a link they pay on the Diro site, with the amount filled in), and requests people sent you.
final class PaymentRequestsViewController: AccountScreen {
    private let money = MoneyStore.shared

    init() { super.init(title: "Requests") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let new = BankButton("Request money", icon: "arrow.down.left", size: 16)
        new.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(NewRequestViewController(), animated: true)
        }, for: .touchUpInside)
        add(new, 24)

        let toMe = money.requests.filter { $0.direction == .received }
        if !toMe.isEmpty {
            add(caption("ASKED OF YOU"), 8)
            add(SoftGroup(toMe.map { r -> UIView in row(r) }), 20)
        }
        let mine = money.requests.filter { $0.direction == .sent }
        add(caption("YOU ASKED"), 8)
        add(mine.isEmpty
            ? PanelView(Bank.label("No requests yet.", .regular, 14, color: Bank.muted), padding: 16, color: Bank.panel, radius: 16) as UIView
            : SoftGroup(mine.map { r -> UIView in row(r) }), 16)
        add(MoneyUI.footnote("A request is your pay link with the amount filled in: they pay on the Diro site, no account needed. \(MoneyUI.sandboxNote)"), 0)
    }

    private func row(_ r: MoneyStore.PaymentRequest) -> UIView {
        let pill: UIView
        switch r.status {
        case .waiting: pill = MoneyUI.pill("\(store.currency) \(store.amount(r.amount))", Bank.text, .white)
        case .paid: pill = MoneyUI.pill("Paid", Bank.green, Bank.greenSoft)
        case .declined: pill = MoneyUI.pill("Declined", Bank.muted, .white)
        case .cancelled: pill = MoneyUI.pill("Cancelled", Bank.muted, .white)
        }
        let when = RelativeDateTimeFormatter().localizedString(for: r.date, relativeTo: Date())
        let who = r.direction == .sent ? "From \(r.person)" : r.person
        let tap: (() -> Void)? = r.status == .waiting ? { [weak self] in self?.manage(r) } : nil
        return AccountRow(icon: nil, title: who, detail: (r.note.isEmpty ? "" : "\(r.note) · ") + when, trailing: pill, onTap: tap)
    }

    private func manage(_ r: MoneyStore.PaymentRequest) {
        let amount = "\(store.currency) \(store.amount(r.amount))"
        let sheet = UIAlertController(title: r.direction == .sent ? "\(amount) from \(r.person)" : "\(r.person) asks \(amount)",
                                      message: r.note.isEmpty ? nil : r.note, preferredStyle: .actionSheet)
        if r.direction == .received {
            let key = UUID()
            sheet.addAction(UIAlertAction(title: "Pay \(amount)", style: .default) { [weak self] _ in
                MoneyUI.confirm("Pay \(amount) to \(r.person)") {
                    do { try MoneyStore.shared.payRequest(r.id, key: key) } catch {
                        if let self = self { MoneyUI.errorAlert(error, on: self) }
                    }
                }
            })
            sheet.addAction(UIAlertAction(title: "Decline", style: .destructive) { _ in MoneyStore.shared.declineRequest(r.id) })
        } else {
            sheet.addAction(UIAlertAction(title: "Send a reminder", style: .default) { [weak self] _ in
                self?.share(r)
            })
            if !BankingAPI.isConnected {
                sheet.addAction(UIAlertAction(title: "Simulate: they paid", style: .default) { _ in MoneyStore.shared.simulatePaid(r.id) })
            }
            sheet.addAction(UIAlertAction(title: "Cancel request", style: .destructive) { _ in MoneyStore.shared.cancelRequest(r.id) })
        }
        sheet.addAction(UIAlertAction(title: "Close", style: .cancel))
        present(sheet, animated: true)
    }

    private func share(_ r: MoneyStore.PaymentRequest) {
        let url = DiroAccountService.shared.payURL(amount: r.amount)
        let text = "Hi \(r.person.split(separator: " ").first ?? ""), a reminder: \(store.currency) \(store.amount(r.amount))"
            + (r.note.isEmpty ? "" : " for \(r.note)") + ". You can pay here:"
        present(UIActivityViewController(activityItems: [text, url], applicationActivities: nil), animated: true)
    }
}

/// From whom (a contact or anyone), how much, what for; then the share sheet with the link.
final class NewRequestViewController: AccountScreen {
    private var person: String?
    private let amount = MoneyUI.field("0.00", keyboard: .decimalPad, label: "Amount")
    private let note = MoneyUI.field("What it's for", label: "What it's for")
    private let error = Bank.label("", .regular, 13, color: Bank.red, style: .footnote, lines: 0)

    init() {
        super.init(title: "Request money")
        amount.0.font = Bank.font(.heavy, 26)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let anyone = "Anyone with the link"
        add(caption("FROM"), 8)
        add(MoneyUI.picker("From", current: person ?? anyone, options: [anyone] + store.contacts.map(\.name)) { [weak self] pick in
            self?.person = pick == anyone ? nil : pick
            self?.redraw()
        }, 16)
        add(caption("AMOUNT (\(store.currency))"), 8)
        add(amount.1, 16)
        add(note.1, 12)
        add(error, 12)
        let send = BankButton("Create and share link", icon: "arrow.up.right", size: 16)
        send.addAction(UIAction { [weak self] _ in self?.create() }, for: .touchUpInside)
        add(send, 0)
    }

    private func redraw() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    private func create() {
        guard let value = MoneyUI.amount(amount.0.text) else { error.text = "Enter the amount."; return }
        let text = (note.0.text ?? "").trimmingCharacters(in: .whitespaces)
        let (r, url) = MoneyStore.shared.requestMoney(from: person ?? "Anyone with the link", amount: value, note: text)
        let message = "Can you pay me \(store.currency) \(store.amount(r.amount))" + (text.isEmpty ? "" : " for \(text)") + "? Pay here:"
        let sheet = UIActivityViewController(activityItems: [message, url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { [weak self] _, _, _, _ in self?.navigationController?.popViewController(animated: true) }
        present(sheet, animated: true)
    }
}
