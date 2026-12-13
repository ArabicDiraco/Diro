import DiroBanking
import UIKit

// Currency exchange: a board of rates, the amount with every cost shown, a review screen with the rate held for
// 30 seconds, and a receipt. Rates and pricing come from Diraco Pay when connected (POST /quotes), otherwise from
// the sample rates in DiroBanking (`FX.quote`, tested): mid-market rate, 0.5% margin, a fee of 2 below 100.

/// Today's rates for the four currencies, each against the others. Tap a pair to exchange.
final class RatesViewController: AccountScreen {
    private var base: MoneyStore.Currency = .aed

    init() { super.init(title: "Exchange rates") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let money = MoneyStore.shared
        add(MoneyUI.picker("Show rates for", current: "1 \(base.rawValue) · \(base.name)",
                           options: MoneyStore.Currency.allCases.map { "1 \($0.rawValue) · \($0.name)" }) { [weak self] pick in
            guard let self = self, let c = MoneyStore.Currency(rawValue: String(pick.dropFirst(2).prefix(3))) else { return }
            self.base = c
            self.content.arrangedSubviews.forEach { $0.removeFromSuperview() }
            self.render()
        }, 16)
        add(caption("YOU GET FOR 1 \(base.rawValue)"), 8)
        let rows = MoneyStore.Currency.allCases.filter { $0 != base }.map { c -> UIView in
            let r = money.indicativeRate(sell: base, buy: c)
            let value = Bank.vstack([
                Bank.label("\(c.symbol) \(Self.rate(r.rate))", .bold, 15, color: Bank.text),
                Bank.label("mid \(Self.rate(r.mid))", .regular, 12, color: Bank.muted, style: .caption1),
            ], spacing: 2, alignment: .trailing)
            return AccountRow(icon: nil, title: "\(base.rawValue) → \(c.rawValue)", detail: c.name, trailing: value) { [weak self] in
                guard let self = self else { return }
                self.navigationController?.pushViewController(ExchangeViewController(sell: self.base, buy: c), animated: true)
            }
        }
        add(SoftGroup(rows), 16)
        add(MoneyUI.footnote("The rate you get includes our 0.5% margin; \"mid\" is the mid-market rate without it. Exchanges below 100 cost a fee of 2 in the currency you sell. Rates are held for 30 seconds when you exchange. \(BankingAPI.isConnected ? "Rates from Diraco Pay." : "Sample rates: AED is pegged to USD at 3.6725; the others are examples.")"), 0)
    }

    /// Four decimals for rates; six for small ones (AED → GBP 0.2153).
    static func rate(_ r: Decimal) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 4
        f.maximumFractionDigits = r < 1 ? 6 : 4
        return f.string(from: r as NSDecimalNumber) ?? "\(r)"
    }
}

/// Choose the pair and the amount; every cost is shown before you review: the rate, the mid-market rate, what the
/// margin costs, the fee and the total.
final class ExchangeViewController: AccountScreen {
    private var sell: MoneyStore.Currency
    private var buy: MoneyStore.Currency
    private let amountField: UITextField
    private let amountPanel: UIView
    private let breakdown = Bank.vstack([], spacing: 0)
    private let message = Bank.label("", .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
    private let review = BankButton("Review exchange", size: 16)
    private var quote: MoneyStore.Quote?
    private var pending: Task<Void, Never>?

    init(sell: MoneyStore.Currency = .aed, buy: MoneyStore.Currency? = nil) {
        let mine = MoneyStore.shared.accounts.map(\.currency)
        self.sell = sell
        self.buy = buy ?? mine.first { $0 != sell } ?? (sell == .aed ? .eur : .aed)
        let field = MoneyUI.field("0.00", keyboard: .decimalPad, label: "Amount to sell")
        amountField = field.0
        amountPanel = field.1
        super.init(title: "Exchange")
        amountField.font = Bank.font(.heavy, 28)
        amountField.addAction(UIAction { [weak self] _ in self?.requote() }, for: .editingChanged)
        review.addAction(UIAction { [weak self] _ in self?.openReview() }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Rates", style: .plain, target: self, action: #selector(showRates))
    }

    @objc private func showRates() {
        navigationController?.pushViewController(RatesViewController(), animated: true)
    }

    override func render() {
        let money = MoneyStore.shared
        let all = MoneyStore.Currency.allCases.map(\.rawValue)
        let sellAccount = money.accounts.first { $0.currency == sell }
        add(caption("YOU SELL"), 8)
        add(MoneyUI.picker("Sell", current: "\(sell.rawValue) · \(sell.name)", options: all) { [weak self] pick in
            guard let self = self, let c = MoneyStore.Currency(rawValue: String(pick.prefix(3))) else { return }
            if c == self.buy { self.buy = self.sell }
            self.sell = c
            self.redraw()
        }, 8)
        add(amountPanel, 6)
        add(MoneyUI.footnote(sellAccount.map { "Available: \(MoneyUI.money(money.balance($0), sell))" } ?? "You don't have a \(sell.rawValue) account yet."), 20)

        let swap = SmallButton("Swap") { [weak self] _ in
            guard let self = self else { return }
            (self.sell, self.buy) = (self.buy, self.sell)
            self.redraw()
        }
        add(Bank.hstack([caption("YOU GET"), UIView(), swap]), 8)
        add(MoneyUI.picker("Buy", current: "\(buy.rawValue) · \(buy.name)", options: all.filter { $0 != sell.rawValue }) { [weak self] pick in
            guard let self = self, let c = MoneyStore.Currency(rawValue: String(pick.prefix(3))) else { return }
            self.buy = c
            self.redraw()
        }, 16)
        add(breakdown, 8)
        add(message, 20)
        add(review, 12)
        if money.accounts.first(where: { $0.currency == buy }) == nil {
            add(MoneyUI.footnote("You'll need a \(buy.rawValue) account to receive it: Your accounts → Open an account."), 0)
        }
        show()
    }

    private func redraw() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
        requote()
    }

    /// Asks for a rate a moment after typing stops.
    private func requote() {
        pending?.cancel()
        guard let amount = MoneyUI.amount(amountField.text), sell != buy else {
            quote = nil
            message.text = "Enter an amount to see the rate and the costs."
            show()
            return
        }
        let (s, b) = (sell, buy)
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            do {
                let q = try await MoneyStore.shared.quote(sell: s, buy: b, amount: amount)
                await MainActor.run {
                    self?.quote = q
                    self?.message.text = nil
                    self?.show()
                }
            } catch {
                await MainActor.run {
                    self?.quote = nil
                    self?.message.text = ErrorText.message(for: error)
                    self?.show()
                }
            }
        }
    }

    private func show() {
        breakdown.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let q = quote else {
            review.isEnabled = false
            return
        }
        breakdown.addArrangedSubview(ExchangeSummary.view(q, wallet: store))
        let money = MoneyStore.shared
        let enough = money.accounts.first { $0.currency == q.sell }.map { money.balance($0) >= q.total } ?? false
        let hasTarget = money.accounts.contains { $0.currency == q.buy }
        review.isEnabled = enough && hasTarget
        if !enough { message.text = "That's more than you have in \(q.sell.rawValue), the fee included." }
    }

    private func openReview() {
        guard let q = quote else { return }
        view.endEditing(true)
        navigationController?.pushViewController(ExchangeReviewViewController(q), animated: true)
    }
}

/// The breakdown used on the amount screen, the review and the receipt.
enum ExchangeSummary {
    static func lines(_ q: MoneyStore.Quote, wallet: WalletStore) -> [(String, String)] {
        [
            ("You get", MoneyUI.money(q.buyAmount, q.buy)),
            ("Our rate", "1 \(q.sell.rawValue) = \(RatesViewController.rate(q.rate)) \(q.buy.rawValue)"),
            ("Mid-market rate", "1 \(q.sell.rawValue) = \(RatesViewController.rate(q.midRate)) \(q.buy.rawValue)"),
            ("Margin in the rate", "\(MoneyUI.money(q.spreadCost, q.buy)) (0.5%)"),
            ("Fee", q.fee == 0 ? "Free" : MoneyUI.money(q.fee, q.sell)),
            ("You pay", MoneyUI.money(q.total, q.sell)),
        ]
    }

    static func view(_ q: MoneyStore.Quote, wallet: WalletStore) -> UIView {
        SoftGroup(lines(q, wallet: wallet).map { line -> UIView in
            let strong = line.0 == "You get" || line.0 == "You pay"
            let value = Bank.label(line.1, strong ? .heavy : .semibold, strong ? 16 : 14, color: Bank.text, lines: 2)
            return AccountRow(icon: nil, title: line.0, trailing: value, chevron: false)
        })
    }
}

/// Check everything once more; the rate is held for 30 seconds. When it runs out, get a new one with one tap.
final class ExchangeReviewViewController: AccountScreen {
    private var quote: MoneyStore.Quote
    private var timer: Timer?
    private let countdown = Bank.label("", .semibold, 13, color: Bank.blue, style: .footnote)
    private let confirmButton = BankButton("Exchange now", size: 16)
    /// One key for this review: tapping twice, or retrying, exchanges once.
    private var key = UUID()
    private var busy = false

    init(_ quote: MoneyStore.Quote) {
        self.quote = quote
        super.init(title: "Review")
        navigationItem.largeTitleDisplayMode = .never
        confirmButton.addAction(UIAction { [weak self] _ in self?.tapped() }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        timer?.invalidate()
    }

    override func render() {
        let q = quote
        let hero = Bank.vstack([
            Bank.label("You sell", .semibold, 13, color: Bank.muted, style: .footnote),
            Bank.label(MoneyUI.money(q.total, q.sell), .heavy, 28, color: Bank.text, style: .title1),
            Bank.label("You get", .semibold, 13, color: Bank.muted, style: .footnote),
            Bank.label(MoneyUI.money(q.buyAmount, q.buy), .heavy, 28, color: Bank.green, style: .title1),
        ], spacing: 4)
        add(PanelView(hero, padding: 20, color: Bank.panel, radius: 20), 12)
        add(countdown, 16)
        add(ExchangeSummary.view(q, wallet: store), 16)
        let money = MoneyStore.shared
        let rows = [q.sell, q.buy].compactMap { c in money.accounts.first { $0.currency == c } }.map { a -> UIView in
            AccountRow(icon: nil, title: a.currency == q.sell ? "From" : "To", detail: a.name,
                       trailing: Bank.label(IBAN.masked(a.iban), .semibold, 13, color: Bank.muted), chevron: false)
        }
        add(SoftGroup(rows), 24)
        add(confirmButton, 12)
        add(MoneyUI.footnote("Between your own accounts, booked at once. \(MoneyUI.sandboxNote)"), 0)
        tick()
    }

    private func tick() {
        let left = quote.secondsLeft
        if left > 0 {
            countdown.text = "Rate held for \(left) s"
            countdown.textColor = left <= 5 ? Bank.amberText : Bank.blue
            confirmButton.configuration?.attributedTitle = AttributedString("Exchange now", attributes: AttributeContainer([.font: Bank.font(.bold, 16, .headline)]))
        } else {
            countdown.text = "The rate has expired"
            countdown.textColor = Bank.amberText
            confirmButton.configuration?.attributedTitle = AttributedString("Get a new rate", attributes: AttributeContainer([.font: Bank.font(.bold, 16, .headline)]))
        }
        confirmButton.isEnabled = !busy
    }

    private func tapped() {
        guard !busy else { return }
        if quote.isExpired { refreshQuote() } else { exchange() }
    }

    private func refreshQuote() {
        busy = true
        tick()
        let q = quote
        Task { [weak self] in
            do {
                let fresh = try await MoneyStore.shared.quote(sell: q.sell, buy: q.buy, amount: q.sellAmount)
                await MainActor.run {
                    guard let self = self else { return }
                    self.busy = false
                    self.quote = fresh
                    self.key = UUID()
                    self.content.arrangedSubviews.forEach { $0.removeFromSuperview() }
                    self.render()
                }
            } catch {
                await MainActor.run {
                    guard let self = self else { return }
                    self.busy = false
                    self.tick()
                    MoneyUI.errorAlert(error, on: self)
                }
            }
        }
    }

    private func exchange() {
        let q = quote
        let k = key
        MoneyUI.confirm("Exchange \(MoneyUI.money(q.total, q.sell))", on: self) { [weak self] in
            guard let self = self else { return }
            self.busy = true
            self.tick()
            Task {
                do {
                    try await MoneyStore.shared.exchange(q, key: k)
                    await MainActor.run {
                        self.busy = false
                        self.timer?.invalidate()
                        self.navigationController?.pushViewController(ExchangeDoneViewController(q), animated: true)
                    }
                } catch {
                    await MainActor.run {
                        self.busy = false
                        self.tick()
                        MoneyUI.errorAlert(error, on: self)
                    }
                }
            }
        }
    }
}

/// The receipt: what you sold and got, at which rate, with the reference.
final class ExchangeDoneViewController: AccountScreen {
    private let quote: MoneyStore.Quote

    init(_ quote: MoneyStore.Quote) {
        self.quote = quote
        super.init(title: "Exchanged")
        navigationItem.hidesBackButton = true
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let q = quote
        let tick = UIImageView(image: Bank.symbol("checkmark.circle.fill", 44))
        tick.tintColor = Bank.green
        tick.contentMode = .scaleAspectFit
        let hero = Bank.vstack([
            tick,
            Bank.label("Exchanged", .heavy, 26, color: Bank.text, style: .title1),
            Bank.label("\(MoneyUI.money(q.total, q.sell)) → \(MoneyUI.money(q.buyAmount, q.buy))", .bold, 16, color: Bank.text, lines: 0),
        ], spacing: 8, alignment: .center)
        add(PanelView(hero, padding: 24, color: Bank.greenSoft, radius: 20), 20)
        var lines = ExchangeSummary.lines(q, wallet: store)
        let payment = PaymentEngine.shared.payment(forKey: q.id)
        if let p = payment { lines.append(("Reference", p.reference)) }
        lines.append(("When", DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short)))
        add(SoftGroup(lines.map { line -> UIView in
            AccountRow(icon: nil, title: line.0, trailing: Bank.label(line.1, .semibold, 14, color: Bank.text, lines: 2), chevron: false)
        }), 24)
        if let p = payment {
            let receipt = BankButton("Receipt (PDF)", icon: "arrow.down.doc", style: .outline, size: 15)
            receipt.addAction(UIAction { [weak self] _ in
                self?.navigationController?.pushViewController(TransferStatusViewController(p.id), animated: true)
            }, for: .touchUpInside)
            add(receipt, 10)
        }
        let done = BankButton("Done", size: 16)
        done.addAction(UIAction { [weak self] _ in self?.finish() }, for: .touchUpInside)
        add(done, 12)
        add(MoneyUI.footnote(MoneyUI.sandboxNote), 0)
    }

    /// Back to where the exchange started (before the amount screen).
    private func finish() {
        guard let nav = navigationController else { return }
        if let start = nav.viewControllers.lastIndex(where: { $0 is ExchangeViewController }), start > 0 {
            nav.popToViewController(nav.viewControllers[start - 1], animated: true)
        } else {
            nav.popToRootViewController(animated: true)
        }
    }
}
