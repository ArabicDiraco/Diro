import UIKit

/// A new virtual card: a name, single use or not, and an optional monthly limit. Ready at once, for online payments.
/// For real it's ordered at Diraco Pay (`POST …/cards`, form virtual) from a licensed card issuer.
final class NewVirtualCardViewController: AccountScreen {
    private let name = MoneyUI.field("Name, e.g. Subscriptions", label: "Card name")
    private var singleUse = false
    private var limit: Decimal? = 500
    private let error = Bank.label("", .regular, 13, color: Bank.red, style: .footnote, lines: 0)

    init() {
        super.init(title: "Virtual card")
        name.0.autocapitalizationType = .sentences
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let count = store.cards.filter(\.isVirtual).count
        add(MoneyUI.footnote("Use a separate card for each shop or subscription. Freeze or delete one without touching the others. You have \(count) of 10."), 20)
        add(caption("NAME"), 8)
        add(name.1, 20)

        add(caption("KIND"), 8)
        let kinds: [(String, String, Bool)] = [
            ("Stays the same", "For subscriptions and shops you use often", false),
            ("Single use", "A new number after each payment: safest for shops you don't know", true),
        ]
        add(SoftGroup(kinds.map { k -> UIView in
            let mark = UIImageView(image: Bank.symbol(k.2 == singleUse ? "checkmark.circle.fill" : "circle", 20))
            mark.tintColor = k.2 == singleUse ? Bank.blue : Bank.muted
            return AccountRow(icon: nil, title: k.0, detail: k.1, trailing: mark, chevron: false) { [weak self] in
                self?.singleUse = k.2
                self?.redraw()
            }
        }), 20)

        add(caption("MONTHLY LIMIT"), 8)
        let options: [Decimal?] = [100, 500, 1_000, nil]
        let wallet = store
        let label: (Decimal?) -> String = { v in v.map { "\(wallet.currency) \(wallet.amount($0))" } ?? "No limit of its own" }
        add(MoneyUI.picker("Monthly limit", current: label(limit), options: options.map(label)) { [weak self] pick in
            self?.limit = options.first { label($0) == pick } ?? nil
            self?.redraw()
        }, 12)
        add(error, 12)
        let make = BankButton("Make virtual card", icon: "plus", size: 16)
        make.addAction(UIAction { [weak self] _ in self?.make() }, for: .touchUpInside)
        add(make, 12)
        add(MoneyUI.footnote("Online payments only: no PIN, no cash, no contactless. \(MoneyUI.sandboxNote)"), 0)
    }

    private func redraw() {
        let typed = name.0.text
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
        name.0.text = typed
    }

    private func make() {
        let n = (name.0.text ?? "").trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { error.text = "Give the card a name."; return }
        guard store.cards.filter(\.isVirtual).count < 10 else { error.text = "You have 10 virtual cards. Delete one first."; return }
        let card = store.addVirtualCard(name: n, singleUse: singleUse, monthlyLimit: limit)
        ProfileStore.shared.add(.card, "Virtual card ready", "\(card.name) •••• \(card.last4) works online now.")
        var stack = navigationController?.viewControllers ?? []
        stack.removeLast()
        stack.append(CardSettingsViewController(cardID: card.id))
        navigationController?.setViewControllers(stack, animated: true)
    }
}
