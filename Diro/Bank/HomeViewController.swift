import UIKit

/// Home: greeting, balance, Add money and Withdraw, the cards, quick actions (Add money, Pay a link,
/// Card details, Lock card) and recent activity.
final class HomeViewController: UIViewController, UICollectionViewDataSource {
    private let store = WalletStore.shared
    private let userName: String?

    private let scroll = UIScrollView()
    private let stack = Bank.vstack([], spacing: 0)
    private let balanceLabel = Bank.label("", .heavy, 40, color: Bank.text, style: .largeTitle)
    private lazy var cardsView = UICollectionView(frame: .zero, collectionViewLayout: makeCardLayout())
    private let pageControl = UIPageControl()
    private let cardCaption = Bank.label("", .semibold, 13, color: Bank.muted, style: .footnote)
    private let lockAction = QuickActionButton(title: "Lock card", icon: "lock")
    private let activityCount = TagLabel("0")
    private let activityList = Bank.vstack([])
    private var currentCard = 0

    init(userName: String?) {
        self.userName = userName
        super.init(nibName: nil, bundle: nil)
        tabBarItem = UITabBarItem(title: "Home", image: Bank.symbol("house", 17, .regular), selectedImage: Bank.symbol("house.fill", 17, .regular))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page

        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
        ])

        add(header(), space: 16)
        add(SandboxBanner(), space: 16)
        add(balancePanel(), space: 12)
        add(moneyButtons(), space: 28)
        add(sectionTitle("Your cards", action: ("New card", #selector(newCard))), space: 12)
        add(cardsSection(), space: 24)
        add(quickActions(), space: 28)
        add(activityHeader(), space: 4)
        add(activityList, space: 0)

        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: WalletStore.didChange, object: nil)
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    private func add(_ v: UIView, space: CGFloat) {
        stack.addArrangedSubview(v)
        stack.setCustomSpacing(space, after: v)
    }

    // MARK: Sections

    private func header() -> UIView {
        let greeting = Bank.label(userName.map { "Welcome back, \($0.split(separator: " ").first.map(String.init) ?? $0) 👋" } ?? "Hey there 👋",
                                  .heavy, 24, color: Bank.text, style: .title1, lines: 2)
        greeting.accessibilityTraits = .header
        let initials = (userName ?? "Diraco").split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
        let avatar = UILabel()
        avatar.text = initials.uppercased()
        avatar.font = Bank.font(.bold, 15)
        avatar.textAlignment = .center
        avatar.textColor = .white
        avatar.backgroundColor = Bank.ink
        avatar.layer.cornerRadius = 20
        avatar.clipsToBounds = true
        avatar.isAccessibilityElement = false
        avatar.widthAnchor.constraint(equalToConstant: 40).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 40).isActive = true
        return Bank.hstack([greeting, avatar], spacing: 12)
    }

    private func balancePanel() -> UIView {
        let tags = Bank.hstack([TagLabel("Balance", .dark), TagLabel(store.currency), UIView()], spacing: 6)
        balanceLabel.textAlignment = .right
        balanceLabel.adjustsFontSizeToFitWidth = true
        balanceLabel.minimumScaleFactor = 0.6
        let help = UIButton(type: .system)
        help.setImage(Bank.symbol("questionmark.circle", 14, .regular), for: .normal)
        help.tintColor = Bank.muted
        help.accessibilityLabel = "About your balance"
        help.addTarget(self, action: #selector(balanceHelp), for: .touchUpInside)
        let available = Bank.hstack([UIView(), Bank.label("Available to spend", .regular, 13, color: Bank.muted, style: .footnote), help], spacing: 4)
        return PanelView(Bank.vstack([tags, balanceLabel, available], spacing: 6), padding: 16)
    }

    private func moneyButtons() -> UIView {
        let add = BankButton("Add money", icon: "plus")
        add.addTarget(self, action: #selector(addMoney), for: .touchUpInside)
        let withdraw = BankButton("Withdraw", icon: "arrow.down", style: .outline)
        withdraw.addTarget(self, action: #selector(withdraw), for: .touchUpInside)
        let row = Bank.hstack([add, withdraw], spacing: 10, alignment: .fill)
        row.distribution = .fillEqually
        return row
    }

    private func sectionTitle(_ title: String, action: (String, Selector)?) -> UIView {
        let label = Bank.label(title, .bold, 17, color: Bank.text, style: .headline)
        label.accessibilityTraits = .header
        var views: [UIView] = [label, UIView()]
        if let action {
            let b = UIButton(type: .system)
            b.setAttributedTitle(NSAttributedString(string: action.0, attributes: [.font: Bank.font(.semibold, 14), .foregroundColor: Bank.blue]), for: .normal)
            b.addTarget(self, action: action.1, for: .touchUpInside)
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
        // The carousel bleeds to the screen edges.
        let bleed = UIView()
        cardsView.translatesAutoresizingMaskIntoConstraints = false
        bleed.addSubview(cardsView)
        NSLayoutConstraint.activate([
            cardsView.topAnchor.constraint(equalTo: bleed.topAnchor),
            cardsView.bottomAnchor.constraint(equalTo: bleed.bottomAnchor),
            cardsView.leadingAnchor.constraint(equalTo: bleed.leadingAnchor, constant: -20),
            cardsView.trailingAnchor.constraint(equalTo: bleed.trailingAnchor, constant: 20),
        ])
        return Bank.vstack([bleed, cardCaption, pageControl], spacing: 8, alignment: .fill)
    }

    private func quickActions() -> UIView {
        let add = QuickActionButton(title: "Add money", icon: "plus")
        add.addTarget(self, action: #selector(addMoney), for: .touchUpInside)
        let payButton = QuickActionButton(title: "Pay a link", icon: "qrcode.viewfinder")
        payButton.addTarget(self, action: #selector(payLinkTapped), for: .touchUpInside)
        let details = QuickActionButton(title: "Card details", icon: "creditcard")
        details.addTarget(self, action: #selector(cardDetails), for: .touchUpInside)
        lockAction.addTarget(self, action: #selector(toggleLock), for: .touchUpInside)
        let row = Bank.hstack([add, payButton, details, lockAction], spacing: 4, alignment: .top)
        row.distribution = .fillEqually
        return row
    }

    private func activityHeader() -> UIView {
        let label = Bank.label("Recent activity", .bold, 17, color: Bank.text, style: .headline)
        label.accessibilityTraits = .header
        let all = UIButton(type: .system)
        all.setAttributedTitle(NSAttributedString(string: "See all", attributes: [.font: Bank.font(.semibold, 14), .foregroundColor: Bank.blue]), for: .normal)
        all.addTarget(self, action: #selector(seeAll), for: .touchUpInside)
        return Bank.hstack([label, activityCount, UIView(), all], spacing: 8)
    }

    // MARK: Data

    @objc private func refresh() {
        balanceLabel.text = store.amount(store.balance)
        balanceLabel.accessibilityLabel = "Balance \(store.currency) \(store.amount(store.balance))"
        cardsView.reloadData()
        pageControl.numberOfPages = store.cards.count
        currentCard = min(currentCard, max(store.cards.count - 1, 0))
        updateCardInfo()

        activityCount.text = "\(store.transactions.count)"
        activityList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if store.transactions.isEmpty {
            activityList.addArrangedSubview(Bank.label("No activity yet. Add money to get started.", .regular, 14, color: Bank.muted, lines: 0))
        }
        for (i, t) in store.transactions.prefix(5).enumerated() {
            if i > 0 {
                let rule = UIView()
                rule.backgroundColor = Bank.line
                rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
                activityList.addArrangedSubview(rule)
            }
            activityList.addArrangedSubview(TransactionRow(t))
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

    @objc private func seeAll() {
        tabBarController?.selectedIndex = 1
    }

    @objc private func balanceHelp() {
        notice("Available to spend", "Money you can use now for payments and withdrawals. In the sandbox this is a sample amount.")
    }

    private func notice(_ title: String, _ message: String) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }
}
