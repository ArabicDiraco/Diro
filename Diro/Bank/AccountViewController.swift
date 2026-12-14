import UIKit

// The bank account pages: Your account (the hub), Account details, Statements, Linked bank accounts and
// Limits. Flat house style: soft grey groups and no grey outlines or separator lines.
//
// Sandbox only: the IBAN, statements, linked accounts and limits are sample data in `WalletStore`.
// The real account, its IBAN and its limits come from Diraco Pay and its partner bank.

// MARK: - Shared pieces

/// A pushed screen with a large title and a scrolling column of content.
class AccountScreen: UIViewController {
    let store = WalletStore.shared
    let content = Bank.vstack([], spacing: 0)

    init(title: String) {
        super.init(nibName: nil, bundle: nil)
        self.title = title
        navigationItem.largeTitleDisplayMode = .always
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page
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
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -32),
            content.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
        ])
        // Pull down to load the latest from Diraco Pay; the bar at the bottom says when you're offline or it failed.
        let pull = UIRefreshControl()
        pull.addAction(UIAction { [weak pull] _ in
            Task { @MainActor in
                await BankSync.shared.refresh()
                pull?.endRefreshing()
            }
        }, for: .valueChanged)
        scroll.refreshControl = pull
        let bar = SyncStatusBar()
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: WalletStore.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: PaymentEngine.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: ProfileStore.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: MoneyStore.didChange, object: nil)
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Home hides the bar; the account pages use it for the title and Back.
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    /// Builds the content; called again when the wallet changes.
    func render() {}

    @objc private func storeChanged() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    func add(_ v: UIView, _ space: CGFloat) {
        content.addArrangedSubview(v)
        content.setCustomSpacing(space, after: v)
    }

    func caption(_ text: String) -> UILabel {
        let l = Bank.label(text, .semibold, 13, color: Bank.muted, style: .footnote)
        l.accessibilityTraits = .header
        return l
    }

    func notice(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    func share(_ items: [Any], from source: UIView) {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = source
        sheet.popoverPresentationController?.sourceRect = source.bounds
        present(sheet, animated: true)
    }
}

/// Rows on one soft grey panel, with space between them instead of lines.
func SoftGroup(_ rows: [UIView]) -> UIView {
    PanelView(Bank.vstack(rows, spacing: 0), padding: 4, color: Bank.panel, radius: 16)
}

/// Icon on a white disc, a title, an optional line under it, and an optional chevron or trailing view.
final class AccountRow: UIControl {
    private let onTap: (() -> Void)?

    init(icon: String?, title: String, detail: String? = nil, trailing: UIView? = nil,
         chevron: Bool = true, onTap: (() -> Void)? = nil) {
        self.onTap = onTap
        super.init(frame: .zero)
        var views: [UIView] = []
        if let icon = icon {
            let disc = UIView()
            disc.backgroundColor = .white
            disc.layer.cornerRadius = 18
            let iv = UIImageView(image: Bank.symbol(icon, 15))
            iv.tintColor = Bank.ink
            iv.translatesAutoresizingMaskIntoConstraints = false
            disc.addSubview(iv)
            NSLayoutConstraint.activate([
                disc.widthAnchor.constraint(equalToConstant: 36),
                disc.heightAnchor.constraint(equalToConstant: 36),
                iv.centerXAnchor.constraint(equalTo: disc.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
            ])
            views.append(disc)
        }
        let titleLabel = Bank.label(title, .bold, 15, color: Bank.text, lines: 0)
        var texts: [UIView] = [titleLabel]
        if let detail = detail { texts.append(Bank.label(detail, .regular, 13, color: Bank.muted, style: .footnote, lines: 0)) }
        views.append(Bank.vstack(texts, spacing: 2))
        views.append(UIView())
        if let trailing = trailing {
            trailing.setContentHuggingPriority(.required, for: .horizontal)
            trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
            views.append(trailing)
        }
        if chevron && onTap != nil {
            let c = UIImageView(image: Bank.symbol("icon-chevron-right", 13))
            c.tintColor = Bank.muted
            c.setContentHuggingPriority(.required, for: .horizontal)
            views.append(c)
        }
        let row = Bank.hstack(views, spacing: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.isUserInteractionEnabled = trailing is UIControl
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
        if onTap != nil {
            addTarget(self, action: #selector(tapped), for: .touchUpInside)
            accessibilityTraits = .button
        }
        if !(trailing is UIControl) {
            isAccessibilityElement = true
            accessibilityLabel = [title, detail].compactMap { $0 }.joined(separator: ", ")
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted && onTap != nil ? 0.6 : 1 } }

    @objc private func tapped() { onTap?() }
}

/// A small pill button in the house style ("Copy", "Change").
func SmallButton(_ title: String, action: @escaping (UIButton) -> Void) -> UIButton {
    var c = UIButton.Configuration.filled()
    c.cornerStyle = .capsule
    c.baseBackgroundColor = .white
    c.baseForegroundColor = Bank.ink
    c.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Bank.font(.semibold, 13, .footnote)]))
    c.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
    let button = UIButton(configuration: c, primaryAction: UIAction { a in
        if let b = a.sender as? UIButton { action(b) }
    })
    if let glass = Bank.glass(c, prominent: false, tint: Bank.ink, button: button) { button.configuration = glass }
    return button
}

// MARK: - Your account (hub)

/// The Diro account: balance, IBAN with Copy and Share, and the pages behind it.
final class AccountViewController: AccountScreen {
    private let holder: String

    init(holder: String?) {
        self.holder = holder ?? "Sandbox user"
        super.init(title: "Your account")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        // Hero: a soft blue panel with the balance and the IBAN.
        let kind = Bank.label("Diro current account", .semibold, 13, color: Bank.blue, style: .footnote)
        let balance = Bank.label("\(store.currency) \(store.amount(store.balance))", .heavy, 34, color: Bank.text, style: .largeTitle)
        balance.adjustsFontSizeToFitWidth = true
        let ibanTitle = Bank.label("IBAN", .semibold, 12, color: Bank.muted, style: .caption1)
        let iban = Bank.label(store.account.iban, .bold, 15, color: Bank.text)
        iban.adjustsFontSizeToFitWidth = true
        let copy = SmallButton("Copy IBAN") { [weak self] b in self?.copy(self?.store.account.iban ?? "", button: b) }
        let shareButton = SmallButton("Share details") { [weak self] b in
            guard let self = self else { return }
            self.share([AccountDetailsViewController.shareText(store: self.store, holder: self.holder)], from: b)
        }
        let hero = PanelView(Bank.vstack([
            kind, balance,
            Bank.vstack([ibanTitle, iban], spacing: 2),
            Bank.hstack([copy, shareButton, UIView()], spacing: 8),
        ], spacing: 12), padding: 20, color: Bank.blueSoft, radius: 20)

        let manage = SoftGroup([
            AccountRow(icon: "arrow.down.left", title: "Receive money", detail: "Your pay link and QR code") { [weak self] in
                self?.navigationController?.pushViewController(ReceiveViewController(), animated: true)
            },
            AccountRow(icon: "icon-list", title: "Account details", detail: "IBAN, account number and bank") { [weak self] in
                guard let self = self else { return }
                self.navigationController?.pushViewController(AccountDetailsViewController(holder: self.holder), animated: true)
            },
            AccountRow(icon: "icon-doc", title: "Statements", detail: "Monthly PDF statements and letters") { [weak self] in
                guard let self = self else { return }
                self.navigationController?.pushViewController(StatementsViewController(holder: self.holder), animated: true)
            },
            AccountRow(icon: "building.columns", title: "Linked bank accounts",
                       detail: "\(store.linkedAccounts.count) linked · to add money and withdraw") { [weak self] in
                self?.navigationController?.pushViewController(LinkedAccountsViewController(), animated: true)
            },
            AccountRow(icon: "icon-sandbox", title: "Limits", detail: "Card, cash, transfers and adding money") { [weak self] in
                self?.navigationController?.pushViewController(LimitsViewController(), animated: true)
            },
        ])
        let help = SoftGroup([
            AccountRow(icon: "icon-info", title: "Account agreement", detail: "Terms of the Diro account") { [weak self] in
                self?.notice("Account agreement", "The agreement comes from Diraco Pay and its partner bank when the account opens for real. In the sandbox there is no agreement.")
            },
            AccountRow(icon: "icon-close", title: "Close account", detail: "Move your money out first") { [weak self] in
                self?.notice("Close account", "Sandbox: there is nothing to close. Closing a real account will be done with Diraco Pay.")
            },
        ])

        add(hero, 16)
        add(SandboxBanner(), 28)
        add(caption("MANAGE"), 8)
        add(manage, 28)
        add(caption("HELP AND LEGAL"), 8)
        add(help, 0)
    }

    private func copy(_ text: String, button: UIButton) {
        UIPasteboard.general.string = text.replacingOccurrences(of: " ", with: "")
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let old = button.configuration?.attributedTitle
        button.configuration?.attributedTitle = AttributedString("Copied", attributes: AttributeContainer([.font: Bank.font(.semibold, 13, .footnote)]))
        UIAccessibility.post(notification: .announcement, argument: "Copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { button.configuration?.attributedTitle = old }
    }
}

// MARK: - Account details

/// Everything someone needs to pay into the account, each with Copy, and Share all.
final class AccountDetailsViewController: AccountScreen {
    private let holder: String

    init(holder: String) {
        self.holder = holder
        super.init(title: "Account details")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func shareText(store: WalletStore, holder: String) -> String {
        """
        \(holder)
        IBAN: \(store.account.iban)
        Account number: \(store.account.accountNumber)
        Bank: \(store.account.bank)
        (Diro sandbox: sample details, not a real account)
        """
    }

    override func render() {
        let a = store.account
        let opened = DateFormatter.localizedString(from: a.opened, dateStyle: .long, timeStyle: .none)
        let copyable: [(String, String)] = [("Account holder", holder), ("IBAN", a.iban), ("Account number", a.accountNumber)]
        let plain: [(String, String)] = [("BIC / SWIFT", a.bic), ("Bank", a.bank), ("Account type", a.type), ("Opened", opened)]

        let rows: [UIView] = copyable.map { pair -> UIView in
            let button = SmallButton("Copy") { [weak self] b in self?.copy(pair.1, title: pair.0, button: b) }
            button.accessibilityLabel = "Copy \(pair.0)"
            return AccountRow(icon: nil, title: pair.1, detail: pair.0, trailing: button)
        }
        let info: [UIView] = plain.map { AccountRow(icon: nil, title: $0.1, detail: $0.0) }

        let shareAll = BankButton("Share account details", icon: "arrow.up.right", size: 16)
        shareAll.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.share([Self.shareText(store: self.store, holder: self.holder)], from: shareAll)
        }, for: .touchUpInside)

        let note = Bank.label("Use these details to receive a salary or a bank transfer. Money sent here arrives in your Diro balance.",
                              .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
        add(SandboxBanner(), 20)
        add(caption("TO GET PAID"), 8)
        add(SoftGroup(rows), 12)
        add(note, 28)
        add(caption("ABOUT THE ACCOUNT"), 8)
        add(SoftGroup(info), 24)
        add(shareAll, 0)
    }

    private func copy(_ value: String, title: String, button: UIButton) {
        UIPasteboard.general.string = title == "Account holder" ? value : value.replacingOccurrences(of: " ", with: "")
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let old = button.configuration?.attributedTitle
        button.configuration?.attributedTitle = AttributedString("Copied", attributes: AttributeContainer([.font: Bank.font(.semibold, 13, .footnote)]))
        UIAccessibility.post(notification: .announcement, argument: "\(title) copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { button.configuration?.attributedTitle = old }
    }
}

// MARK: - Statements

/// A PDF statement for each of the last months, and a letter that confirms the account.
final class StatementsViewController: AccountScreen {
    private let holder: String

    init(holder: String) {
        self.holder = holder
        super.init(title: "Statements")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let calendar = Calendar.current
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: Date())) ?? Date()
        let months = (0..<6).compactMap { calendar.date(byAdding: .month, value: -$0, to: thisMonth) }
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"

        let rows: [UIView] = months.enumerated().map { item -> UIView in
            let i = item.offset
            let month = item.element
            let count = store.transactions(inMonthOf: month).count
            let detail = i == 0 ? "This month so far · \(count) transactions" : "\(count) transactions · PDF"
            var row: AccountRow!
            row = AccountRow(icon: "icon-doc", title: f.string(from: month), detail: detail) { [weak self] in
                self?.openStatement(for: month, from: row)
            }
            return row
        }
        var letterRow: AccountRow!
        letterRow = AccountRow(icon: "icon-check-circle", title: "Account confirmation letter",
                               detail: "Shows your name, IBAN and that the account is open") { [weak self] in
            self?.openLetter(from: letterRow)
        }

        add(SandboxBanner(), 20)
        add(caption("MONTHLY STATEMENTS"), 8)
        add(SoftGroup(rows), 28)
        add(caption("LETTERS"), 8)
        add(SoftGroup([letterRow]), 12)
        add(Bank.label("Statements are made on this phone from the sample transactions. Share them, save them to Files or print them.",
                       .regular, 13, color: Bank.muted, style: .footnote, lines: 0), 0)
    }

    private func openStatement(for month: Date, from source: UIView) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Diro-statement-\(f.string(from: month)).pdf")
        do {
            try StatementPDF.statement(store: store, holder: holder, month: month).write(to: url)
            share([url], from: source)
        } catch {
            notice("Statement", "The statement couldn't be made. Please try again.")
        }
    }

    private func openLetter(from source: UIView) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Diro-account-confirmation.pdf")
        do {
            try StatementPDF.letter(store: store, holder: holder).write(to: url)
            share([url], from: source)
        } catch {
            notice("Letter", "The letter couldn't be made. Please try again.")
        }
    }
}

/// Draws statements and letters as A4 PDFs, clearly marked as sandbox samples.
enum StatementPDF {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)   // A4 in points
    private static let margin: CGFloat = 48

    static func statement(store: WalletStore, holder: String, month: Date) -> Data {
        let items = store.transactions(inMonthOf: month).sorted { $0.date < $1.date }
        let monthName: String = {
            let f = DateFormatter(); f.dateFormat = "MMMM yyyy"; return f.string(from: month)
        }()
        let day = DateFormatter()
        day.dateFormat = "d MMM"
        let moneyIn = items.filter { $0.amount > 0 }.reduce(Decimal(0)) { $0 + $1.amount }
        let moneyOut = items.filter { $0.amount < 0 }.reduce(Decimal(0)) { $0 - $1.amount }

        return UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage()
            var y = header(title: "Account statement", subtitle: monthName, store: store, holder: holder)

            y = text("Money in  \(store.currency) \(store.amount(moneyIn))     Money out  \(store.currency) \(store.amount(moneyOut))",
                     at: y, font: Bank.font(.bold, 11), color: Bank.text) + 18

            // Table header
            let cols: [CGFloat] = [margin, margin + 70, page.width - margin - 120]
            let headFont = Bank.font(.semibold, 9)
            draw("DATE", x: cols[0], y: y, font: headFont, color: Bank.muted)
            draw("DESCRIPTION", x: cols[1], y: y, font: headFont, color: Bank.muted)
            draw("AMOUNT", x: cols[2], y: y, font: headFont, color: Bank.muted, width: 120, right: true)
            y += 20
            if items.isEmpty {
                y = text("No transactions this month.", at: y, font: Bank.font(.regular, 11), color: Bank.muted)
            }
            for t in items {
                if y > page.height - 90 { ctx.beginPage(); y = margin }
                let body = Bank.font(.regular, 10.5)
                draw(day.string(from: t.date), x: cols[0], y: y, font: body, color: Bank.text)
                draw("\(t.title) · \(t.detail)", x: cols[1], y: y, font: body, color: Bank.text, width: cols[2] - cols[1] - 12)
                draw(store.signed(t.amount), x: cols[2], y: y, font: Bank.font(.semibold, 10.5),
                     color: t.amount >= 0 ? Bank.green : Bank.text, width: 120, right: true)
                y += 22
            }
            footer()
        }
    }

    /// One transaction as a receipt: amount, who, when, how, the reference and the status.
    static func receipt(_ t: WalletStore.Transaction, store: WalletStore, holder: String, lines: [(String, String)]) -> Data {
        UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage()
            var y = header(title: "Receipt", subtitle: t.reference, store: store, holder: holder)
            y = text(store.signed(t.amount), at: y, font: Bank.font(.heavy, 26), color: t.amount >= 0 ? Bank.green : Bank.text) + 4
            y = text(t.title, at: y, font: Bank.font(.bold, 13), color: Bank.text) + 18
            for (title, value) in lines {
                draw(title, x: margin, y: y, font: Bank.font(.regular, 11), color: Bank.muted)
                draw(value, x: margin + 150, y: y, font: Bank.font(.semibold, 11), color: Bank.text, width: page.width - 2 * margin - 150)
                y += 22
            }
            footer()
        }
    }

    /// Proof of payment for a transfer: who, how much, which rail, the reference and SWIFT tracker (UETR), and every
    /// status the payment went through with its time.
    static func proof(_ p: PaymentEngine.Payment, store: WalletStore, holder: String, lines: [(String, String)]) -> Data {
        let when = DateFormatter()
        when.dateStyle = .medium
        when.timeStyle = .medium
        return UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage()
            var y = header(title: "Proof of payment", subtitle: p.reference, store: store, holder: holder)
            y = text("\(p.currency) \(store.amount(p.amount))", at: y, font: Bank.font(.heavy, 26), color: Bank.text) + 4
            y = text("To \(p.payee) · \(p.status.title)", at: y, font: Bank.font(.bold, 13), color: Bank.text) + 18
            for (title, value) in lines {
                draw(title, x: margin, y: y, font: Bank.font(.regular, 11), color: Bank.muted)
                draw(value, x: margin + 150, y: y, font: Bank.font(.semibold, 11), color: Bank.text, width: page.width - 2 * margin - 150)
                y += 22
            }
            y += 10
            y = text("STATUS HISTORY", at: y, font: Bank.font(.semibold, 9), color: Bank.muted) + 6
            for e in p.history.events {
                draw(when.string(from: e.at), x: margin, y: y, font: Bank.font(.regular, 10.5), color: Bank.muted)
                draw(e.note.map { "\(e.status.title) · \($0)" } ?? e.status.title, x: margin + 150, y: y,
                     font: Bank.font(.semibold, 10.5), color: Bank.text, width: page.width - 2 * margin - 150)
                y += 20
            }
            footer()
        }
    }

    static func letter(store: WalletStore, holder: String) -> Data {
        let today = DateFormatter.localizedString(from: Date(), dateStyle: .long, timeStyle: .none)
        let opened = DateFormatter.localizedString(from: store.account.opened, dateStyle: .long, timeStyle: .none)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage()
            var y = header(title: "Account confirmation", subtitle: today, store: store, holder: holder)
            let body = """
            To whom it may concern,

            This letter confirms that \(holder) holds a Diro current account in \(store.currency), opened on \(opened).

            IBAN: \(store.account.iban)
            Account number: \(store.account.accountNumber)
            Bank: \(store.account.bank)

            This is a sample letter made by the Diro app in sandbox mode. It is not issued by a bank and cannot be used as proof of an account.
            """
            y = text(body, at: y + 6, font: Bank.font(.regular, 11.5), color: Bank.text)
            _ = y
            footer()
        }
    }

    // MARK: Drawing

    /// Logo, title, the sandbox notice and the account lines; returns the y where content starts.
    private static func header(title: String, subtitle: String, store: WalletStore, holder: String) -> CGFloat {
        var y = margin
        if let logo = UIImage(named: "DiracoLogo") {
            let h: CGFloat = 28
            logo.draw(in: CGRect(x: margin, y: y, width: h * logo.size.width / max(logo.size.height, 1), height: h))
        }
        y += 48
        y = text(title, at: y, font: Bank.font(.heavy, 22), color: Bank.text) + 2
        y = text(subtitle, at: y, font: Bank.font(.regular, 12), color: Bank.muted) + 14

        let banner = CGRect(x: margin, y: y, width: page.width - 2 * margin, height: 26)
        Bank.amber.setFill()
        UIBezierPath(roundedRect: banner, cornerRadius: 6).fill()
        draw("SANDBOX · sample document, not issued by a bank. No money moved.", x: margin + 10, y: y + 7,
             font: Bank.font(.semibold, 9.5), color: Bank.amberText)
        y += 42

        y = text(holder, at: y, font: Bank.font(.bold, 12), color: Bank.text) + 2
        y = text("IBAN \(store.account.iban)   ·   \(store.account.type)", at: y, font: Bank.font(.regular, 10.5), color: Bank.muted) + 22
        return y
    }

    private static func footer() {
        draw("Diro · Arabic Diraco · Sandbox", x: margin, y: page.height - 40, font: Bank.font(.regular, 8.5), color: Bank.muted)
    }

    @discardableResult
    private static func text(_ s: String, at y: CGFloat, font: UIFont, color: UIColor) -> CGFloat {
        let width = page.width - 2 * margin
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let rect = (s as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
        (s as NSString).draw(with: CGRect(x: margin, y: y, width: width, height: ceil(rect.height)),
                             options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
        return y + ceil(rect.height)
    }

    private static func draw(_ s: String, x: CGFloat, y: CGFloat, font: UIFont, color: UIColor,
                             width: CGFloat = 400, right: Bool = false) {
        let p = NSMutableParagraphStyle()
        p.alignment = right ? .right : .left
        p.lineBreakMode = .byTruncatingTail
        (s as NSString).draw(in: CGRect(x: x, y: y, width: width, height: font.lineHeight + 2),
                             withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
    }
}

// MARK: - Linked bank accounts

/// Accounts at other banks, to add money from and withdraw to: make one the default, remove, or link a new one.
final class LinkedAccountsViewController: AccountScreen {
    init() { super.init(title: "Linked accounts") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let rows: [UIView] = store.linkedAccounts.map { account -> UIView in
            let tag: UIView? = account.isDefault ? TagLabel("Default") : nil
            var row: AccountRow!
            row = AccountRow(icon: "building.columns", title: account.name, detail: "\(account.bank) · •••• \(account.last4)",
                             trailing: tag) { [weak self] in self?.options(for: account, from: row) }
            return row
        }
        let link = BankButton("Link a bank account", icon: "plus", size: 16)
        link.addAction(UIAction { [weak self] _ in self?.linkNew() }, for: .touchUpInside)

        add(SandboxBanner(), 20)
        if rows.isEmpty {
            add(Bank.label("No bank accounts linked yet. Link one to add money and to withdraw.", .regular, 15, color: Bank.muted, lines: 0), 20)
        } else {
            add(caption("YOUR ACCOUNTS"), 8)
            add(SoftGroup(rows), 12)
            add(Bank.label("The default account is used for Add money and Withdraw.", .regular, 13, color: Bank.muted, style: .footnote, lines: 0), 24)
        }
        add(link, 0)
    }

    private func options(for account: WalletStore.LinkedAccount, from source: UIView) {
        let sheet = UIAlertController(title: "\(account.name) •••• \(account.last4)", message: account.bank, preferredStyle: .actionSheet)
        if !account.isDefault {
            sheet.addAction(UIAlertAction(title: "Make default", style: .default) { [weak self] _ in self?.store.makeDefault(account.id) })
        }
        sheet.addAction(UIAlertAction(title: "Remove", style: .destructive) { [weak self] _ in self?.store.unlinkAccount(account.id) })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = source
        sheet.popoverPresentationController?.sourceRect = source.bounds
        present(sheet, animated: true)
    }

    private func linkNew() {
        let alert = UIAlertController(title: "Link a bank account",
                                      message: "Name it and enter its IBAN. Only the last four digits are kept. Sandbox: no bank is contacted.",
                                      preferredStyle: .alert)
        alert.addTextField { f in
            f.placeholder = "Name, e.g. Salary account"
            f.autocapitalizationType = .sentences
        }
        alert.addTextField { f in
            f.placeholder = "IBAN"
            f.autocapitalizationType = .allCharacters
            f.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Link", style: .default) { [weak self, weak alert] _ in
            let name = (alert?.textFields?[0].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let iban = alert?.textFields?[1].text ?? ""
            guard ContactsViewController.isValid(name: name, iban: iban) else {
                self?.notice("Check the details", "Enter a name and an IBAN: two letters, then 13 to 32 letters or digits.")
                return
            }
            self?.store.linkAccount(name: name, iban: iban)
        })
        present(alert, animated: true)
    }
}

/// A small blue tag ("Default").
private final class TagLabel: UIView {
    init(_ text: String) {
        super.init(frame: .zero)
        backgroundColor = Bank.blueSoft
        layer.cornerRadius = 8
        let l = Bank.label(text, .semibold, 11, color: Bank.blue, style: .caption2)
        l.translatesAutoresizingMaskIntoConstraints = false
        addSubview(l)
        NSLayoutConstraint.activate([
            l.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            l.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            l.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            l.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

// MARK: - Limits

/// How much can be spent, withdrawn, sent and added, with how much is used, and Change.
final class LimitsViewController: AccountScreen {
    init() { super.init(title: "Limits") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        add(SandboxBanner(), 20)
        for limit in store.limits {
            add(card(for: limit), 12)
        }
        add(Bank.label("Lower limits take effect at once. In a real account, raising a limit may need a check by Diraco Pay.",
                       .regular, 13, color: Bank.muted, style: .footnote, lines: 0), 0)
    }

    private func card(for limit: WalletStore.Limit) -> UIView {
        let icon = UIImageView(image: Bank.symbol(limit.icon, 15))
        icon.tintColor = Bank.ink
        icon.contentMode = .center
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        let title = Bank.label(limit.title, .bold, 15, color: Bank.text)
        let change = SmallButton("Change") { [weak self] b in self?.change(limit, from: b) }
        change.accessibilityLabel = "Change \(limit.title) limit"

        let amount = Bank.label("\(store.currency) \(store.amount(limit.max))", .heavy, 22, color: Bank.text, style: .title2)
        let period = Bank.label(limit.period, .regular, 13, color: Bank.muted, style: .footnote)

        let track = UIView()
        track.backgroundColor = .white
        track.layer.cornerRadius = 3
        track.heightAnchor.constraint(equalToConstant: 6).isActive = true
        let fill = UIView()
        fill.backgroundColor = Bank.blue
        fill.layer.cornerRadius = 3
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)
        NSLayoutConstraint.activate([
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: CGFloat(max(limit.progress, 0.02))),
        ])
        let left = limit.max - limit.used
        let used = Bank.label("\(store.currency) \(store.amount(limit.used)) used · \(store.currency) \(store.amount(max(left, 0))) left",
                              .regular, 13, color: Bank.muted, style: .footnote)

        let stack = Bank.vstack([
            Bank.hstack([icon, title, UIView(), change], spacing: 10),
            Bank.hstack([amount, period], spacing: 6, alignment: .firstBaseline),
            track, used,
        ], spacing: 10)
        let panel = PanelView(stack, padding: 16, color: Bank.panel, radius: 16)
        panel.accessibilityElements = [title, amount, period, used, change]
        return panel
    }

    private func change(_ limit: WalletStore.Limit, from source: UIView) {
        let sheet = UIAlertController(title: limit.title, message: "Choose a limit \(limit.period).", preferredStyle: .actionSheet)
        for option in limit.options {
            let mark = option == limit.max ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: "\(store.currency) \(store.amount(option))\(mark)", style: .default) { [weak self] _ in
                self?.store.setLimit(limit.kind, to: option)
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = source
        sheet.popoverPresentationController?.sourceRect = source.bounds
        present(sheet, animated: true)
    }
}
