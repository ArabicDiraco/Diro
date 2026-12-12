import UIKit

/// "Add money" sheet. Step 1: amount (with quick amounts) and how to pay, the recommended method
/// first and pre-selected. Step 2: confirm, with the linked account. Then a short success state.
/// Sandbox only: confirming adds a sample transaction, no money moves.
final class AddMoneyViewController: UIViewController, UITextFieldDelegate {
    private let store = WalletStore.shared
    private var method: WalletStore.PaymentMethod = .bank
    private var step = 1

    private let titleLabel = Bank.label("Add money", .bold, 17, color: Bank.text, style: .headline)
    private let amountField = UITextField()
    private let quickAmounts = Bank.hstack([], spacing: 6)
    private let methodsList = Bank.vstack([], spacing: 8)
    private let primary = BankButton("Continue", size: 16)
    private let body = Bank.vstack([], spacing: 0)
    private let scroll = UIScrollView()

    static func inSheet() -> UIViewController {
        let vc = AddMoneyViewController()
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

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page

        let close = UIButton(type: .system)
        close.setImage(Bank.symbol("xmark", 15, .bold), for: .normal)
        close.tintColor = Bank.text
        close.accessibilityLabel = "Close"
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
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

        amountField.text = "100.00"
        amountField.delegate = self
        amountField.accessibilityLabel = "Amount in \(store.currency)"
        amountField.addTarget(self, action: #selector(amountChanged), for: .editingChanged)
        showStep1()
    }

    // MARK: Step 1: amount and method

    private func showStep1() {
        step = 1
        resetBody()
        titleLabel.text = "Add money"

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
        for value in ["100", "200", "500"] {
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

        let howTitle = Bank.label("How do you want to pay?", .bold, 15, color: Bank.text, style: .headline)
        howTitle.accessibilityTraits = .header
        renderMethods()

        add(amountPanel, space: 24)
        add(howTitle, space: 12)
        add(methodsList, space: 16)
        add(SandboxBanner(), space: 0)
        primary.configuration?.attributedTitle = AttributedString("Continue", attributes: AttributeContainer([.font: Bank.font(.bold, 16, .headline)]))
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
        return UIButton(configuration: c, primaryAction: UIAction { _ in action() })
    }

    private func renderMethods() {
        methodsList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for m in WalletStore.PaymentMethod.allCases {
            methodsList.addArrangedSubview(MethodRow(method: m, selected: m == method) { [weak self] in
                self?.method = m
                UISelectionFeedbackGenerator().selectionChanged()
                UIView.animate(withDuration: 0.2) { self?.renderMethods(); self?.methodsList.layoutIfNeeded() }
            })
        }
    }

    @objc private func amountChanged() {
        primary.isEnabled = amount > 0 && amount <= 100_000
    }

    // MARK: Step 2: confirm

    private func showStep2() {
        step = 2
        amountField.resignFirstResponder()
        resetBody()
        titleLabel.text = "Confirm"

        let big = Bank.label("\(store.currency) \(store.amount(amount))", .heavy, 40, color: Bank.text, style: .largeTitle)
        big.textAlignment = .center
        big.adjustsFontSizeToFitWidth = true
        let edit = UIButton(type: .system)
        edit.setAttributedTitle(NSAttributedString(string: "Change amount", attributes: [.font: Bank.font(.semibold, 14), .foregroundColor: Bank.blue]), for: .normal)
        edit.addTarget(self, action: #selector(back), for: .touchUpInside)

        let source: UIView
        switch method {
        case .bank:
            let logo = UIImageView(image: Bank.symbol("building.columns.fill", 18))
            logo.tintColor = Bank.ink
            let account = Bank.vstack([
                Bank.label("Current account", .bold, 14, color: Bank.text),
                Bank.label("•••• •••• 5678", .regular, 12, color: Bank.muted, style: .caption1),
            ], spacing: 2)
            let chevron = UIImageView(image: Bank.symbol("chevron.up.chevron.down", 13))
            chevron.tintColor = Bank.muted
            let row = PanelView(Bank.hstack([logo, account, UIView(), chevron], spacing: 12), padding: 14, color: .white, radius: 12)
            row.layer.borderWidth = 1
            row.layer.borderColor = Bank.line.cgColor
            row.isAccessibilityElement = true
            row.accessibilityLabel = "From current account ending 5678"
            let link = UIButton(type: .system)
            link.setAttributedTitle(NSAttributedString(string: "Link a new account", attributes: [.font: Bank.font(.semibold, 14), .foregroundColor: Bank.text]), for: .normal)
            link.addTarget(self, action: #selector(linkAccount), for: .touchUpInside)
            source = Bank.vstack([row, link], spacing: 8)
        default:
            let icon = UIImageView(image: Bank.symbol(method.icon, 18))
            icon.tintColor = Bank.ink
            source = PanelView(Bank.hstack([icon, Bank.label(method.title, .bold, 14, color: Bank.text), UIView()], spacing: 12), padding: 14)
        }

        add(Bank.vstack([big, edit], spacing: 4, alignment: .center), space: 28)
        add(Bank.label("From", .semibold, 12, color: Bank.muted, style: .caption1), space: 8)
        add(source, space: 20)
        add(SandboxBanner(), space: 0)
        primary.configuration?.attributedTitle = AttributedString("Confirm", attributes: AttributeContainer([.font: Bank.font(.bold, 16, .headline)]))
        primary.isEnabled = true
    }

    // MARK: Done

    private func showDone() {
        step = 3
        resetBody()
        titleLabel.text = ""
        let check = UIImageView(image: Bank.symbol("checkmark.circle.fill", 56, .regular))
        check.tintColor = Bank.green
        let title = Bank.label("Money added", .heavy, 24, color: Bank.text, style: .title2)
        let text = Bank.label("\(store.currency) \(store.amount(amount)) is in your balance. Sandbox: this was a sample top-up.",
                              .regular, 15, color: Bank.muted, lines: 0)
        text.textAlignment = .center
        let done = Bank.vstack([UIView(), check, title, text], spacing: 12, alignment: .center)
        add(done, space: 0)
        done.heightAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        primary.configuration?.attributedTitle = AttributedString("Done", attributes: AttributeContainer([.font: Bank.font(.bold, 16, .headline)]))
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIAccessibility.post(notification: .screenChanged, argument: title)
    }

    // MARK: Helpers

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
            store.addMoney(amount, via: method)
            showDone()
        default: dismiss(animated: true)
        }
    }

    @objc private func back() { showStep1() }
    @objc private func closeTapped() { dismiss(animated: true) }

    @objc private func linkAccount() {
        let a = UIAlertController(title: "Link a new account",
                                  message: "Linking a bank account happens with Diraco Pay's licensed partner. It isn't available in the sandbox yet.",
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let current = (textField.text ?? "") as NSString
        let next = current.replacingCharacters(in: range, with: string).replacingOccurrences(of: ",", with: ".")
        // Digits, one dot, two decimals, at most 6 whole digits.
        return next.range(of: #"^\d{0,6}(\.\d{0,2})?$"#, options: .regularExpression) != nil
    }
}

/// A payment method: icon, name, "Recommended" tag and a radio; the chosen one has a blue border
/// and shows what it means.
private final class MethodRow: UIControl {
    private let onTap: () -> Void

    init(method: WalletStore.PaymentMethod, selected: Bool, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        backgroundColor = selected ? Bank.blueSoft.withAlphaComponent(0.5) : .white
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.borderWidth = selected ? 1.5 : 1
        layer.borderColor = (selected ? Bank.blue : Bank.line).cgColor

        let icon = UIImageView(image: Bank.symbol(method.icon, 16))
        icon.tintColor = Bank.ink
        icon.contentMode = .center
        icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        var top: [UIView] = [icon, Bank.label(method.title, .bold, 14, color: Bank.text)]
        if method.isRecommended { top.append(TagLabel("Recommended", .highlight)) }
        top.append(UIView())
        let radio = UIImageView(image: Bank.symbol(selected ? "largecircle.fill.circle" : "circle", 18, .regular))
        radio.tintColor = selected ? Bank.blue : Bank.line
        top.append(radio)

        var rows: [UIView] = [Bank.hstack(top, spacing: 10)]
        if selected {
            let detail = Bank.label(method.detail, .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
            let indent = UIView()
            indent.widthAnchor.constraint(equalToConstant: 24).isActive = true
            rows.append(Bank.hstack([indent, detail], spacing: 10, alignment: .top))
        }
        let stack = Bank.vstack(rows, spacing: 6)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
        isAccessibilityElement = true
        accessibilityLabel = method.title + (method.isRecommended ? ", recommended" : "") + (selected ? ". \(method.detail)" : "")
        accessibilityTraits = selected ? [.button, .selected] : .button
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func tapped() { onTap() }
}
