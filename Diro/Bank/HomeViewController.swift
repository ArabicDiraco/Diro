import UIKit

/// Home. A blue gradient top with the person (initials, greeting and name),
/// the available balance and Add money, Withdraw and "more"; then a white panel with rounded top
/// corners holding quick actions, the cards and the latest transactions.
final class HomeViewController: UIViewController, UICollectionViewDataSource {
    private let store = WalletStore.shared
    private let userName: String?

    private let scroll = UIScrollView()
    private let header = HeaderGradientView()
    private let sheet = UIView()
    private let balanceLabel = UILabel()
    private lazy var cardsView = UICollectionView(frame: .zero, collectionViewLayout: makeCardLayout())
    private let pageControl = UIPageControl()
    private let cardCaption = Bank.label("", .semibold, 13, color: Bank.muted, style: .footnote)
    private let lockAction = CircleAction(title: "Lock card", icon: "lock")
    private let transactionsList = Bank.vstack([])
    private let savingsList = Bank.vstack([], spacing: 10)
    private var currentCard = 0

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
        let topFill = UIView()
        topFill.backgroundColor = HeaderGradientView.top

        sheet.backgroundColor = .white
        sheet.layer.cornerRadius = 28
        sheet.layer.cornerCurve = .continuous
        sheet.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]

        let headerContent = headerContent()
        let sheetContent = Bank.vstack([], spacing: 0)
        for (v, space) in [(quickActions(), 28), (cardsHeader(), 12), (cardsSection(), 28),
                           (savingsHeader(), 12), (savingsList, 28),
                           (transactionsHeader(), 4), (transactionsList, 0)] as [(UIView, CGFloat)] {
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

        let top = Bank.hstack([avatar, who, UIView()], spacing: 12)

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
        withdraw.addTarget(self, action: #selector(withdraw), for: .touchUpInside)
        let more = UIButton(type: .system)
        more.setImage(Bank.symbol("ellipsis", 17, .bold), for: .normal)
        more.tintColor = Bank.ink
        more.backgroundColor = .white
        more.layer.cornerRadius = 23
        more.accessibilityLabel = "More"
        more.showsMenuAsPrimaryAction = true
        more.menu = UIMenu(children: [
            UIAction(title: "Pay a link", image: Bank.symbol("qrcode.viewfinder", 15)) { [weak self] _ in self?.payLinkTapped() },
            UIAction(title: "Card details", image: Bank.symbol("creditcard", 15)) { [weak self] _ in self?.cardDetails() },
            UIAction(title: "Get a new card", image: Bank.symbol("plus.rectangle.on.rectangle", 15)) { [weak self] _ in self?.newCard() },
            UIAction(title: "All activity", image: Bank.symbol("list.bullet", 15)) { [weak self] _ in self?.seeAll() },
        ])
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

    private func cardsHeader() -> UIView {
        sectionTitle("Your cards", link: ("New card", #selector(newCard)))
    }

    private func savingsHeader() -> UIView {
        sectionTitle("Savings", link: ("New goal", #selector(newGoal)))
    }

    private func transactionsHeader() -> UIView {
        sectionTitle("Transactions", link: ("See all", #selector(seeAll)))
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

    private func makeCardLayout() -> UICollectionViewLayout {
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(0.86), heightDimension: .fractionalHeight(1)), subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .groupPagingCentered
        section.interGroupSpacing = 12
        section.visibleItemsInvalidationHandler = { [weak self] items, offset, env in
            guard let self else { return }
            let center = offset.x + env.container.contentSize.width / 2
            if let nearest = items.min(by: { abs($0.frame.midX - center) < abs($1.frame.midX - center) }),
               nearest.indexPath.item != self.currentCard {
                self.currentCard = nearest.indexPath.item
                self.updateCardInfo()
            }
        }
        return UICollectionViewCompositionalLayout(section: section)
    }

    private func cardsSection() -> UIView {
        cardsView.backgroundColor = .clear
        cardsView.clipsToBounds = false
        cardsView.dataSource = self
        cardsView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "card")
        cardsView.heightAnchor.constraint(equalToConstant: 196).isActive = true
        pageControl.currentPageIndicatorTintColor = Bank.ink
        pageControl.pageIndicatorTintColor = Bank.line
        pageControl.isUserInteractionEnabled = false
        cardCaption.textAlignment = .center
        // The carousel runs to the screen edges.
        let bleed = UIView()
        cardsView.translatesAutoresizingMaskIntoConstraints = false
        bleed.addSubview(cardsView)
        NSLayoutConstraint.activate([
            cardsView.topAnchor.constraint(equalTo: bleed.topAnchor),
            cardsView.bottomAnchor.constraint(equalTo: bleed.bottomAnchor),
            cardsView.leadingAnchor.constraint(equalTo: bleed.leadingAnchor, constant: -20),
            cardsView.trailingAnchor.constraint(equalTo: bleed.trailingAnchor, constant: 20),
        ])
        return Bank.vstack([bleed, cardCaption, pageControl], spacing: 8)
    }

    // MARK: Data

    @objc private func refresh() {
        let amount = NSMutableAttributedString(string: store.currency + " ", attributes: [
            .font: Bank.font(.bold, 24, .title2), .foregroundColor: UIColor.white.withAlphaComponent(0.85),
        ])
        amount.append(NSAttributedString(string: store.amount(store.balance), attributes: [
            .font: Bank.font(.heavy, 42, .largeTitle), .foregroundColor: UIColor.white,
        ]))
        balanceLabel.attributedText = amount
        balanceLabel.accessibilityLabel = "Available balance \(store.currency) \(store.amount(store.balance))"

        cardsView.reloadData()
        pageControl.numberOfPages = store.cards.count
        currentCard = min(currentCard, max(store.cards.count - 1, 0))
        updateCardInfo()

        savingsList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for goal in store.savings {
            let bar = SavingsBar(goal, store: store)
            bar.addAction(UIAction { [weak self] _ in self?.showGoal(goal) }, for: .touchUpInside)
            savingsList.addArrangedSubview(bar)
        }

        transactionsList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if store.transactions.isEmpty {
            transactionsList.addArrangedSubview(Bank.label("No transactions yet. Add money to get started.", .regular, 14, color: Bank.muted, lines: 0))
        }
        for t in store.transactions.prefix(5) {
            transactionsList.addArrangedSubview(TransactionRow(t, redOutgoing: true))
        }
    }

    private func updateCardInfo() {
        pageControl.currentPage = currentCard
        guard store.cards.indices.contains(currentCard) else { return }
        let card = store.cards[currentCard]
        cardCaption.text = "\(card.name) •••• \(card.last4)\(card.isLocked ? " · Locked" : "")"
        lockAction.setTitle(card.isLocked ? "Unlock card" : "Lock card", icon: card.isLocked ? "lock.open" : "lock")
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        store.cards.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "card", for: indexPath)
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        let card = PaymentCardView(card: store.cards[indexPath.item])
        card.frame = cell.contentView.bounds
        card.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cell.contentView.addSubview(card)
        return cell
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
    @objc private func payLinkTapped() {
        present(PayLinkViewController.inSheet(), animated: true)
    }

    @objc private func newCard() {
        navigationController?.pushViewController(ChooseCardViewController(), animated: true)
    }

    @objc private func cardDetails() {
        guard store.cards.indices.contains(currentCard) else { return }
        let c = store.cards[currentCard]
        notice(c.name, "Number •••• •••• •••• \(c.last4)\nType \(c.kind.rawValue)\nStatus \(c.isLocked ? "Locked" : "Active")\n\nFull card details appear here once cards are issued through Diraco Pay.")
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
        notice("New savings goal", "Sandbox: creating savings goals arrives with Diraco Pay savings accounts. Diro only shows sample goals for now.")
    }

    @objc private func seeAll() {
        tabBarController?.selectedIndex = 1
    }

    private func notice(_ title: String, _ message: String) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }
}

// MARK: - Parts of Home

/// Deep brand blue at the top fading to light sky blue.
private final class HeaderGradientView: UIView {
    static let top = UIColor(hex: 0x1F4E96)
    override class var layerClass: AnyClass { CAGradientLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        let g = layer as! CAGradientLayer
        g.colors = [Self.top.cgColor, UIColor(hex: 0x2B6CB8).cgColor, UIColor(hex: 0x6295D1).cgColor, UIColor(hex: 0xB9D4EC).cgColor]
        g.locations = [0, 0.3, 0.7, 1]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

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
        let circle = UIView()
        circle.backgroundColor = .white
        circle.layer.cornerRadius = 28
        circle.layer.borderWidth = 1
        circle.layer.borderColor = Bank.line.cgColor
        iconView.tintColor = Bank.blue
        iconView.translatesAutoresizingMaskIntoConstraints = false
        circle.addSubview(iconView)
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

/// One savings goal: icon, name, "AED saved of target", percentage, a progress bar and, for
/// family savings, the initials of the people who save into it.
private final class SavingsBar: UIControl {
    init(_ goal: WalletStore.SavingsGoal, store: WalletStore) {
        super.init(frame: .zero)
        backgroundColor = .white
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = Bank.line.cgColor

        let tint = goal.isFamily ? Bank.green : Bank.blue
        let badge = UIView()
        badge.backgroundColor = goal.isFamily ? Bank.greenSoft : Bank.blueSoft
        badge.layer.cornerRadius = 20
        let icon = UIImageView(image: Bank.symbol(goal.isFamily ? "icon-family" : "icon-savings", 16))
        icon.tintColor = tint
        icon.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(icon)

        let name = Bank.label(goal.name, .bold, 15, color: Bank.text)
        let amounts = Bank.label("\(store.currency) \(store.amount(goal.saved)) of \(store.amount(goal.target))",
                                 .regular, 12, color: Bank.muted, style: .caption1, lines: 2)
        let percent = Bank.label("\(Int((goal.progress * 100).rounded()))%", .bold, 15, color: tint)
        percent.setContentHuggingPriority(.required, for: .horizontal)
        percent.setContentCompressionResistancePriority(.required, for: .horizontal)

        var right: [UIView] = []
        if goal.isFamily { right.append(Self.faces(goal.members)) }
        right.append(percent)
        let top = Bank.hstack([badge, Bank.vstack([name, amounts], spacing: 2), UIView()] + right, spacing: 12)

        let track = UIView()
        track.backgroundColor = Bank.line
        track.layer.cornerRadius = 4
        let fill = UIView()
        fill.backgroundColor = tint
        fill.layer.cornerRadius = 4
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)

        let stack = Bank.vstack([top, track], spacing: 14)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 40),
            badge.heightAnchor.constraint(equalToConstant: 40),
            icon.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            track.heightAnchor.constraint(equalToConstant: 8),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            // A sliver stays visible even at 0%.
            fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: CGFloat(max(goal.progress, 0.02))),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(goal.name), \(amounts.text ?? ""), \(percent.text ?? "")"
            + (goal.isFamily ? ", shared with \(goal.members.count) people" : "")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    /// Small overlapping circles with initials.
    private static func faces(_ initials: [String]) -> UIView {
        let colors = [Bank.ink, Bank.blue, Bank.green]
        let row = UIStackView()
        row.spacing = -8
        for (i, text) in initials.prefix(3).enumerated() {
            let face = Bank.label(text, .bold, 9, color: .white)
            face.textAlignment = .center
            face.backgroundColor = colors[i % colors.count]
            face.layer.cornerRadius = 12
            face.layer.borderWidth = 2
            face.layer.borderColor = UIColor.white.cgColor
            face.clipsToBounds = true
            face.widthAnchor.constraint(equalToConstant: 24).isActive = true
            face.heightAnchor.constraint(equalToConstant: 24).isActive = true
            row.addArrangedSubview(face)
        }
        return row
    }
}
