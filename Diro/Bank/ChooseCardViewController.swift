import UIKit

/// "Choose your card": a physical or a digital Diraco card, each with what it offers.
/// The chosen one has a blue border. Sandbox: Continue adds a sample card.
final class ChooseCardViewController: UIViewController {
    private struct Option {
        let kind: WalletStore.Card.Kind
        let title: String
        let subtitle: String
        let tag: String
        let tagIcon: String
        let features: [String]
    }

    private let options = [
        Option(kind: .physical, title: "Diraco Physical Card", subtitle: "Delivered to you in 5–7 working days",
               tag: "Customizable", tagIcon: "paintpalette", features: ["Choose your name on the card", "Pay contactless and withdraw cash"]),
        Option(kind: .digital, title: "Diraco Digital Card", subtitle: "Ready to use right away",
               tag: "Extra secure", tagIcon: "lock", features: ["Secure, encrypted payments online", "Set your own card limit"]),
    ]
    private var selected = 1
    private let list = Bank.vstack([], spacing: 14)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page
        navigationItem.largeTitleDisplayMode = .never

        let title = Bank.label("Choose your card", .heavy, 28, color: Bank.text, style: .title1)
        title.textAlignment = .center
        title.accessibilityTraits = .header
        let continueButton = BankButton("Continue", icon: "arrow.right", size: 16)
        continueButton.configuration?.imagePlacement = .trailing
        continueButton.addTarget(self, action: #selector(continueTapped), for: .touchUpInside)

        let content = Bank.vstack([title, list, SandboxBanner()], spacing: 28)
        content.setCustomSpacing(16, after: list)
        let scroll = UIScrollView()
        for v in [scroll, continueButton] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: continueButton.topAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            content.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
            continueButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            continueButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            continueButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            continueButton.heightAnchor.constraint(equalToConstant: 52),
        ])
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    private func render() {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, o) in options.enumerated() {
            let row = OptionCard(title: o.title, subtitle: o.subtitle, tag: o.tag, tagIcon: o.tagIcon,
                                 features: o.features, physical: o.kind == .physical, selected: i == selected)
            row.addAction(UIAction { [weak self] _ in
                self?.selected = i
                UISelectionFeedbackGenerator().selectionChanged()
                self?.render()
            }, for: .touchUpInside)
            list.addArrangedSubview(row)
        }
    }

    @objc private func continueTapped() {
        let o = options[selected]
        WalletStore.shared.requestCard(o.kind)
        let a = UIAlertController(title: "\(o.title) added",
                                  message: "Sandbox: this is a sample card. Real cards are issued through Diraco Pay.",
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        })
        present(a, animated: true)
    }
}

private final class OptionCard: UIControl {
    init(title: String, subtitle: String, tag: String, tagIcon: String, features: [String], physical: Bool, selected: Bool) {
        super.init(frame: .zero)
        backgroundColor = selected ? Bank.blueSoft.withAlphaComponent(0.6) : .white
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.borderWidth = selected ? 1.5 : 1
        layer.borderColor = (selected ? Bank.blue : Bank.line).cgColor

        // Small card picture.
        let mini = UIView()
        mini.backgroundColor = physical ? .white : Bank.ink
        mini.layer.borderWidth = physical ? 1 : 0
        mini.layer.borderColor = Bank.line.cgColor
        mini.layer.cornerRadius = 6
        let stripe = UIView()
        stripe.backgroundColor = physical ? Bank.line : UIColor.white.withAlphaComponent(0.3)
        stripe.layer.cornerRadius = 2
        let dot = UIImageView(image: UIImage(named: "DiracoMark"))
        dot.contentMode = .scaleAspectFit
        for v in [stripe, dot] { v.translatesAutoresizingMaskIntoConstraints = false; mini.addSubview(v) }
        NSLayoutConstraint.activate([
            mini.widthAnchor.constraint(equalToConstant: 56),
            mini.heightAnchor.constraint(equalToConstant: 38),
            dot.widthAnchor.constraint(equalToConstant: 18),
            dot.heightAnchor.constraint(equalToConstant: 16),
            dot.leadingAnchor.constraint(equalTo: mini.leadingAnchor, constant: 6),
            dot.topAnchor.constraint(equalTo: mini.topAnchor, constant: 6),
            stripe.leadingAnchor.constraint(equalTo: mini.leadingAnchor, constant: 6),
            stripe.trailingAnchor.constraint(equalTo: mini.trailingAnchor, constant: -16),
            stripe.bottomAnchor.constraint(equalTo: mini.bottomAnchor, constant: -8),
            stripe.heightAnchor.constraint(equalToConstant: 4),
        ])

        let top = Bank.hstack([mini, UIView(), TagLabel(tag, .info, icon: tagIcon)], spacing: 8, alignment: .top)
        var rows: [UIView] = [
            top,
            Bank.label(title, .bold, 17, color: Bank.text, style: .headline, lines: 0),
            Bank.label(subtitle, .regular, 14, color: Bank.muted, lines: 0),
        ]
        for f in features {
            let check = UIImageView(image: Bank.symbol("checkmark.circle.fill", 16, .regular))
            check.tintColor = Bank.green
            check.setContentHuggingPriority(.required, for: .horizontal)
            rows.append(Bank.hstack([check, Bank.label(f, .regular, 14, color: Bank.text, lines: 0)], spacing: 8))
        }
        let stack = Bank.vstack(rows, spacing: 8)
        stack.setCustomSpacing(14, after: top)
        stack.setCustomSpacing(12, after: rows[2])
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
        ])
        isAccessibilityElement = true
        accessibilityLabel = ([title, subtitle, tag] + features).joined(separator: ", ")
        accessibilityTraits = selected ? [.button, .selected] : .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
