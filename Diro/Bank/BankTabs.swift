import DiracoAuth
import SafariServices
import UIKit

/// The signed-in app: Home, Payments, Activity, Cards and Profile.
final class BankTabBarController: UITabBarController {
    init(user: DiracoUser?, onSignOut: @escaping () -> Void) {
        super.init(nibName: nil, bundle: nil)
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .white
        appearance.shadowColor = Bank.line
        let item = UITabBarItemAppearance()
        let font = Bank.font(.semibold, 11, .caption2)
        item.normal.iconColor = Bank.muted
        item.normal.titleTextAttributes = [.foregroundColor: Bank.muted, .font: font]
        item.selected.iconColor = Bank.blue
        item.selected.titleTextAttributes = [.foregroundColor: Bank.blue, .font: font]
        appearance.stackedLayoutAppearance = item
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance

        viewControllers = [
            nav(HomeViewController(userName: user?.name ?? user?.username)),
            nav(PaymentsViewController()),
            nav(ActivityViewController()),
            nav(CardsViewController()),
            nav(ProfileViewController(user: user, onSignOut: onSignOut)),
        ]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Money that comes in through the pay link: a banner on top of whatever is open.
        NotificationCenter.default.addObserver(self, selector: #selector(moneyReceived(_:)), name: DiroAccountService.didReceive, object: nil)
        DiroAccountService.shared.startWatching()
    }

    @objc private func moneyReceived(_ note: Notification) {
        guard let t = note.userInfo?["transaction"] as? WalletStore.Transaction else { return }
        ReceivedBanner.show(t, in: view)
    }

    private func nav(_ root: UIViewController) -> UINavigationController {
        let n = UINavigationController(rootViewController: root)
        n.navigationBar.tintColor = Bank.ink
        n.navigationBar.prefersLargeTitles = true
        n.navigationBar.largeTitleTextAttributes = [.font: Bank.font(.heavy, 30, .largeTitle), .foregroundColor: Bank.text]
        n.navigationBar.titleTextAttributes = [.font: Bank.font(.bold, 17, .headline), .foregroundColor: Bank.text]
        return n
    }
}

/// Every transaction, newest first, grouped by day.
final class ActivityViewController: UITableViewController {
    private let store = WalletStore.shared
    private var days: [(title: String, items: [WalletStore.Transaction])] = []

    init() {
        super.init(style: .insetGrouped)
        title = "Activity"
        tabBarItem = UITabBarItem(title: "Activity", image: Bank.symbol("arrow.up.arrow.down", 17, .regular), tag: 1)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = Bank.page
        tableView.separatorStyle = .none   // soft grey groups, no grey lines
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "t")
        tableView.tableHeaderView = {
            let banner = SandboxBanner()
            let wrap = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 56))
            banner.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(banner)
            NSLayoutConstraint.activate([
                banner.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 20),
                banner.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -20),
                banner.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),
            ])
            return wrap
        }()
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: WalletStore.didChange, object: nil)
        reload()
    }

    @objc private func reload() {
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .full
        let calendar = Calendar.current
        var result: [(String, [WalletStore.Transaction])] = []
        for t in store.transactions {
            let key = f.string(from: calendar.startOfDay(for: t.date))
            if let i = result.firstIndex(where: { $0.0 == key }) { result[i].1.append(t) } else { result.append((key, [t])) }
        }
        days = result.map { (title: $0.0, items: $0.1) }
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { max(days.count, 1) }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        days.isEmpty ? 0 : days[section].items.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        days.isEmpty ? "No activity yet" : days[section].title
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "t", for: indexPath)
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        cell.selectionStyle = .none
        cell.backgroundColor = Bank.panel
        let row = TransactionRow(days[indexPath.section].items[indexPath.row])
        row.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
            row.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
        ])
        return cell
    }
}

/// Your cards, large, with Lock and a button to get a new one.
final class CardsViewController: UIViewController {
    private let store = WalletStore.shared
    private let list = Bank.vstack([], spacing: 16)

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "Cards"
        tabBarItem = UITabBarItem(title: "Cards", image: Bank.symbol("creditcard", 17, .regular), selectedImage: Bank.symbol("creditcard.fill", 17, .regular))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page
        let newCard = BankButton("Get a new card", icon: "plus", size: 16)
        newCard.addTarget(self, action: #selector(getCard), for: .touchUpInside)
        let content = Bank.vstack([SandboxBanner(), list, newCard], spacing: 20)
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
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: WalletStore.didChange, object: nil)
        reload()
    }

    @objc private func reload() {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for card in store.cards {
            let cardView = PaymentCardView(card: card)
            cardView.heightAnchor.constraint(equalTo: cardView.widthAnchor, multiplier: 0.6).isActive = true
            let lock = BankButton(card.isLocked ? "Unlock" : "Lock", icon: card.isLocked ? "lock.open" : "lock", style: .outline, size: 14)
            lock.addAction(UIAction { [weak self] _ in self?.store.toggleLock(card.id) }, for: .touchUpInside)
            let caption = Bank.label("\(card.name) •••• \(card.last4)", .semibold, 14, color: Bank.muted)
            list.addArrangedSubview(Bank.vstack([cardView, Bank.hstack([caption, UIView(), lock], spacing: 8)], spacing: 10))
        }
    }

    @objc private func getCard() {
        navigationController?.pushViewController(ChooseCardViewController(), animated: true)
    }
}

/// Name and email, account settings at auth.diraco.com, and sign out.
final class ProfileViewController: UIViewController {
    private let user: DiracoUser?
    private let onSignOut: () -> Void

    init(user: DiracoUser?, onSignOut: @escaping () -> Void) {
        self.user = user
        self.onSignOut = onSignOut
        super.init(nibName: nil, bundle: nil)
        title = "Profile"
        tabBarItem = UITabBarItem(title: "Profile", image: Bank.symbol("person", 17, .regular), selectedImage: Bank.symbol("person.fill", 17, .regular))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page
        let name = Bank.label(user?.name ?? "Sandbox user", .bold, 20, color: Bank.text, style: .title3)
        let email = Bank.label(user?.email ?? "Not signed in", .regular, 15, color: Bank.muted)
        let bank = BankButton("Your account", icon: "building.columns", style: .outline)
        bank.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.navigationController?.pushViewController(AccountViewController(holder: self.user?.name), animated: true)
        }, for: .touchUpInside)
        let account = BankButton("Account settings", icon: "arrow.up.right", style: .outline)
        account.addTarget(self, action: #selector(openAccount), for: .touchUpInside)
        let signOut = BankButton("Sign out", style: .filled)
        signOut.addTarget(self, action: #selector(signOutTapped), for: .touchUpInside)
        let content = Bank.vstack([PanelView(Bank.vstack([name, email], spacing: 4)), bank, account, signOut], spacing: 14)
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
        ])
    }

    @objc private func openAccount() {
        present(SFSafariViewController(url: DiracoServices.authSiteURL), animated: true)
    }

    @objc private func signOutTapped() {
        DiracoServices.auth?.signOut()
        onSignOut()
    }
}
