import UIKit

/// Your accounts in AED, EUR, USD and GBP, the total in dirhams, Exchange, and Open an account.
final class CurrencyAccountsViewController: AccountScreen {
    private let money = MoneyStore.shared

    init() { super.init(title: "Your accounts") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { await money.refresh() }
    }

    override func render() {
        let total = Bank.label("\(store.currency) \(store.amount(MoneyStore.round(money.totalInAED, 2)))", .heavy, 32, color: Bank.text, style: .largeTitle)
        total.adjustsFontSizeToFitWidth = true
        let hero = Bank.vstack([
            Bank.label("All accounts together", .semibold, 13, color: Bank.blue, style: .footnote),
            total,
            Bank.label("In dirhams at today's sample rate", .regular, 13, color: Bank.muted, style: .footnote),
        ], spacing: 6)
        add(PanelView(hero, padding: 20, color: Bank.blueSoft, radius: 20), 12)

        let exchange = BankButton("Exchange", icon: "chevron.up.chevron.down", size: 15)
        exchange.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(ExchangeViewController(), animated: true)
        }, for: .touchUpInside)
        let abroad = BankButton("Send abroad", icon: "paperplane", style: .outline, size: 15)
        abroad.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(BeneficiariesViewController(), animated: true)
        }, for: .touchUpInside)
        let buttons = Bank.hstack([exchange, abroad], spacing: 10, alignment: .fill)
        buttons.distribution = .fillEqually
        add(buttons, 24)

        add(caption("ACCOUNTS"), 8)
        add(SoftGroup(money.accounts.map { a -> UIView in
            let amount = Bank.label(MoneyUI.money(money.balance(a), a.currency), .bold, 15, color: Bank.text)
            return AccountRow(icon: nil, title: a.name, detail: "\(a.currency.rawValue) · \(a.currency.name)", trailing: amount) { [weak self] in
                self?.navigationController?.pushViewController(CurrencyAccountViewController(a.id), animated: true)
            }
        }), 20)

        if !money.canOpen.isEmpty {
            add(caption("OPEN AN ACCOUNT"), 8)
            add(SoftGroup(money.canOpen.map { c -> UIView in
                AccountRow(icon: "plus", title: "\(c.name) account", detail: "\(c.rawValue) · own IBAN · no monthly fee") { [weak self] in
                    self?.open(c)
                }
            }), 12)
            add(MoneyUI.footnote(money.isVerified
                ? "Opens at once. Receive, hold and send \(money.canOpen.map(\.rawValue).joined(separator: ", "))."
                : "Accounts in other currencies need a verified identity (Profile → Identity verification)."), 16)
        }
        add(MoneyUI.footnote("\(MoneyUI.sandboxNote) Sample exchange rates."), 0)
    }

    private func open(_ c: MoneyStore.Currency) {
        Task { [weak self] in
            do { try await MoneyStore.shared.openAccount(c) } catch {
                await MainActor.run {
                    guard let self = self else { return }
                    if case MoneyStore.MoneyError.needsVerification = error {
                        self.askToVerify()
                    } else {
                        MoneyUI.errorAlert(error, on: self)
                    }
                }
            }
        }
    }

    private func askToVerify() {
        let a = UIAlertController(title: "Verify your identity first",
                                  message: "UAE rules ask us to know who you are before you hold other currencies or send money abroad.",
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Not now", style: .cancel))
        a.addAction(UIAlertAction(title: "Verify now", style: .default) { [weak self] _ in
            self?.navigationController?.pushViewController(VerificationViewController(), animated: true)
        })
        present(a, animated: true)
    }
}

/// One currency account: balance, IBAN with Copy, Exchange, and its history.
final class CurrencyAccountViewController: AccountScreen {
    private let id: UUID

    init(_ id: UUID) {
        self.id = id
        super.init(title: "Account")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let money = MoneyStore.shared
        guard let a = money.accounts.first(where: { $0.id == id }) else { return }
        title = a.currency.name
        let iban = a.iban.uppercased()
        let grouped = stride(from: 0, to: iban.count, by: 4).map { i -> String in
            let start = iban.index(iban.startIndex, offsetBy: i)
            return String(iban[start..<(iban.index(start, offsetBy: 4, limitedBy: iban.endIndex) ?? iban.endIndex)])
        }.joined(separator: " ")
        let copy = SmallButton("Copy IBAN") { b in
            UIPasteboard.general.string = iban
            b.configuration?.title = "Copied"
        }
        let hero = Bank.vstack([
            Bank.label(a.name, .semibold, 13, color: Bank.blue, style: .footnote),
            Bank.label(MoneyUI.money(money.balance(a), a.currency), .heavy, 34, color: Bank.text, style: .largeTitle),
            Bank.label("IBAN", .semibold, 12, color: Bank.muted, style: .caption1),
            Bank.label(grouped, .bold, 15, color: Bank.text, lines: 0),
            Bank.hstack([copy, UIView()]),
        ], spacing: 6)
        add(PanelView(hero, padding: 20, color: Bank.blueSoft, radius: 20), 16)

        let exchange = BankButton("Exchange", icon: "chevron.up.chevron.down", size: 15)
        exchange.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(ExchangeViewController(sell: a.currency), animated: true)
        }, for: .touchUpInside)
        add(exchange, 24)

        add(caption("HISTORY"), 8)
        if a.currency == .aed {
            add(SoftGroup([AccountRow(icon: "icon-list", title: "See Activity", detail: "Your AED payments are in Activity") { [weak self] in
                self?.tabBarController?.selectedIndex = 2
            }]), 0)
        } else if let lines = money.lines[a.id], !lines.isEmpty {
            add(SoftGroup(lines.map { l -> UIView in
                let amount = Bank.label("\(l.amount < 0 ? "−" : "+") \(MoneyUI.money(abs(l.amount), a.currency))", .bold, 15,
                                        color: l.amount < 0 ? Bank.text : Bank.green)
                return AccountRow(icon: nil, title: l.title,
                                  detail: DateFormatter.localizedString(from: l.date, dateStyle: .medium, timeStyle: .short),
                                  trailing: amount, chevron: false)
            }), 0)
        } else {
            add(PanelView(Bank.label("Nothing yet. Exchange money into this account, or share the IBAN to get paid in \(a.currency.rawValue).",
                                     .regular, 14, color: Bank.muted, lines: 0), padding: 16, color: Bank.panel, radius: 16), 0)
        }
    }
}

/// Sell one currency, buy another: the rate is held for 30 seconds, then refreshed.
final class ExchangeViewController: AccountScreen, UITextFieldDelegate {
    private var sell: MoneyStore.Currency
    private var buy: MoneyStore.Currency
    private let amountField: UITextField
    private let amountPanel: UIView
    private var quote: MoneyStore.Quote?
    private var timer: Timer?
    /// One key per screen: tapping Exchange twice exchanges once.
    private let key = UUID()
    private let result = Bank.label("", .heavy, 28, color: Bank.text, style: .title1)
    private let rateLine = Bank.label("", .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
    private let confirm = BankButton("Exchange", size: 16)

    init(sell: MoneyStore.Currency = .aed) {
        let accounts = MoneyStore.shared.accounts.map(\.currency)
        self.sell = sell
        buy = accounts.first { $0 != sell } ?? (sell == .aed ? .eur : .aed)
        let field = MoneyUI.field("0.00", keyboard: .decimalPad, label: "Amount to sell")
        amountField = field.0
        amountPanel = field.1
        super.init(title: "Exchange")
        amountField.font = Bank.font(.heavy, 28)
        amountField.addAction(UIAction { [weak self] _ in self?.requote() }, for: .editingChanged)
        confirm.addAction(UIAction { [weak self] _ in self?.exchange() }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        timer?.invalidate()
    }

    override func render() {
        let money = MoneyStore.shared
        let mine = money.accounts.map { $0.currency.rawValue }
        let sellAccount = money.accounts.first { $0.currency == sell }
        add(caption("YOU SELL"), 8)
        add(MoneyUI.picker("Sell", current: sell.rawValue, options: mine) { [weak self] pick in
            guard let self = self, let c = MoneyStore.Currency(rawValue: pick) else { return }
            if c == self.buy { self.buy = self.sell }
            self.sell = c
            self.redraw()
        }, 8)
        add(amountPanel, 6)
        add(MoneyUI.footnote("Available: \(sellAccount.map { MoneyUI.money(money.balance($0), sell) } ?? "–")"), 20)

        add(caption("YOU GET"), 8)
        add(MoneyUI.picker("Buy", current: buy.rawValue, options: mine.filter { $0 != sell.rawValue }) { [weak self] pick in
            guard let self = self, let c = MoneyStore.Currency(rawValue: pick) else { return }
            self.buy = c
            self.redraw()
        }, 8)
        add(PanelView(result, padding: 14, color: Bank.panel, radius: 12), 8)
        add(rateLine, 24)
        add(confirm, 12)
        add(MoneyUI.footnote("No fee; the rate includes a 0.5% margin. \(MoneyUI.sandboxNote)"), 0)
        if mine.count < 2 {
            add(MoneyUI.footnote("Open an account in another currency first (Your accounts)."), 0)
        }
        showQuote()
    }

    private func redraw() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
        requote()
    }

    private func requote() {
        timer?.invalidate()
        guard let amount = MoneyUI.amount(amountField.text), sell != buy else {
            quote = nil
            showQuote()
            return
        }
        let (s, b) = (sell, buy)
        Task { [weak self] in
            let q = try? await MoneyStore.shared.quote(sell: s, buy: b, amount: amount)
            await MainActor.run {
                guard let self = self else { return }
                self.quote = q
                self.showQuote()
                // A new rate when this one runs out.
                self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    guard let self = self, let q = self.quote else { return }
                    if q.isExpired { self.requote() } else { self.showQuote() }
                }
            }
        }
    }

    private func showQuote() {
        guard let q = quote else {
            result.text = "\(buy.rawValue) 0.00"
            rateLine.text = "Enter an amount to see the rate."
            confirm.isEnabled = false
            return
        }
        result.text = MoneyUI.money(q.buyAmount, q.buy)
        let seconds = max(0, Int(q.expires.timeIntervalSinceNow.rounded()))
        rateLine.text = "1 \(q.sell.rawValue) = \(q.rate) \(q.buy.rawValue) · rate held for \(seconds) s"
        confirm.isEnabled = true
    }

    private func exchange() {
        guard let q = quote else { return }
        view.endEditing(true)
        MoneyUI.confirm("Confirm the exchange") { [weak self] in
            guard let self = self else { return }
            Task {
                do {
                    try await MoneyStore.shared.exchange(q, key: self.key)
                    await MainActor.run {
                        let a = UIAlertController(title: "Exchanged",
                                                  message: "\(MoneyUI.money(q.sellAmount, q.sell)) became \(MoneyUI.money(q.buyAmount, q.buy)).",
                                                  preferredStyle: .alert)
                        a.addAction(UIAlertAction(title: "Done", style: .default) { _ in self.navigationController?.popViewController(animated: true) })
                        self.present(a, animated: true)
                    }
                } catch {
                    await MainActor.run {
                        MoneyUI.errorAlert(error, on: self)
                        self.requote()
                    }
                }
            }
        }
    }
}
