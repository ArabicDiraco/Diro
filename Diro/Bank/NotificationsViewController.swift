import UIKit

/// Notifications center: money in, money out, card payments, security alerts and payment reminders, with a filter,
/// Mark all read, reminders you set yourself (a notification on the phone that morning), and what to be told about.
final class NotificationsViewController: AccountScreen {
    private let profile = ProfileStore.shared
    private var filter: ProfileStore.Alert.Kind?

    init() {
        super.init(title: "Notifications")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: Bank.symbol("icon-settings", 17), style: .plain,
                                                            target: self, action: #selector(openSettings))
        navigationItem.rightBarButtonItem?.accessibilityLabel = "Notification settings"
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        profile.markAllRead()
    }

    override func render() {
        // Filter chips.
        let chips = Bank.hstack([], spacing: 6)
        let kinds: [ProfileStore.Alert.Kind?] = [nil] + ProfileStore.Alert.Kind.allCases
        for k in kinds {
            chips.addArrangedSubview(chip(k?.rawValue ?? "All", selected: k == filter) { [weak self] in
                self?.filter = k
                self?.rebuild()
            })
        }
        let chipScroll = UIScrollView()
        chipScroll.showsHorizontalScrollIndicator = false
        chips.translatesAutoresizingMaskIntoConstraints = false
        chipScroll.addSubview(chips)
        NSLayoutConstraint.activate([
            chips.topAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.topAnchor),
            chips.bottomAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.bottomAnchor),
            chips.leadingAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.leadingAnchor),
            chips.trailingAnchor.constraint(equalTo: chipScroll.contentLayoutGuide.trailingAnchor),
            chips.heightAnchor.constraint(equalTo: chipScroll.frameLayoutGuide.heightAnchor),
            chipScroll.heightAnchor.constraint(equalToConstant: 34),
        ])
        add(chipScroll, 20)

        if filter == .reminder || filter == nil {
            add(caption("PAYMENT REMINDERS"), 8)
            var rows: [UIView] = profile.reminders.map { r -> UIView in
                let when = DateFormatter.localizedString(from: r.date, dateStyle: .medium, timeStyle: .none)
                let remove = SmallButton("Remove") { [weak self] _ in self?.profile.removeReminder(r.id) }
                return AccountRow(icon: "icon-calendar", title: r.title, detail: "\(store.currency) \(store.amount(r.amount)) · \(when)", trailing: remove)
            }
            rows.append(AccountRow(icon: "plus", title: "Add a reminder", detail: "Rent, school fees, a friend to pay back") { [weak self] in
                self?.navigationController?.pushViewController(ReminderViewController(), animated: true)
            })
            add(SoftGroup(rows), 28)
        }

        let alerts = profile.alerts.filter { filter == nil || $0.kind == filter }
        add(caption(filter == nil ? "LATEST" : filter?.rawValue.uppercased() ?? ""), 8)
        if alerts.isEmpty {
            add(PanelView(Bank.label("Nothing here yet.", .regular, 14, color: Bank.muted), padding: 16, color: Bank.panel, radius: 16), 0)
        } else {
            add(SoftGroup(alerts.map { AlertRow($0) }), 0)
        }
    }

    private func rebuild() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.cornerStyle = .capsule
        c.baseBackgroundColor = selected ? Bank.ink : Bank.panel
        c.baseForegroundColor = selected ? .white : Bank.ink
        c.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Bank.font(.semibold, 13, .footnote)]))
        c.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in action() })
        b.useSystemGlass(prominent: selected, tint: Bank.ink)
        b.accessibilityTraits = selected ? [.button, .selected] : .button
        return b
    }

    @objc private func openSettings() {
        navigationController?.pushViewController(NotificationSettingsViewController(), animated: true)
    }
}

/// Icon by kind, title, text, time, and a blue dot while unread.
private final class AlertRow: UIView {
    init(_ a: ProfileStore.Alert) {
        super.init(frame: .zero)
        let icon: String
        let tint: UIColor
        switch a.kind {
        case .incoming: icon = "arrow.down.left"; tint = Bank.green
        case .outgoing: icon = "arrow.up.right"; tint = Bank.ink
        case .card: icon = "creditcard"; tint = Bank.ink
        case .security: icon = "lock"; tint = Bank.red
        case .reminder: icon = "icon-calendar"; tint = Bank.blue
        }
        let disc = UIView()
        disc.backgroundColor = .white
        disc.layer.cornerRadius = 18
        let iv = UIImageView(image: Bank.symbol(icon, 15))
        iv.tintColor = tint
        iv.translatesAutoresizingMaskIntoConstraints = false
        disc.addSubview(iv)
        let title = Bank.label(a.title, .bold, 15, color: Bank.text, lines: 0)
        let body = Bank.label(a.body, .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
        let time = Bank.label(RelativeDateTimeFormatter().localizedString(for: a.date, relativeTo: Date()), .regular, 12, color: Bank.muted, style: .caption1)
        let dot = UIView()
        dot.backgroundColor = Bank.blue
        dot.layer.cornerRadius = 4
        dot.isHidden = a.isRead
        let row = Bank.hstack([disc, Bank.vstack([title, body, time], spacing: 2), dot], spacing: 12, alignment: .top)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            disc.widthAnchor.constraint(equalToConstant: 36), disc.heightAnchor.constraint(equalToConstant: 36),
            iv.centerXAnchor.constraint(equalTo: disc.centerXAnchor), iv.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8), dot.heightAnchor.constraint(equalToConstant: 8),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "\(a.isRead ? "" : "New. ")\(a.kind.rawValue): \(a.title). \(a.body) \(time.text ?? "")"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// What to be told about, and permission for notifications on this phone.
final class NotificationSettingsViewController: AccountScreen {
    init() { super.init(title: "Notify me about") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let profile = ProfileStore.shared
        let details: [ProfileStore.Alert.Kind: String] = [
            .incoming: "Money added and payments you receive",
            .outgoing: "Transfers and withdrawals",
            .card: "Every card payment",
            .security: "Sign-ins, PIN and device changes. Always on.",
            .reminder: "Reminders you set",
        ]
        let rows: [UIView] = ProfileStore.Alert.Kind.allCases.map { k -> UIView in
            let s = UISwitch()
            s.isOn = k == .security || profile.wants(k)
            s.isEnabled = k != .security      // security alerts can't be turned off
            s.onTintColor = Bank.blue
            s.accessibilityLabel = k.rawValue
            s.addAction(UIAction { _ in profile.setWants(k, s.isOn) }, for: .valueChanged)
            return AccountRow(icon: nil, title: k.rawValue, detail: details[k], trailing: s, chevron: false)
        }
        let allow = BankButton("Allow notifications on this phone", icon: "icon-info", style: .outline, size: 15)
        allow.addAction(UIAction { _ in profile.askForNotifications() }, for: .touchUpInside)
        add(SoftGroup(rows), 20)
        add(allow, 12)
        add(Bank.label("iPhone asks once. To change it later, go to Settings → Notifications → Diro.",
                       .regular, 13, color: Bank.muted, style: .footnote, lines: 0), 0)
    }
}

/// A payment reminder: what, how much, which day.
final class ReminderViewController: AccountScreen {
    private let what = UITextField()
    private let amount = UITextField()
    private let date = UIDatePicker()

    init() {
        super.init(title: "New reminder")
        what.placeholder = "Rent"
        what.font = Bank.font(.regular, 15)
        what.accessibilityLabel = "What to pay"
        amount.placeholder = "0.00"
        amount.keyboardType = .decimalPad
        amount.font = Bank.font(.regular, 15)
        amount.accessibilityLabel = "Amount"
        date.datePickerMode = .date
        date.preferredDatePickerStyle = .inline
        date.minimumDate = Date()
        date.tintColor = Bank.blue
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        add(caption("WHAT"), 8)
        add(PanelView(what, padding: 14, color: Bank.panel, radius: 12), 16)
        add(caption("AMOUNT (\(store.currency))"), 8)
        add(PanelView(amount, padding: 14, color: Bank.panel, radius: 12), 16)
        add(caption("DAY"), 8)
        add(PanelView(date, padding: 8, color: Bank.panel, radius: 12), 20)
        let save = BankButton("Save reminder", size: 16)
        save.addAction(UIAction { [weak self] _ in self?.save() }, for: .touchUpInside)
        add(save, 12)
        add(Bank.label("You get a notification at 9:00 that morning. Nothing is paid automatically.",
                       .regular, 13, color: Bank.muted, style: .footnote, lines: 0), 0)
    }

    private func save() {
        let title = (what.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let value = Decimal(string: (amount.text ?? "").replacingOccurrences(of: ",", with: ".")) ?? 0
        guard !title.isEmpty, value > 0 else {
            notice("Reminder", "Enter what to pay and the amount.")
            return
        }
        ProfileStore.shared.askForNotifications()
        ProfileStore.shared.addReminder(title: title, amount: value, date: date.date)
        navigationController?.popViewController(animated: true)
    }
}
