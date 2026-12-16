import DiracoAuth
import SafariServices
import UIKit

/// The signed-in app: Home, Payments, Activity, Cards and Profile.
final class BankTabBarController: UITabBarController {
    init(user: DiracoUser?, onSignOut: @escaping () -> Void) {
        super.init(nibName: nil, bundle: nil)
        let appearance = UITabBarAppearance()
        if Bank.usesGlass {
            // iOS 26: the system's floating glass tab bar; only the item colours are ours.
            appearance.configureWithDefaultBackground()
        } else {
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = .white
            appearance.shadowColor = Bank.line
        }
        let item = UITabBarItemAppearance()
        let font = Bank.font(.semibold, 11, .caption2)
        item.normal.iconColor = Bank.muted
        item.normal.titleTextAttributes = [.foregroundColor: Bank.muted, .font: font]
        item.selected.iconColor = Bank.blue
        item.selected.titleTextAttributes = [.foregroundColor: Bank.blue, .font: font]
        appearance.stackedLayoutAppearance = item
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            // The tab bar shrinks while you scroll down a list, as in Apple's own apps.
            tabBarMinimizeBehavior = .onScrollDown
        }
        #endif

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
        MoneyStore.shared.runDueOrders()
        BankSync.shared.start()
    }

    @objc private func moneyReceived(_ note: Notification) {
        guard let t = note.userInfo?["transaction"] as? WalletStore.Transaction else { return }
        ReceivedBanner.show(t, in: view)
        let store = WalletStore.shared
        ProfileStore.shared.add(.incoming, "\(store.currency) \(store.amount(t.amount)) received", "\(t.title) paid you through your pay link.")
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
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Overview", style: .plain, target: self, action: #selector(openSpending))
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
        cell.accessibilityTraits = .button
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

    @objc private func openSpending() {
        navigationController?.pushViewController(FinancialOverviewViewController(), animated: true)
    }

    /// The full receipt, with the PDF and Report this transaction.
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let t = days[indexPath.section].items[indexPath.row]
        navigationController?.pushViewController(TransactionDetailViewController(t), animated: true)
    }
}

/// Your cards, large, with Freeze and a button to get a new one. Tap a card for its settings.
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
        let virtual = BankButton("New virtual card", icon: "plus", style: .outline, size: 16)
        virtual.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(NewVirtualCardViewController(), animated: true)
        }, for: .touchUpInside)
        let content = Bank.vstack([SandboxBanner(), list, newCard, virtual], spacing: 12)
        content.setCustomSpacing(20, after: content.arrangedSubviews[0])
        content.setCustomSpacing(20, after: list)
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
            cardView.isUserInteractionEnabled = true
            cardView.isAccessibilityElement = true
            cardView.accessibilityLabel = "\(card.name) •••• \(card.last4). Card settings"
            cardView.accessibilityTraits = .button
            cardView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openCard(_:))))
            cardView.tag = store.cards.firstIndex(where: { $0.id == card.id }) ?? 0
            let lock = BankButton(card.isLocked ? "Unfreeze" : "Freeze", icon: card.isLocked ? "lock.open" : "lock", style: .outline, size: 14)
            lock.addAction(UIAction { [weak self] _ in self?.store.toggleLock(card.id) }, for: .touchUpInside)
            let settings = BankButton("Settings", icon: "icon-settings", style: .outline, size: 14)
            settings.addAction(UIAction { [weak self] _ in
                self?.navigationController?.pushViewController(CardSettingsViewController(cardID: card.id), animated: true)
            }, for: .touchUpInside)
            let caption = Bank.label("\(card.name) •••• \(card.last4)", .semibold, 14, color: Bank.muted)
            caption.adjustsFontSizeToFitWidth = true
            caption.minimumScaleFactor = 0.7
            // The buttons keep their full width (iOS 26 glass adds padding); the caption gives way.
            caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            for b in [lock, settings] {
                b.setContentCompressionResistancePriority(.required, for: .horizontal)
                b.setContentHuggingPriority(.required, for: .horizontal)
                b.titleLabel?.numberOfLines = 1
            }
            list.addArrangedSubview(Bank.vstack([cardView, Bank.hstack([caption, UIView(), lock, settings], spacing: 8)], spacing: 10))
        }
    }

    @objc private func openCard(_ tap: UITapGestureRecognizer) {
        guard let i = tap.view?.tag, store.cards.indices.contains(i) else { return }
        navigationController?.pushViewController(CardSettingsViewController(cardID: store.cards[i].id), animated: true)
    }

    @objc private func getCard() {
        navigationController?.pushViewController(ChooseCardViewController(), animated: true)
    }
}

/// Name and email, account settings at auth.diraco.com, and sign out.
final class ProfileViewController: AccountScreen {
    private let user: DiracoUser?
    private let onSignOut: () -> Void

    init(user: DiracoUser?, onSignOut: @escaping () -> Void) {
        self.user = user
        self.onSignOut = onSignOut
        super.init(title: "Profile")
        tabBarItem = UITabBarItem(title: "Profile", image: Bank.symbol("person", 17, .regular), selectedImage: Bank.symbol("person.fill", 17, .regular))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Who you are, then everything about your account: verification, security, notifications and help.
    override func render() {
        let profile = ProfileStore.shared
        let name = Bank.label(user?.name ?? "Sandbox user", .bold, 20, color: Bank.text, style: .title3)
        let email = Bank.label(user?.email ?? "Not signed in", .regular, 15, color: Bank.muted)
        add(PanelView(Bank.vstack([name, email], spacing: 4)), 24)

        let kyc = profile.verificationSummary
        add(caption("YOU"), 8)
        add(SoftGroup([
            AccountRow(icon: "icon-check-circle", title: "Identity verification",
                       detail: kyc.title == "Verified" ? "Verified" : "\(kyc.title) · \(kyc.done) of \(kyc.total) steps",
                       onTap: { [weak self] in self?.navigationController?.pushViewController(VerificationViewController(), animated: true) }),
            AccountRow(icon: "building.columns", title: "Your account", detail: "IBAN, statements, limits",
                       onTap: { [weak self] in
                           guard let self = self else { return }
                           self.navigationController?.pushViewController(AccountViewController(holder: self.user?.name), animated: true)
                       }),
            AccountRow(icon: "icon-card", title: "Account plan & fees", detail: "Your plan, monthly fee and invoices",
                       onTap: { [weak self] in self?.navigationController?.pushViewController(AccountPlanViewController(), animated: true) }),
        ]), 24)
        add(caption("SAFETY AND MESSAGES"), 8)
        let unread = profile.unreadCount
        add(SoftGroup([
            AccountRow(icon: "lock", title: "Security", detail: profile.appLock ? "\(AppLock.methodName) is on" : "Face ID, devices, password",
                       onTap: { [weak self] in self?.navigationController?.pushViewController(SecurityViewController(), animated: true) }),
            AccountRow(icon: "wifi", title: "Wireless Gateway", detail: "Your bank on a computer, through this iPhone",
                       onTap: { [weak self] in self?.navigationController?.pushViewController(WirelessGatewayViewController(), animated: true) }),
            AccountRow(icon: "icon-info", title: "Notifications", detail: unread == 0 ? "All read" : "\(unread) new",
                       onTap: { [weak self] in self?.navigationController?.pushViewController(NotificationsViewController(), animated: true) }),
            AccountRow(icon: "icon-contacts", title: "Help and support", detail: "Chat, tickets, report fraud",
                       onTap: { [weak self] in self?.navigationController?.pushViewController(SupportViewController(), animated: true) }),
        ]), 24)
        // iOS keeps the app's language: iPhone Settings → Diro → Language.
        let lang = Localizer.language
        let languageName = Locale(identifier: lang).localizedString(forLanguageCode: lang)?.localizedCapitalized ?? lang
        add(SoftGroup([
            AccountRow(icon: "globe", title: "Language", detail: languageName,
                       onTap: { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }),
        ]), 8)
        add(MoneyUI.footnote("Change the app language in iPhone Settings."), 24)
        add(SoftGroup([
            AccountRow(icon: "arrow.up.right", title: "Account settings", detail: "On auth.diraco.com",
                       onTap: { [weak self] in self?.present(SFSafariViewController(url: DiracoServices.authSiteURL), animated: true) }),
        ]), 24)
        let signOut = BankButton("Sign out", style: .outline)
        signOut.addTarget(self, action: #selector(signOutTapped), for: .touchUpInside)
        add(signOut, 0)
    }

    @objc private func signOutTapped() {
        // Forgets the sessions on this phone and revokes the grant at DIRACO (in the background).
        Task { await DiracoServices.signOut() }
        onSignOut()
    }
}
