import UIKit

/// Payments you set up yourself: once on a date (scheduled) or repeating (every week, month or year).
final class ScheduledPaymentsViewController: AccountScreen {
    private let money = MoneyStore.shared

    init() { super.init(title: "Scheduled payments") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        money.runDueOrders()
    }

    override func render() {
        let repeating = money.orders.filter { !$0.isScheduled }
        let once = money.orders.filter(\.isScheduled)
        add(caption("REPEATING"), 8)
        add(repeating.isEmpty ? empty("No repeating payments.") : SoftGroup(repeating.map(row)), 20)
        add(caption("ONCE, ON A DATE"), 8)
        add(once.isEmpty ? empty("Nothing scheduled.") : SoftGroup(once.map(row)), 20)
        let new = BankButton("New payment", icon: "plus", size: 16)
        new.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(NewScheduledPaymentViewController(), animated: true)
        }, for: .touchUpInside)
        add(new, 12)
        add(MoneyUI.footnote("Made at the start of the day. If there isn't enough money, you get a notification and it's tried again the next day. \(MoneyUI.sandboxNote)"), 0)
    }

    private func row(_ o: MoneyStore.StandingOrder) -> UIView {
        let amount = Bank.label("\(store.currency) \(store.amount(o.amount))", .bold, 15, color: o.paused ? Bank.muted : Bank.text)
        let detail = (o.paused ? "Paused · " : "") + (o.note.isEmpty ? "" : "\(o.note) · ") + o.summary
        return AccountRow(icon: o.isScheduled ? "icon-calendar" : "chevron.up.chevron.down", title: o.payee, detail: detail, trailing: amount) { [weak self] in
            self?.manage(o)
        }
    }

    private func empty(_ text: String) -> UIView {
        PanelView(Bank.label(text, .regular, 14, color: Bank.muted), padding: 16, color: Bank.panel, radius: 16)
    }

    private func manage(_ o: MoneyStore.StandingOrder) {
        let sheet = UIAlertController(title: "\(store.currency) \(store.amount(o.amount)) to \(o.payee)", message: o.summary, preferredStyle: .actionSheet)
        if !o.isScheduled {
            sheet.addAction(UIAlertAction(title: o.paused ? "Resume" : "Pause", style: .default) { _ in
                MoneyStore.shared.setPaused(o.id, !o.paused)
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel this payment", style: .destructive) { _ in MoneyStore.shared.cancelOrder(o.id) })
        sheet.addAction(UIAlertAction(title: "Keep", style: .cancel))
        present(sheet, animated: true)
    }
}

/// To whom, how much, from which day, how often, and until when.
final class NewScheduledPaymentViewController: AccountScreen {
    private var payee: WalletStore.Contact?
    private var repeats = MoneyStore.Repeat.monthly
    private var times: Int? = nil
    private let amount = MoneyUI.field("0.00", keyboard: .decimalPad, label: "Amount")
    private let note = MoneyUI.field("What it's for (optional)", label: "Note")
    private let date = UIDatePicker()
    private let error = Bank.label("", .regular, 13, color: Bank.red, style: .footnote, lines: 0)

    init() {
        super.init(title: "New payment")
        payee = WalletStore.shared.contacts.first
        date.datePickerMode = .date
        date.preferredDatePickerStyle = .compact
        date.minimumDate = Date()
        date.tintColor = Bank.blue
        amount.0.font = Bank.font(.heavy, 24)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let contacts = store.contacts
        add(caption("TO"), 8)
        add(MoneyUI.picker("To", current: payee.map { "\($0.name) · \($0.detail)" } ?? "Choose", options: contacts.map { "\($0.name) · \($0.detail)" }) { [weak self] pick in
            self?.payee = contacts.first { "\($0.name) · \($0.detail)" == pick }
            self?.redraw()
        }, 16)
        add(caption("AMOUNT (\(store.currency))"), 8)
        add(amount.1, 16)
        add(caption("HOW OFTEN"), 8)
        add(MoneyUI.picker("How often", current: repeats.rawValue, options: MoneyStore.Repeat.allCases.map(\.rawValue)) { [weak self] pick in
            self?.repeats = MoneyStore.Repeat(rawValue: pick) ?? .monthly
            self?.redraw()
        }, 16)
        let dateRow = Bank.hstack([Bank.label(repeats == .once ? "On" : "First payment", .bold, 15, color: Bank.text), UIView(), date], spacing: 8)
        add(PanelView(dateRow, padding: 10, color: Bank.panel, radius: 12), 16)
        if repeats != .once {
            add(caption("UNTIL"), 8)
            let options = ["Until I cancel", "3 payments", "6 payments", "12 payments", "24 payments"]
            let current = times.map { "\($0) payments" } ?? options[0]
            add(MoneyUI.picker("Until", current: current, options: options) { [weak self] pick in
                self?.times = Int(pick.split(separator: " ").first ?? "")
                self?.redraw()
            }, 16)
        }
        add(note.1, 12)
        add(error, 12)
        let save = BankButton(repeats == .once ? "Schedule payment" : "Set up repeating payment", size: 16)
        save.addAction(UIAction { [weak self] _ in self?.save() }, for: .touchUpInside)
        add(save, 12)
        add(MoneyUI.footnote("You can pause or cancel it any time before the day."), 0)
    }

    private func redraw() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    private func save() {
        guard let p = payee else { error.text = "Choose who to pay."; return }
        guard let value = MoneyUI.amount(amount.0.text) else { error.text = "Enter the amount."; return }
        let text = (note.0.text ?? "").trimmingCharacters(in: .whitespaces)
        let (r, t, first) = (repeats, times, date.date)
        MoneyUI.confirm("Set up a payment to \(p.name)") { [weak self] in
            MoneyStore.shared.addOrder(payee: p.name, detail: p.detail, amount: value, note: text, first: first, repeats: r, times: t)
            MoneyStore.shared.runDueOrders()
            self?.navigationController?.popViewController(animated: true)
        }
    }
}

/// Companies you allowed to collect from your account: what they took last, when next, a cap, and Cancel.
final class DirectDebitsViewController: AccountScreen {
    private let money = MoneyStore.shared

    init() { super.init(title: "Direct debits") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let active = money.directDebits.filter(\.isActive)
        let ended = money.directDebits.filter { !$0.isActive }
        add(caption("ACTIVE"), 8)
        add(active.isEmpty
            ? PanelView(Bank.label("No active direct debits.", .regular, 14, color: Bank.muted), padding: 16, color: Bank.panel, radius: 16) as UIView
            : SoftGroup(active.map { d -> UIView in
                let next = DateFormatter.localizedString(from: d.next, dateStyle: .medium, timeStyle: .none)
                let cap = d.cap.map { " · cap \(store.currency) \(store.amount($0))" } ?? ""
                let amount = Bank.label("\(store.currency) \(store.amount(d.lastAmount))", .bold, 15, color: Bank.text)
                return AccountRow(icon: "icon-doc", title: d.creditor, detail: "\(d.what) · next around \(next)\(cap)", trailing: amount) { [weak self] in
                    self?.manage(d)
                }
            }), 20)
        if !ended.isEmpty {
            add(caption("CANCELLED"), 8)
            add(SoftGroup(ended.map { d -> UIView in
                AccountRow(icon: nil, title: d.creditor, detail: "\(d.what) · ref \(d.reference)", chevron: false)
            }), 20)
        }
        let block = UISwitch()
        block.isOn = money.blockNewDirectDebits
        block.onTintColor = Bank.blue
        block.accessibilityLabel = "Block new direct debits"
        block.addAction(UIAction { _ in MoneyStore.shared.setBlockNewDirectDebits(block.isOn) }, for: .valueChanged)
        add(SoftGroup([AccountRow(icon: "lock", title: "Block new direct debits", detail: "Companies can't set up new ones until you switch this off",
                                  trailing: block, chevron: false)]), 12)
        add(MoneyUI.footnote("A company sets up a direct debit with your IBAN and your permission. Cancelling stops future collections; ask the company to stop the contract too. \(MoneyUI.sandboxNote)"), 0)
    }

    private func manage(_ d: MoneyStore.DirectDebit) {
        let since = DateFormatter.localizedString(from: d.since, dateStyle: .medium, timeStyle: .none)
        let sheet = UIAlertController(title: d.creditor, message: "\(d.what)\nReference \(d.reference) · since \(since)", preferredStyle: .actionSheet)
        for cap in [Decimal(250), 500, 1_000] {
            sheet.addAction(UIAlertAction(title: "Refuse above \(store.currency) \(store.amount(cap))", style: .default) { _ in
                MoneyStore.shared.setCap(d.id, cap)
            })
        }
        if d.cap != nil {
            sheet.addAction(UIAlertAction(title: "Remove the cap", style: .default) { _ in MoneyStore.shared.setCap(d.id, nil) })
        }
        sheet.addAction(UIAlertAction(title: "Cancel direct debit", style: .destructive) { _ in MoneyStore.shared.cancelDirectDebit(d.id) })
        sheet.addAction(UIAlertAction(title: "Close", style: .cancel))
        present(sheet, animated: true)
    }
}
