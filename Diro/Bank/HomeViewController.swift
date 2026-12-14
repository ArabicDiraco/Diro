import SafariServices
import UIKit

/// Home. A blue gradient top with the person (initials, greeting and name),
/// the available balance and Add money, Withdraw and "more"; then a white panel with rounded top
/// corners holding quick actions, savings, Diraco products, points and more options. Cards and transactions have their own tabs (Cards,
/// Activity); Lock card here acts on the main (first) card.
final class HomeViewController: UIViewController {
    private let store = WalletStore.shared
    private let userName: String?

    private let scroll = UIScrollView()
    private let header = HomeBackgroundView()
    private let topFill = UIView()
    private let sheet = UIView()
    private let balanceLabel = UILabel()
    private let lockAction = CircleAction(title: "Lock card", icon: "lock")
    private let bell = UIButton(type: .system)
    private let bellBadge = UILabel()
    private let savingsList = Bank.vstack([], spacing: 0)
    /// The card Lock card acts on: the main (first) card.
    private let currentCard = 0

    init(userName: String?) {
        self.userName = userName
        super.init(nibName: nil, bundle: nil)
        tabBarItem = UITabBarItem(title: "Home", image: Bank.symbol("house", 17, .regular), selectedImage: Bank.symbol("house.fill", 17, .regular))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white

        scroll.alwaysBounceVertical = true
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.backgroundColor = .white
        // Pulling down shows more of the top colour, not white.
        topFill.backgroundColor = HomeBackground.shared.topColor

        sheet.backgroundColor = .white
        sheet.layer.cornerRadius = 28
        sheet.layer.cornerCurve = .continuous
        sheet.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]

        let headerContent = headerContent()
        let sheetContent = Bank.vstack([], spacing: 0)
        for (v, space) in [(quickActions(), 28),
                           (savingsHeader(), 12), (savingsList, 28), (productsSection(), 32),
                           (sectionHeader("Diraco Points"), 12), (pointsRow(), 28),
                           (sectionHeader("More options"), 4), (moreOptions(), 0)] as [(UIView, CGFloat)] {
            sheetContent.addArrangedSubview(v)
            sheetContent.setCustomSpacing(space, after: v)
        }

        for v in [scroll] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        for v in [topFill, header, sheet] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; scroll.addSubview(v) }
        headerContent.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(headerContent)
        sheetContent.translatesAutoresizingMaskIntoConstraints = false
        sheet.addSubview(sheetContent)

        let frame = scroll.frameLayoutGuide, content = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            topFill.bottomAnchor.constraint(equalTo: header.topAnchor),
            topFill.heightAnchor.constraint(equalToConstant: 1000),
            topFill.leadingAnchor.constraint(equalTo: frame.leadingAnchor),
            topFill.trailingAnchor.constraint(equalTo: frame.trailingAnchor),

            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: frame.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: frame.trailingAnchor),

            headerContent.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            headerContent.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 20),
            headerContent.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -20),
            // The white panel overlaps the bottom 28 pt of the blue.
            headerContent.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -(28 + 28)),

            sheet.topAnchor.constraint(equalTo: header.bottomAnchor, constant: -28),
            sheet.leadingAnchor.constraint(equalTo: frame.leadingAnchor),
            sheet.trailingAnchor.constraint(equalTo: frame.trailingAnchor),
            sheet.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sheet.heightAnchor.constraint(greaterThanOrEqualTo: frame.heightAnchor, multiplier: 0.6),

            sheetContent.topAnchor.constraint(equalTo: sheet.topAnchor, constant: 28),
            sheetContent.leadingAnchor.constraint(equalTo: sheet.leadingAnchor, constant: 20),
            sheetContent.trailingAnchor.constraint(equalTo: sheet.trailingAnchor, constant: -20),
            sheetContent.bottomAnchor.constraint(lessThanOrEqualTo: sheet.bottomAnchor, constant: -24),
            content.widthAnchor.constraint(equalTo: frame.widthAnchor),   // scrolls up and down only
        ])
        // The panel hugs its content, but is at least 60% of the screen tall.
        let hug = sheetContent.bottomAnchor.constraint(equalTo: sheet.bottomAnchor, constant: -24)
        hug.priority = .defaultLow
        hug.isActive = true

        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: WalletStore.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateBell), name: ProfileStore.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateBackground), name: HomeBackground.didChange, object: nil)
        // Touch and hold the top of Home to change its background.
        header.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(changeBackground(_:))))
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    // MARK: Blue top

    private func headerContent() -> UIView {
        // Person
        let initials = (userName ?? "Diraco").split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
        let avatar = UILabel()
        avatar.text = initials.uppercased()
        avatar.font = Bank.font(.heavy, 17)
        avatar.textAlignment = .center
        avatar.textColor = Bank.blue
        avatar.backgroundColor = .white
        avatar.layer.cornerRadius = 24
        avatar.clipsToBounds = true
        avatar.isAccessibilityElement = false
        avatar.widthAnchor.constraint(equalToConstant: 48).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 48).isActive = true

        let greeting = Bank.label(Self.greeting(), .semibold, 13, color: UIColor.white.withAlphaComponent(0.85), style: .footnote)
        let name = Bank.label(userName ?? "Welcome", .bold, 17, color: .white, style: .headline)
        let who = Bank.vstack([greeting, name], spacing: 2)
        who.isAccessibilityElement = true
        who.accessibilityLabel = "\(greeting.text ?? ""), \(name.text ?? "")"
        who.accessibilityTraits = .header

        // Bell, top right: opens Notifications; the badge counts the new ones.
        bell.setImage(Bank.symbol("icon-bell", 18), for: .normal)
        bell.tintColor = Bank.ink
        bell.backgroundColor = .white
        bell.layer.cornerRadius = 23
        bell.widthAnchor.constraint(equalToConstant: 46).isActive = true
        bell.heightAnchor.constraint(equalToConstant: 46).isActive = true
        bell.useSystemGlass()
        bell.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(NotificationsViewController(), animated: true)
        }, for: .touchUpInside)
        bellBadge.font = Bank.font(.bold, 11, .caption2)
        bellBadge.textColor = .white
        bellBadge.textAlignment = .center
        bellBadge.backgroundColor = Bank.red
        bellBadge.layer.cornerRadius = 9
        bellBadge.clipsToBounds = true
        bellBadge.translatesAutoresizingMaskIntoConstraints = false
        bell.addSubview(bellBadge)
        NSLayoutConstraint.activate([
            bellBadge.heightAnchor.constraint(equalToConstant: 18),
            bellBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
            bellBadge.topAnchor.constraint(equalTo: bell.topAnchor, constant: -2),
            bellBadge.trailingAnchor.constraint(equalTo: bell.trailingAnchor, constant: 2),
        ])
        updateBell()

        let top = Bank.hstack([avatar, who, UIView(), bell], spacing: 12)

        // Balance
        let caption = Bank.label("Available balance", .semibold, 14, color: UIColor.white.withAlphaComponent(0.85))
        balanceLabel.adjustsFontForContentSizeCategory = true
        balanceLabel.adjustsFontSizeToFitWidth = true
        balanceLabel.minimumScaleFactor = 0.6
        let sandbox = TagPill(text: "Sandbox · sample balance, no money moves")

        // Add money, Withdraw, more
        let add = HeaderButton(title: "Add money", filled: true)
        add.addTarget(self, action: #selector(addMoney), for: .touchUpInside)
        let withdraw = HeaderButton(title: "Withdraw", filled: false)
        withdraw.addTarget(self, action: #selector(HomeViewController.withdraw), for: .touchUpInside)
        let more = UIButton(type: .system)
        more.setImage(Bank.symbol("ellipsis", 17, .bold), for: .normal)
        more.tintColor = Bank.ink
        more.backgroundColor = .white
        more.layer.cornerRadius = 23
        more.accessibilityLabel = "More"
        more.showsMenuAsPrimaryAction = true
        more.menu = UIMenu(children: [
            UIAction(title: "Send money", image: Bank.symbol("paperplane", 15)) { [weak self] _ in self?.sendMoney() },
            UIAction(title: "Receive money", image: Bank.symbol("arrow.down.left", 15)) { [weak self] _ in
                self?.navigationController?.pushViewController(ReceiveViewController(), animated: true)
            },
            UIAction(title: "Pay a link", image: Bank.symbol("qrcode.viewfinder", 15)) { [weak self] _ in self?.payLinkTapped() },
            UIAction(title: "Request money", image: Bank.symbol("arrow.down.left", 15)) { [weak self] _ in
                self?.navigationController?.pushViewController(PaymentRequestsViewController(), animated: true)
            },
            UIAction(title: "Exchange", image: Bank.symbol("chevron.up.chevron.down", 15)) { [weak self] _ in
                self?.navigationController?.pushViewController(ExchangeViewController(), animated: true)
            },
            UIAction(title: "Send abroad", image: Bank.symbol("building.columns", 15)) { [weak self] _ in
                self?.navigationController?.pushViewController(BeneficiariesViewController(), animated: true)
            },
            UIAction(title: "Account details", image: Bank.symbol("building.columns", 15)) { [weak self] _ in self?.openAccount() },
            UIAction(title: "Card details", image: Bank.symbol("creditcard", 15)) { [weak self] _ in self?.cardDetails() },
            UIAction(title: "Get a new card", image: Bank.symbol("plus.rectangle.on.rectangle", 15)) { [weak self] _ in self?.newCard() },
            UIAction(title: "All activity", image: Bank.symbol("list.bullet", 15)) { [weak self] _ in self?.seeAll() },
            UIAction(title: "Change background", image: Bank.symbol("photo", 15)) { [weak self] _ in self?.changeBackground() },
        ])
        more.useSystemGlass()
        more.widthAnchor.constraint(equalToConstant: 46).isActive = true
        more.heightAnchor.constraint(equalToConstant: 46).isActive = true
        let buttons = Bank.hstack([add, withdraw, more], spacing: 10)
        add.widthAnchor.constraint(equalTo: withdraw.widthAnchor).isActive = true

        let stack = Bank.vstack([top, caption, balanceLabel, sandbox, buttons], spacing: 4, alignment: .leading)
        stack.setCustomSpacing(36, after: top)
        stack.setCustomSpacing(8, after: balanceLabel)
        stack.setCustomSpacing(24, after: sandbox)
        for v in [top, buttons] { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    private static func greeting() -> String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    // MARK: White panel

    private func quickActions() -> UIView {
        let title = sectionTitle("Quick actions", link: nil)
        let pay = CircleAction(title: "Pay a link", icon: "qrcode.viewfinder")
        pay.addTarget(self, action: #selector(payLinkTapped), for: .touchUpInside)
        let details = CircleAction(title: "Card details", icon: "creditcard")
        details.addTarget(self, action: #selector(cardDetails), for: .touchUpInside)
        lockAction.addTarget(self, action: #selector(toggleLock), for: .touchUpInside)
        let card = CircleAction(title: "New card", icon: "plus.rectangle.on.rectangle")
        card.addTarget(self, action: #selector(newCard), for: .touchUpInside)
        let activity = CircleAction(title: "Activity", icon: "list.bullet")
        activity.addTarget(self, action: #selector(seeAll), for: .touchUpInside)
        let row = Bank.hstack([pay, details, lockAction, card, activity], spacing: 4, alignment: .top)
        row.distribution = .fillEqually
        return Bank.vstack([title, row], spacing: 14)
    }

    /// "Savings accounts" with a round + button.
    private func savingsHeader() -> UIView {
        let label = Bank.label("Savings accounts", .bold, 18, color: Bank.text, style: .headline)
        label.accessibilityTraits = .header
        let add = UIButton(type: .system)
        add.setImage(Bank.symbol("plus", 16), for: .normal)
        add.tintColor = Bank.text
        add.backgroundColor = Bank.panel
        add.layer.cornerRadius = 20
        add.accessibilityLabel = "New savings account"
        add.addTarget(self, action: #selector(newGoal), for: .touchUpInside)
        add.widthAnchor.constraint(equalToConstant: 40).isActive = true
        add.heightAnchor.constraint(equalToConstant: 40).isActive = true
        add.useSystemGlass(tint: Bank.text)
        return Bank.hstack([label, UIView(), add], spacing: 8)
    }

    /// Diraco products in a carousel that runs to the screen edges.
    private func productsSection() -> UIView {
        let row = Bank.hstack(DiracoProduct.all.map { product -> UIView in
            let card = ProductCardView(product)
            card.addAction(UIAction { [weak self] _ in self?.openProduct(product) }, for: .touchUpInside)
            return card
        }, spacing: 12, alignment: .top)
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.clipsToBounds = false
        scroll.decelerationRate = .fast
        row.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(row)
        let bleed = UIView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        bleed.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: bleed.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bleed.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: bleed.leadingAnchor, constant: -20),
            scroll.trailingAnchor.constraint(equalTo: bleed.trailingAnchor, constant: 20),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        return bleed
    }

    private func sectionHeader(_ title: String) -> UIView {
        let label = Bank.label(title, .bold, 18, color: Bank.text, style: .headline)
        label.accessibilityTraits = .header
        return label
    }

    /// Loyalty points: name and member number on the left, the points on the right.
    private func pointsRow() -> UIView {
        let name = Bank.label("Diraco Points", .bold, 16, color: Bank.text, style: .headline)
        let number = Bank.label(store.pointsNumber, .regular, 14, color: Bank.muted)
        let points = Bank.label("\(Self.grouped(store.points)) Points", .bold, 16, color: Bank.text, style: .headline)
        points.setContentHuggingPriority(.required, for: .horizontal)
        points.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = Bank.hstack([Bank.vstack([name, number], spacing: 4), UIView(), points], spacing: 12)
        let control = TapRow(row)
        control.accessibilityLabel = "Diraco Points, \(store.pointsNumber), \(points.text ?? "")"
        control.addAction(UIAction { [weak self] _ in
            self?.notice("Diraco Points", "Sandbox: sample points. Earning and spending points arrives with Diraco Pay.")
        }, for: .touchUpInside)
        return control
    }

    /// Rows that lead elsewhere: icon, title and an arrow.
    private func moreOptions() -> UIView {
        let account = optionRow("Account settings", icon: "icon-settings") { [weak self] in
            self?.present(SFSafariViewController(url: DiracoServices.authSiteURL), animated: true)
        }
        let lookAhead = optionRow("Look ahead", icon: "icon-calendar") { [weak self] in
            let screen = LookAheadViewController()
            screen.modalPresentationStyle = .fullScreen
            self?.present(screen, animated: true)
        }
        let bankAccount = optionRow("Your account", icon: "building.columns") { [weak self] in
            self?.openAccount()
        }
        let statements = optionRow("Statements", icon: "icon-doc") { [weak self] in
            guard let self = self else { return }
            self.navigationController?.pushViewController(StatementsViewController(holder: self.userName ?? "Sandbox user"), animated: true)
        }
        let notifications = optionRow("Notifications", icon: "icon-info") { [weak self] in
            self?.navigationController?.pushViewController(NotificationsViewController(), animated: true)
        }
        let security = optionRow("Security", icon: "lock") { [weak self] in
            self?.navigationController?.pushViewController(SecurityViewController(), animated: true)
        }
        let help = optionRow("Help and support", icon: "icon-contacts") { [weak self] in
            self?.navigationController?.pushViewController(SupportViewController(), animated: true)
        }
        let currencies = optionRow("Accounts in other currencies", icon: "icon-cash") { [weak self] in
            self?.navigationController?.pushViewController(CurrencyAccountsViewController(), animated: true)
        }
        let spending = optionRow("Financial overview", icon: "icon-activity") { [weak self] in
            self?.navigationController?.pushViewController(FinancialOverviewViewController(), animated: true)
        }
        let background = optionRow("Home background", icon: "photo") { [weak self] in self?.changeBackground() }
        return Bank.vstack([bankAccount, currencies, spending, statements, lookAhead, notifications, security, help, background, account])
    }

    private func optionRow(_ title: String, icon: String, action: @escaping () -> Void) -> UIView {
        let iconView = UIImageView(image: Bank.symbol(icon, 18))
        iconView.tintColor = Bank.blue
        iconView.contentMode = .center
        iconView.widthAnchor.constraint(equalToConstant: 32).isActive = true
        let label = Bank.label(title, .bold, 16, color: Bank.text, style: .headline)
        let chevron = UIImageView(image: Bank.symbol("icon-chevron-right", 13))
        chevron.tintColor = Bank.text
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let control = TapRow(Bank.hstack([iconView, label, UIView(), chevron], spacing: 16))
        control.accessibilityLabel = title
        control.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return control
    }

    /// "18,950"
    private static func grouped(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private func sectionTitle(_ title: String, link: (String, Selector)?) -> UIView {
        let label = Bank.label(title, .bold, 18, color: Bank.text, style: .headline)
        label.accessibilityTraits = .header
        var views: [UIView] = [label, UIView()]
        if let link {
            let b = UIButton(type: .system)
            b.setAttributedTitle(NSAttributedString(string: link.0, attributes: [.font: Bank.font(.semibold, 14), .foregroundColor: Bank.blue]), for: .normal)
            b.addTarget(self, action: link.1, for: .touchUpInside)
            views.append(b)
        }
        return Bank.hstack(views, spacing: 8)
    }

    // MARK: Data

    @objc private func updateBackground() {
        header.apply()
        topFill.backgroundColor = HomeBackground.shared.topColor
    }

    @objc private func changeBackground(_ press: UILongPressGestureRecognizer? = nil) {
        if let press = press, press.state != .began { return }
        navigationController?.pushViewController(HomeBackgroundViewController(), animated: true)
    }

    @objc private func updateBell() {
        let unread = ProfileStore.shared.unreadCount
        bellBadge.text = unread > 9 ? "9+" : "\(unread)"
        bellBadge.isHidden = unread == 0
        bell.accessibilityLabel = unread == 0 ? "Notifications" : "Notifications, \(unread) new"
    }

    @objc private func refresh() {
        let amount = NSMutableAttributedString(string: store.currency + " ", attributes: [
            .font: Bank.font(.bold, 24, .title2), .foregroundColor: UIColor.white.withAlphaComponent(0.85),
        ])
        amount.append(NSAttributedString(string: store.amount(store.balance), attributes: [
            .font: Bank.font(.heavy, 42, .largeTitle), .foregroundColor: UIColor.white,
        ]))
        balanceLabel.attributedText = amount
        balanceLabel.accessibilityLabel = "Available balance \(store.currency) \(store.amount(store.balance))"

        updateCardInfo()

        savingsList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for goal in store.savings {
            let owner = goal.isFamily ? "Family · \(goal.members.count) people" : (userName ?? "You")
            let row = SavingsRow(goal, owner: owner, store: store)
            row.addAction(UIAction { [weak self] _ in self?.showGoal(goal) }, for: .touchUpInside)
            savingsList.addArrangedSubview(row)
        }
        let total = store.savings.reduce(Decimal(0)) { $0 + $1.saved }
        let totalLabel = Bank.label("Total", .bold, 17, color: Bank.text, style: .headline)
        let totalAmount = Bank.label("\(store.currency) \(store.amount(total))", .bold, 17, color: Bank.text, style: .headline)
        let totalRow = Bank.hstack([totalLabel, UIView(), totalAmount], spacing: 8)
        totalRow.isLayoutMarginsRelativeArrangement = true
        totalRow.layoutMargins = UIEdgeInsets(top: 14, left: 0, bottom: 0, right: 0)
        totalRow.isAccessibilityElement = true
        totalRow.accessibilityLabel = "Total savings \(store.currency) \(store.amount(total))"
        savingsList.addArrangedSubview(totalRow)
    }

    private func updateCardInfo() {
        guard store.cards.indices.contains(currentCard) else { return }
        let card = store.cards[currentCard]
        lockAction.setTitle(card.isLocked ? "Unlock card" : "Lock card", icon: card.isLocked ? "lock.open" : "lock")
    }

    // MARK: Actions

    @objc private func addMoney() {
        present(AddMoneyViewController.inSheet(), animated: true)
    }

    @objc private func withdraw() {
        let alert = UIAlertController(title: "Withdraw", message: "To your linked bank account •••• 5678.", preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "Amount in \(self.store.currency)"
            field.keyboardType = .decimalPad
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Withdraw", style: .default) { [weak self, weak alert] _ in
            let text = (alert?.textFields?.first?.text ?? "").replacingOccurrences(of: ",", with: ".")
            guard let self, let value = Decimal(string: text), value > 0 else { return }
            if value > self.store.balance {
                self.notice("Not enough balance", "You can withdraw up to \(self.store.currency) \(self.store.amount(self.store.balance)).")
            } else {
                self.store.withdraw(value)
            }
        })
        present(alert, animated: true)
    }

    /// Scan or paste a Diraco Pay link and pay it in the Diro checkout.
    private func openProduct(_ product: DiracoProduct) {
        switch product.action {
        case .payLink: payLinkTapped()
        case .accountSettings: present(SFSafariViewController(url: DiracoServices.authSiteURL), animated: true)
        case .note(let text): notice(product.name, text)
        }
    }

    /// The bank account pages: details, statements, linked accounts and limits.
    private func openAccount() {
        navigationController?.pushViewController(AccountViewController(holder: userName), animated: true)
    }

    private func sendMoney() {
        present(SendMoneyViewController.inSheet(), animated: true)
    }

    @objc private func payLinkTapped() {
        present(PayLinkViewController.inSheet(), animated: true)
    }

    @objc private func newCard() {
        navigationController?.pushViewController(ChooseCardViewController(), animated: true)
    }

    /// The cards have their own tab.
    @objc private func cardDetails() {
        tabBarController?.selectedIndex = 3
    }

    @objc private func toggleLock() {
        guard store.cards.indices.contains(currentCard) else { return }
        store.toggleLock(store.cards[currentCard].id)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func showGoal(_ goal: WalletStore.SavingsGoal) {
        let left = max(goal.target - goal.saved, 0)
        var text = "\(store.currency) \(store.amount(goal.saved)) saved of \(store.amount(goal.target)).\n\(store.currency) \(store.amount(left)) to go."
        if goal.isFamily { text += "\nShared with \(goal.members.count) people." }
        notice(goal.name, text + "\n\nSandbox: savings will move real money once Diraco Pay offers savings accounts.")
    }

    @objc private func newGoal() {
        notice("New savings account", "Sandbox: opening savings accounts arrives with Diraco Pay. Diro only shows sample accounts for now.")
    }

    @objc private func seeAll() {
        tabBarController?.selectedIndex = 2
    }

    private func notice(_ title: String, _ message: String) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }
}

// MARK: - Parts of Home

/// Pill buttons on the blue: navy filled, or white with navy text.
private final class HeaderButton: UIButton {
    init(title: String, filled: Bool) {
        super.init(frame: .zero)
        var c = UIButton.Configuration.filled()
        c.cornerStyle = .capsule
        c.baseBackgroundColor = filled ? Bank.ink : .white
        c.baseForegroundColor = filled ? .white : Bank.ink
        c.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Bank.font(.bold, 15, .headline)]))
        c.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        configuration = c
        configurationUpdateHandler = { b in b.alpha = b.isHighlighted ? 0.85 : 1 }
        useSystemGlass(prominent: filled, tint: Bank.ink)
        heightAnchor.constraint(equalToConstant: 46).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Small translucent pill on the blue.
private final class TagPill: UIView {
    init(text: String) {
        super.init(frame: .zero)
        backgroundColor = UIColor.white.withAlphaComponent(0.2)
        layer.cornerRadius = 10
        let label = Bank.label(text, .semibold, 11, color: .white, style: .caption2)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// A white circle with a thin border and a blue icon, with a caption under it.
private final class CircleAction: UIControl {
    private let iconView = UIImageView()
    private let caption = Bank.label("", .regular, 12, color: Bank.muted, style: .caption1)

    init(title: String, icon: String) {
        super.init(frame: .zero)
        // iOS 26: a clear Liquid Glass circle drawn by iOS; before: a soft blue circle.
        let circle = Bank.glassCircle(tint: nil) ?? UIView()
        if !(circle is UIVisualEffectView) { circle.backgroundColor = Bank.blueSoft }
        circle.layer.cornerRadius = 28
        circle.layer.cornerCurve = .continuous
        circle.clipsToBounds = true
        circle.isUserInteractionEnabled = false
        iconView.tintColor = Bank.blue
        iconView.translatesAutoresizingMaskIntoConstraints = false
        ((circle as? UIVisualEffectView)?.contentView ?? circle).addSubview(iconView)
        caption.textAlignment = .center
        caption.numberOfLines = 2
        let stack = Bank.vstack([circle, caption], spacing: 8, alignment: .center)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            circle.widthAnchor.constraint(equalToConstant: 56),
            circle.heightAnchor.constraint(equalToConstant: 56),
            iconView.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        setTitle(title, icon: icon)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    func setTitle(_ title: String, icon: String) {
        caption.text = title
        iconView.image = Bank.symbol(icon, 20, .regular)
        accessibilityLabel = title
    }
}

/// One savings account, as a plain row: icon, name, a link line with who it belongs to, and the
/// amount saved on the right.
private final class SavingsRow: UIControl {
    init(_ goal: WalletStore.SavingsGoal, owner: String, store: WalletStore) {
        super.init(frame: .zero)
        let icon = UIImageView(image: Bank.symbol(goal.isFamily ? "icon-family" : "icon-savings", 20))
        icon.tintColor = Bank.blue
        icon.contentMode = .center
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let name = Bank.label(goal.name, .bold, 16, color: Bank.text, style: .headline, lines: 2)
        let link = UIImageView(image: Bank.symbol("icon-link", 12))
        link.tintColor = Bank.muted
        link.setContentHuggingPriority(.required, for: .horizontal)
        let ownerLabel = Bank.label(owner, .regular, 14, color: Bank.muted)
        let ownerLine = Bank.hstack([link, ownerLabel], spacing: 6)
        let texts = Bank.vstack([name, ownerLine], spacing: 4, alignment: .leading)

        let amount = Bank.label("\(store.currency) \(store.amount(goal.saved))", .bold, 16, color: Bank.text, style: .headline)
        amount.setContentHuggingPriority(.required, for: .horizontal)
        amount.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = Bank.hstack([icon, texts, amount], spacing: 16)
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 32),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(goal.name), \(owner), \(amount.text ?? "")"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }
}

/// A tappable row around any content, 14 points above and below, that dims while pressed.
final class TapRow: UIControl {
    init(_ content: UIView, padding: CGFloat = 14) {
        super.init(frame: .zero)
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: padding),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }
}
