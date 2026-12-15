import UIKit

/// "Send money" sheet. Step 1: who (a contact), how much (with quick amounts) and a note.
/// Step 2: confirm. Then a short success state.
/// Sandbox only: confirming lowers the sample balance and adds a line to Activity; no money moves.
/// Real transfers belong to Diraco Pay and its backend.
final class SendMoneyViewController: UIViewController, UITextFieldDelegate {
    private let store = WalletStore.shared
    private var contact: WalletStore.Contact?
    private var step = 1

    private let titleLabel = Bank.label("Send money", .bold, 17, color: Bank.text, style: .headline)
    private let amountField = UITextField()
    private let noteField = UITextField()
    private let quickAmounts = Bank.hstack([], spacing: 6)
    private let hint = Bank.label("", .regular, 12, color: Bank.muted, style: .caption1, lines: 0)
    private let primary = BankButton("Continue", size: 16)
    private let body = Bank.vstack([], spacing: 0)
    private let scroll = UIScrollView()

    /// - Parameter contact: who to pay; nil lets the person choose on the first step.
    static func inSheet(to contact: WalletStore.Contact? = nil) -> UIViewController {
        let vc = SendMoneyViewController()
        vc.contact = contact ?? WalletStore.shared.contacts.first
        if let sheet = vc.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 24
        }
        return vc
    }

    private var amount: Decimal {
        Decimal(string: (amountField.text ?? "").replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    private var note: String {
        (noteField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page

        let close = UIButton(type: .system)
        close.setImage(Bank.symbol("xmark", 15, .bold), for: .normal)
        close.tintColor = Bank.text
        close.accessibilityLabel = "Close"
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        close.useSystemGlass(tint: Bank.text)
        titleLabel.textAlignment = .center
        titleLabel.accessibilityTraits = .header
        let bar = UIView()
        for v in [titleLabel, close] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(v) }
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        view.addSubview(scroll)
        body.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(body)

        primary.translatesAutoresizingMaskIntoConstraints = false
        primary.addTarget(self, action: #selector(primaryTapped), for: .touchUpInside)
        view.addSubview(primary)

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            bar.heightAnchor.constraint(equalToConstant: 44),
            titleLabel.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            close.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 44),
            close.heightAnchor.constraint(equalToConstant: 44),

            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: primary.topAnchor, constant: -12),
            body.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            body.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -8),
            body.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            body.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),

            primary.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            primary.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            primary.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -16),
            primary.heightAnchor.constraint(equalToConstant: 52),
        ])

        amountField.text = "50.00"
        amountField.delegate = self
        amountField.accessibilityLabel = "Amount in \(store.currency)"
        amountField.addTarget(self, action: #selector(amountChanged), for: .editingChanged)
        noteField.placeholder = "What's it for? (optional)"
        noteField.font = Bank.font(.regular, 15)
        noteField.textColor = Bank.text
        noteField.returnKeyType = .done
        noteField.delegate = self
        noteField.accessibilityLabel = "Note"
        showStep1()
    }

    // MARK: Step 1: who, how much, note

    private func showStep1() {
        step = 1
        resetBody()
        titleLabel.text = "Send money"

        let toTitle = Bank.label("To", .semibold, 12, color: Bank.muted, style: .caption1)
        let recipient = RecipientRow(contact: contact, store: store) { [weak self] in self?.chooseContact() }

        let amountTitle = Bank.label("Amount", .semibold, 12, color: Bank.muted, style: .caption1)
        let currency = Bank.label(store.currency, .semibold, 12, color: Bank.muted, style: .caption1)
        let rule = UIView()
        rule.backgroundColor = Bank.line
        rule.heightAnchor.constraint(equalToConstant: 1).isActive = true

        amountField.font = Bank.font(.heavy, 48, .largeTitle)
        amountField.adjustsFontForContentSizeCategory = true
        amountField.adjustsFontSizeToFitWidth = true
        amountField.textColor = Bank.text
        amountField.keyboardType = .decimalPad

        quickAmounts.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for value in ["25", "50", "100"] {
            quickAmounts.addArrangedSubview(chip(value) { [weak self] in
                self?.amountField.text = value + ".00"
                self?.amountChanged()
            })
        }
        quickAmounts.addArrangedSubview(chip("Own amount") { [weak self] in
            self?.amountField.text = ""
            self?.amountField.becomeFirstResponder()
            self?.amountChanged()
        })
        quickAmounts.addArrangedSubview(UIView())

        let amountPanel = PanelView(Bank.vstack([
            Bank.hstack([amountTitle, UIView(), currency]), rule, amountField, quickAmounts,
        ], spacing: 8), padding: 16)

        let noteTitle = Bank.label("Note", .semibold, 12, color: Bank.muted, style: .caption1)
        let notePanel = PanelView(noteField, padding: 14, color: Bank.panel, radius: 12)

        add(toTitle, space: 8)
        add(recipient, space: 20)
        add(amountPanel, space: 8)
        add(hint, space: 20)
        add(noteTitle, space: 8)
        add(notePanel, space: 20)
        add(SandboxBanner(), space: 0)
        setPrimary("Continue")
        amountChanged()
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.plain()
        c.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Bank.font(.semibold, 12, .caption1)]))
        c.baseForegroundColor = Bank.ink
        c.cornerStyle = .capsule
        c.background.strokeColor = Bank.ink.withAlphaComponent(0.5)
        c.background.strokeWidth = 1
        c.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in action() })
        b.useSystemGlass()
        return b
    }

    @objc private func amountChanged() {
        let tooMuch = amount > store.balance
        hint.text = tooMuch
            ? "That is more than your balance of \(store.currency) \(store.amount(store.balance))."
            : "Balance: \(store.currency) \(store.amount(store.balance))"
        hint.textColor = tooMuch ? Bank.red : Bank.muted
        primary.isEnabled = contact != nil && amount > 0 && !tooMuch
    }

    /// Opens the contacts list; picking one comes back here.
    private func chooseContact() {
        let picker = ContactsViewController(mode: .pick { [weak self] picked in
            self?.contact = picked
            self?.dismiss(animated: true)
            self?.showStep1()
        })
        let nav = UINavigationController(rootViewController: picker)
        nav.navigationBar.tintColor = Bank.ink
        present(nav, animated: true)
    }

    // MARK: Step 2: confirm

    private func showStep2() {
        guard let contact = contact else { return }
        step = 2
        view.endEditing(true)
        resetBody()
        titleLabel.text = "Confirm"

        let big = Bank.label("\(store.currency) \(store.amount(amount))", .heavy, 40, color: Bank.text, style: .largeTitle)
        big.textAlignment = .center
        big.adjustsFontSizeToFitWidth = true
        let edit = UIButton(type: .system)
        edit.setAttributedTitle(NSAttributedString(string: "Change", attributes: [.font: Bank.font(.semibold, 14), .foregroundColor: Bank.blue]), for: .normal)
        edit.addTarget(self, action: #selector(back), for: .touchUpInside)

        var lines: [UIView] = [
            summaryLine("To", contact.name),
            summaryLine("Account", contact.detail),
            summaryLine("From", "Diro balance"),
        ]
        if !note.isEmpty { lines.append(summaryLine("Note", note)) }
        lines.append(summaryLine("Fee", "Free"))
        let summary = PanelView(Bank.vstack(lines, spacing: 12), padding: 16, color: Bank.panel, radius: 12)

        add(Bank.vstack([big, edit], spacing: 4, alignment: .center), space: 28)
        add(summary, space: 12)
        add(CallToggleRow(), space: 20)
        add(SandboxBanner(), space: 0)
        setPrimary("Send \(store.currency) \(store.amount(amount))")
        primary.isEnabled = true
    }

    private func summaryLine(_ title: String, _ value: String) -> UIView {
        let t = Bank.label(title, .regular, 14, color: Bank.muted)
        let v = Bank.label(value, .bold, 14, color: Bank.text, lines: 2)
        v.textAlignment = Bank.trailing
        t.setContentHuggingPriority(.required, for: .horizontal)
        let row = Bank.hstack([t, v], spacing: 12, alignment: .firstBaseline)
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(title): \(value)"
        return row
    }

    // MARK: Done

    private func showDone() {
        step = 3
        resetBody()
        titleLabel.text = ""
        let check = UIImageView(image: Bank.symbol("checkmark.circle.fill", 56, .regular))
        check.tintColor = Bank.green
        let title = Bank.label("Money sent", .heavy, 24, color: Bank.text, style: .title2)
        let name = contact?.name ?? "your contact"
        let text = Bank.label("\(store.currency) \(store.amount(amount)) is on its way to \(name). Sandbox: this was a sample payment.",
                              .regular, 15, color: Bank.muted, lines: 0)
        text.textAlignment = .center
        let done = Bank.vstack([UIView(), check, title, text], spacing: 12, alignment: .center)
        add(done, space: 0)
        done.heightAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        setPrimary("Done")
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIAccessibility.post(notification: .screenChanged, argument: title)
    }

    // MARK: Helpers

    private func setPrimary(_ title: String) {
        primary.configuration?.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Bank.font(.bold, 16, .headline)]))
    }

    private func resetBody() {
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }
    }

    private func add(_ v: UIView, space: CGFloat) {
        body.addArrangedSubview(v)
        body.setCustomSpacing(space, after: v)
    }

    @objc private func primaryTapped() {
        switch step {
        case 1: showStep2()
        case 2:
            CallGuard.check(on: self, highRisk: CallGuard.isHighRisk(amount: amount), cancelled: { [weak self] in
                self?.dismiss(animated: true)
            }) { [weak self] in
                guard let self = self, let contact = self.contact, self.store.send(self.amount, to: contact, note: self.note) else { self?.showStep1(); return }
                self.showDone()
            }
        default: dismiss(animated: true)
        }
    }

    @objc private func back() { showStep1() }
    @objc private func closeTapped() { dismiss(animated: true) }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let current = (textField.text ?? "") as NSString
        let next = current.replacingCharacters(in: range, with: string)
        if textField === noteField { return next.count <= 60 }
        // Digits, one dot, two decimals, at most 6 whole digits.
        let normalised = next.replacingOccurrences(of: ",", with: ".")
        return normalised.range(of: #"^\d{0,6}(\.\d{0,2})?$"#, options: .regularExpression) != nil
    }
}

/// The chosen contact with a "Change" button, or "Choose a contact" when there is none.
private final class RecipientRow: UIView {
    private let onTap: () -> Void

    init(contact: WalletStore.Contact?, store: WalletStore, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        backgroundColor = Bank.panel
        layer.cornerRadius = 12

        let avatar = InitialsView(contact?.initials ?? "?", size: 40)
        let name = Bank.label(contact?.name ?? "Choose a contact", .bold, 15, color: Bank.text)
        let detail = Bank.label(contact?.detail ?? "From your contacts", .regular, 12, color: Bank.muted, style: .caption1)
        let change = Bank.label("Change", .semibold, 14, color: Bank.blue)
        change.setContentHuggingPriority(.required, for: .horizontal)
        let row = Bank.hstack([avatar, Bank.vstack([name, detail], spacing: 2), UIView(), change], spacing: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.isUserInteractionEnabled = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = contact.map { "To \($0.name). Change" } ?? "Choose a contact"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func tapped() { onTap() }
}
