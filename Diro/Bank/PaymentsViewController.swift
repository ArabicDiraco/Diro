import UIKit

/// The Payments tab: Send, Receive (your pay link) and Pay a link, your contacts in a row, and your last payments to them.
/// Sandbox only: sending lowers the sample balance; no money moves.
final class PaymentsViewController: UIViewController {
    private let store = WalletStore.shared
    private let contactsRow = Bank.hstack([], spacing: 16, alignment: .top)
    private let recentList = Bank.vstack([], spacing: 0)

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "Payments"
        tabBarItem = UITabBarItem(title: "Payments", image: Bank.symbol("paperplane", 17, .regular), tag: 1)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page

        let send = ActionTile(icon: "paperplane", title: "Send", detail: "To a contact") { [weak self] in
            self?.sendMoney(to: nil)
        }
        let receive = ActionTile(icon: "arrow.down.left", title: "Receive", detail: "Your pay link") { [weak self] in
            self?.navigationController?.pushViewController(ReceiveViewController(), animated: true)
        }
        let pay = ActionTile(icon: "qrcode.viewfinder", title: "Pay a link", detail: "Scan or paste") { [weak self] in
            self?.payLink()
        }
        let tiles = Bank.hstack([send, receive, pay], spacing: 10, alignment: .fill)
        tiles.distribution = .fillEqually

        let contactsScroll = UIScrollView()
        contactsScroll.showsHorizontalScrollIndicator = false
        contactsScroll.translatesAutoresizingMaskIntoConstraints = false
        contactsRow.translatesAutoresizingMaskIntoConstraints = false
        contactsScroll.addSubview(contactsRow)
        let contactsBleed = UIView()
        contactsBleed.translatesAutoresizingMaskIntoConstraints = false
        contactsBleed.addSubview(contactsScroll)

        let content = Bank.vstack([], spacing: 0)
        func add(_ v: UIView, _ space: CGFloat) {
            content.addArrangedSubview(v)
            content.setCustomSpacing(space, after: v)
        }
        add(SandboxBanner(), 20)
        add(tiles, 32)
        add(sectionHeader("Contacts", action: "See all", #selector(allContacts)), 12)
        add(contactsBleed, 32)
        add(Bank.label("More ways to pay", .bold, 20, color: Bank.text, style: .title3), 12)
        add(moreWays(), 32)
        add(sectionHeader("Recent payments", action: "All activity", #selector(allActivity)), 4)
        add(recentList, 0)

        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            content.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),

            // The contacts row runs edge to edge.
            contactsScroll.topAnchor.constraint(equalTo: contactsBleed.topAnchor),
            contactsScroll.bottomAnchor.constraint(equalTo: contactsBleed.bottomAnchor),
            contactsScroll.leadingAnchor.constraint(equalTo: contactsBleed.leadingAnchor, constant: -20),
            contactsScroll.trailingAnchor.constraint(equalTo: contactsBleed.trailingAnchor, constant: 20),
            contactsRow.topAnchor.constraint(equalTo: contactsScroll.contentLayoutGuide.topAnchor),
            contactsRow.bottomAnchor.constraint(equalTo: contactsScroll.contentLayoutGuide.bottomAnchor),
            contactsRow.leadingAnchor.constraint(equalTo: contactsScroll.contentLayoutGuide.leadingAnchor, constant: 20),
            contactsRow.trailingAnchor.constraint(equalTo: contactsScroll.contentLayoutGuide.trailingAnchor, constant: -20),
            contactsRow.heightAnchor.constraint(equalTo: contactsScroll.frameLayoutGuide.heightAnchor),
            contactsScroll.heightAnchor.constraint(equalToConstant: 82),
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: WalletStore.didChange, object: nil)
        reload()
    }

    @objc private func reload() {
        contactsRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        contactsRow.addArrangedSubview(ContactBubble(initials: nil, name: "Add") { [weak self] in self?.newContact() })
        for contact in store.contacts {
            let first = contact.name.split(separator: " ").first.map(String.init) ?? contact.name
            contactsRow.addArrangedSubview(ContactBubble(initials: contact.initials, name: first) { [weak self] in
                self?.sendMoney(to: contact)
            })
        }

        recentList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let recent = store.transfers.prefix(5)
        if recent.isEmpty {
            let empty = Bank.label("No payments yet. Send money to a contact and it shows up here.", .regular, 14, color: Bank.muted, lines: 0)
            recentList.addArrangedSubview(empty)
        }
        for t in recent {
            let row = TapRow(TransactionRow(t), padding: 0)
            row.accessibilityLabel = "\(t.title), \(store.currency) \(store.amount(t.amount))"
            row.addAction(UIAction { [weak self] _ in
                self?.navigationController?.pushViewController(TransactionDetailViewController(t), animated: true)
            }, for: .touchUpInside)
            recentList.addArrangedSubview(row)
        }
    }

    private func sectionHeader(_ title: String, action: String, _ selector: Selector) -> UIView {
        let label = Bank.label(title, .bold, 20, color: Bank.text, style: .title3)
        label.accessibilityTraits = .header
        let button = UIButton(type: .system)
        button.setAttributedTitle(NSAttributedString(string: action, attributes: [.font: Bank.font(.semibold, 14), .foregroundColor: Bank.blue]), for: .normal)
        button.addTarget(self, action: selector, for: .touchUpInside)
        return Bank.hstack([label, UIView(), button], spacing: 8)
    }

    // MARK: Actions

    private func sendMoney(to contact: WalletStore.Contact?) {
        present(SendMoneyViewController.inSheet(to: contact), animated: true)
    }

    private func payLink() {
        present(PayLinkViewController.inSheet(), animated: true)
    }

    @objc private func allContacts() {
        navigationController?.pushViewController(ContactsViewController(), animated: true)
    }

    private func newContact() {
        let contacts = ContactsViewController()
        contacts.opensAddForm = true
        navigationController?.pushViewController(contacts, animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        MoneyStore.shared.runDueOrders()
    }

    /// Request money, transfers abroad, exchange, scheduled and repeating payments, direct debits.
    private func moreWays() -> UIView {
        let push: (@escaping () -> UIViewController) -> () -> Void = { make in
            { [weak self] in self?.navigationController?.pushViewController(make(), animated: true) }
        }
        let money = MoneyStore.shared
        let waiting = money.requests.filter { $0.status == .waiting }.count
        let repeating = money.orders.count
        let debits = money.directDebits.filter(\.isActive).count
        return SoftGroup([
            AccountRow(icon: "arrow.down.left", title: "Request money", detail: waiting == 0 ? "Send someone a link to pay you" : "\(waiting) waiting",
                       onTap: push { PaymentRequestsViewController() }),
            AccountRow(icon: "icon-bank", title: "Bank transfer", detail: "UAE instant, UAEFTS or SWIFT · \(money.beneficiaries.count) beneficiaries",
                       onTap: push { BeneficiariesViewController() }),
            AccountRow(icon: "icon-list", title: "Your transfers",
                       detail: PaymentEngine.shared.active.isEmpty ? "Status and proof of payment" : "\(PaymentEngine.shared.active.count) on the way",
                       onTap: push { TransfersListViewController() }),
            AccountRow(icon: "chevron.up.chevron.down", title: "Exchange", detail: "AED, EUR, USD and GBP",
                       onTap: push { ExchangeViewController() }),
            AccountRow(icon: "icon-calendar", title: "Scheduled and repeating", detail: repeating == 0 ? "Pay on a date, or every month" : "\(repeating) set up",
                       onTap: push { ScheduledPaymentsViewController() }),
            AccountRow(icon: "icon-doc", title: "Direct debits", detail: "\(debits) companies can collect",
                       onTap: push { DirectDebitsViewController() }),
        ])
    }

    @objc private func allActivity() {
        tabBarController?.selectedIndex = 2
    }
}

/// A tile with an icon, a title and one line under it: "Send money", "Pay a link".
private final class ActionTile: UIControl {
    private let onTap: () -> Void

    init(icon: String, title: String, detail: String, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        backgroundColor = Bank.panel
        layer.cornerRadius = 16

        let disc = UIView()
        disc.backgroundColor = Bank.ink
        disc.layer.cornerRadius = 20
        let iv = UIImageView(image: Bank.symbol(icon, 17))
        iv.tintColor = .white
        iv.translatesAutoresizingMaskIntoConstraints = false
        disc.addSubview(iv)
        disc.translatesAutoresizingMaskIntoConstraints = false

        let name = Bank.label(title, .bold, 15, color: Bank.text)
        let sub = Bank.label(detail, .regular, 12, color: Bank.muted, style: .caption1, lines: 2)
        let texts = Bank.vstack([name, sub], spacing: 2)
        let stack = Bank.vstack([disc, texts], spacing: 14, alignment: .leading)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isUserInteractionEnabled = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            disc.widthAnchor.constraint(equalToConstant: 40),
            disc.heightAnchor.constraint(equalToConstant: 40),
            iv.centerXAnchor.constraint(equalTo: disc.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            texts.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
        ])
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(title). \(detail)"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    @objc private func tapped() { onTap() }
}

/// A round contact with the first name under it; with no initials it is the "New" bubble with a +.
private final class ContactBubble: UIControl {
    private let onTap: () -> Void

    init(initials: String?, name: String, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        let avatar: UIView
        if let initials = initials {
            avatar = InitialsView(initials, size: 56)
        } else {
            let plus = UIView()
            plus.backgroundColor = Bank.panel
            plus.layer.cornerRadius = 28
            let iv = UIImageView(image: Bank.symbol("plus", 18))
            iv.tintColor = Bank.ink
            iv.translatesAutoresizingMaskIntoConstraints = false
            plus.addSubview(iv)
            NSLayoutConstraint.activate([
                plus.widthAnchor.constraint(equalToConstant: 56),
                plus.heightAnchor.constraint(equalToConstant: 56),
                iv.centerXAnchor.constraint(equalTo: plus.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: plus.centerYAnchor),
            ])
            avatar = plus
        }
        let label = Bank.label(name, .semibold, 12, color: Bank.text, style: .caption1)
        label.textAlignment = .center
        let stack = Bank.vstack([avatar, label], spacing: 6, alignment: .center)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isUserInteractionEnabled = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            widthAnchor.constraint(equalToConstant: 64),
        ])
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = initials == nil ? "Add contact" : "Send money to \(name)"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    @objc private func tapped() { onTap() }
}
