import DiroBanking
import UIKit

// Financial overview: money in, money out and what's left per month, six months of cashflow, spending per category,
// and monthly budgets that warn at 80% and 100%. The sums come from DiroBanking (`Cashflow`, `Budget`, tested).
// Exchanges between your own accounts don't count as income or spending.

/// Monthly limits per spending category, kept on this phone.
final class BudgetStore {
    static let shared = BudgetStore()
    static let didChange = Notification.Name("BudgetStoreDidChange")
    private let defaults = UserDefaults.standard
    private let key = "diro.budgets"
    private let warnedKey = "diro.budgets.warned"

    private(set) var budgets: [Budget]

    private init() {
        budgets = (defaults.data(forKey: key)).flatMap { try? JSONDecoder().decode([Budget].self, from: $0) } ?? [
            Budget(category: WalletStore.Category.dining.rawValue, limit: 600),
            Budget(category: WalletStore.Category.groceries.rawValue, limit: 1_200),
        ]
    }

    func budget(for c: WalletStore.Category) -> Budget? { budgets.first { $0.category == c.rawValue } }

    func set(_ c: WalletStore.Category, limit: Decimal?) {
        budgets.removeAll { $0.category == c.rawValue }
        if let limit = limit, limit > 0 { budgets.append(Budget(category: c.rawValue, limit: limit)) }
        budgets.sort { $0.category < $1.category }
        if let data = try? JSONEncoder().encode(budgets) { defaults.set(data, forKey: key) }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// One notification per category, month and level (80%, then over), never repeated.
    func warnIfNeeded(spending: [String: Decimal], month: Date) {
        guard Calendar.current.isDate(month, equalTo: Date(), toGranularity: .month) else { return }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM"
        var warned = Set(defaults.stringArray(forKey: warnedKey) ?? [])
        let wallet = WalletStore.shared
        for b in budgets {
            let spent = spending[b.category] ?? 0
            let state = b.state(spent: spent)
            guard state != .fine else { continue }
            let id = "\(stamp.string(from: month)).\(b.category).\(state == .over ? "over" : "near")"
            guard !warned.contains(id) else { continue }
            warned.insert(id)
            if state == .over {
                ProfileStore.shared.add(.reminder, "\(b.category): over budget",
                                        "You've spent \(wallet.currency) \(wallet.amount(spent)) of \(wallet.currency) \(wallet.amount(b.limit)) this month.")
            } else {
                ProfileStore.shared.add(.reminder, "\(b.category): 80% of your budget",
                                        "\(wallet.currency) \(wallet.amount(b.left(spent: spent))) left for this month.")
            }
        }
        defaults.set(Array(warned), forKey: warnedKey)
    }
}

final class FinancialOverviewViewController: AccountScreen {
    private var month = Cashflow.startOfMonth(Date())

    init() { super.init(title: "Overview") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(budgetsChanged), name: BudgetStore.didChange, object: nil)
    }

    @objc private func budgetsChanged() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    /// Every booked payment as a cash entry; exchanges are moves between your own accounts.
    private var entries: [CashEntry] {
        store.transactions.map { t in
            CashEntry(date: t.date, amount: t.amount, category: t.spendingCategory.rawValue, isInternal: t.spendingCategory == .exchange)
        }
    }

    override func render() {
        let all = entries
        let series = Cashflow.series(of: all, months: 6, until: Date())
        let summary = Cashflow.summary(of: all, month: month)
        let currency = store.currency
        let isThisMonth = Calendar.current.isDate(month, equalTo: Date(), toGranularity: .month)

        // Month switcher
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        let back = SmallButton("‹") { [weak self] _ in self?.move(-1) }
        back.accessibilityLabel = "Previous month"
        let next = SmallButton("›") { [weak self] _ in self?.move(1) }
        next.accessibilityLabel = "Next month"
        next.isEnabled = !isThisMonth
        let name = Bank.label(f.string(from: month), .bold, 17, color: Bank.text, style: .headline)
        name.textAlignment = .center
        add(Bank.hstack([back, name, next], spacing: 8), 16)

        // In, out, left over
        let tiles = Bank.hstack([
            tile("Money in", "\(currency) \(store.amount(summary.income))"),
            tile("Money out", "\(currency) \(store.amount(summary.spending))"),
            tile("Left over", "\(summary.net < 0 ? "−" : "")\(currency) \(store.amount(abs(summary.net)))"),
        ], spacing: 8, alignment: .fill)
        tiles.distribution = .fillEqually
        add(tiles, 10)
        let average = Cashflow.averageSpending(series)
        if average > 0, summary.spending > 0 {
            let diff = NSDecimalNumber(decimal: (summary.spending - average) / average * 100).doubleValue
            let percent = Int(abs(diff).rounded()), avg = store.amount(average)
            let text = abs(diff) < 5 ? "Spending is about the same as your 6-month average of \(currency) \(avg)."
                : diff < 0 ? "Spending is \(percent)% below your 6-month average of \(currency) \(avg)."
                : "Spending is \(percent)% above your 6-month average of \(currency) \(avg)."
            add(MoneyUI.footnote(text), 24)
        } else {
            add(UIView(), 24)
        }

        // Cashflow, six months
        add(caption("CASHFLOW · 6 MONTHS"), 8)
        let chart = CashflowChart(series, selected: month, currency: currency, wallet: store) { [weak self] picked in
            self?.month = picked
            self?.redraw()
        }
        add(PanelView(chart, padding: 16, color: Bank.panel, radius: 16), 24)

        // Categories
        add(caption("SPENDING BY CATEGORY"), 8)
        if summary.byCategory.isEmpty {
            add(EmptyStateView(icon: "chart.bar", title: "Nothing spent", message: "No payments out in \(f.string(from: month))."), 24)
        } else {
            let top = summary.byCategory.first?.amount ?? 1
            add(SoftGroup(summary.byCategory.map { c -> UIView in
                let cat = WalletStore.Category(rawValue: c.category) ?? .shopping
                let share = summary.spending > 0 ? NSDecimalNumber(decimal: c.amount / summary.spending * 100).doubleValue : 0
                return CategoryLine(cat, amount: "\(currency) \(store.amount(c.amount))",
                                    detail: "\(c.count) payment\(c.count == 1 ? "" : "s") · \(Int(share.rounded()))%",
                                    fraction: CGFloat(NSDecimalNumber(decimal: c.amount / top).doubleValue), color: Bank.blue) { [weak self] in
                    guard let self = self else { return }
                    self.navigationController?.pushViewController(CategoryPaymentsViewController(cat, month: self.month), animated: true)
                }
            }), 24)
        }

        // Budgets
        let budgets = BudgetStore.shared
        let spentBy = Dictionary(uniqueKeysWithValues: summary.byCategory.map { ($0.category, $0.amount) })
        budgets.warnIfNeeded(spending: spentBy, month: month)
        add(caption("BUDGETS · \(f.string(from: month).uppercased())"), 8)
        if budgets.budgets.isEmpty {
            add(EmptyStateView(icon: "target", title: "No budgets yet",
                               message: "Set a monthly limit for a category. We'll tell you at 80% and when you go over."), 12)
        } else {
            add(SoftGroup(budgets.budgets.map { b -> UIView in
                let spent = spentBy[b.category] ?? 0
                let state = b.state(spent: spent)
                let color: UIColor = state == .over ? Bank.red : (state == .nearLimit ? Bank.amberText : Bank.blue)
                let left = b.left(spent: spent)
                var detail = left >= 0 ? "\(currency) \(store.amount(left)) left of \(store.amount(b.limit))"
                                       : "\(currency) \(store.amount(-left)) over \(store.amount(b.limit))"
                if isThisMonth, state != .over {
                    let projected = Budget.projected(spent: spent, on: Date())
                    if projected > b.limit { detail += " · on pace for \(store.amount(projected))" }
                }
                let cat = WalletStore.Category(rawValue: b.category) ?? .shopping
                return CategoryLine(cat, amount: "\(currency) \(store.amount(spent))", detail: detail,
                                    fraction: CGFloat(b.fraction(spent: spent)), color: color) { [weak self] in
                    self?.editBudget(cat)
                }
            }), 12)
        }
        let set = BankButton("Set a budget", icon: "plus", style: .outline, size: 15)
        set.addAction(UIAction { [weak self] _ in self?.chooseCategory() }, for: .touchUpInside)
        add(set, 16)
        add(MoneyUI.footnote("Exchanges between your own accounts aren't counted. Budgets are kept on this phone. \(MoneyUI.sandboxNote)"), 0)
    }

    private func tile(_ title: String, _ value: String) -> UIView {
        let v = Bank.label(value, .heavy, 16, color: Bank.text, lines: 1)
        v.adjustsFontSizeToFitWidth = true
        v.minimumScaleFactor = 0.6
        let stack = Bank.vstack([Bank.label(title, .semibold, 12, color: Bank.muted, style: .caption1), v], spacing: 4)
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = "\(title): \(value)"
        return PanelView(stack, padding: 12, color: Bank.panel, radius: 14)
    }

    private func move(_ months: Int) {
        guard let m = Calendar.current.date(byAdding: .month, value: months, to: month), m <= Date() else { return }
        month = Cashflow.startOfMonth(m)
        redraw()
    }

    private func redraw() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    private func chooseCategory() {
        let sheet = UIAlertController(title: "Budget for", message: nil, preferredStyle: .actionSheet)
        for c in WalletStore.Category.allCases where c.isSpending {
            sheet.addAction(UIAlertAction(title: c.rawValue, style: .default) { [weak self] _ in self?.editBudget(c) })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        present(sheet, animated: true)
    }

    private func editBudget(_ c: WalletStore.Category) {
        let current = BudgetStore.shared.budget(for: c)
        let a = UIAlertController(title: "\(c.rawValue) budget", message: "A monthly limit in \(store.currency).", preferredStyle: .alert)
        a.addTextField { t in
            t.keyboardType = .decimalPad
            t.placeholder = "0.00"
            t.text = current.map { self.store.plainAmount($0.limit) }
        }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if current != nil {
            a.addAction(UIAlertAction(title: "Remove", style: .destructive) { _ in BudgetStore.shared.set(c, limit: nil) })
        }
        a.addAction(UIAlertAction(title: "Save", style: .default) { [weak a] _ in
            guard let value = Amounts.parse(a?.textFields?.first?.text?.replacingOccurrences(of: ",", with: ".")) else { return }
            BudgetStore.shared.set(c, limit: value)
        })
        present(a, animated: true)
    }
}

/// A category: icon, name, amount, a line under it, and a bar showing its size (one hue; amber or red for budgets).
private final class CategoryLine: UIControl {
    private let onTap: () -> Void

    init(_ c: WalletStore.Category, amount: String, detail: String, fraction: CGFloat, color: UIColor, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        let icon = UIImageView(image: UIImage(named: c.icon)?.withRenderingMode(.alwaysTemplate) ?? Bank.symbol(c.icon, 15))
        icon.tintColor = Bank.text
        icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 20).isActive = true
        let top = Bank.hstack([icon, Bank.label(c.rawValue, .bold, 15, color: Bank.text), UIView(),
                               Bank.label(amount, .bold, 15, color: Bank.text)], spacing: 10)
        let track = UIView()
        track.backgroundColor = Bank.page
        track.layer.cornerRadius = 3
        track.heightAnchor.constraint(equalToConstant: 6).isActive = true
        let bar = UIView()
        bar.backgroundColor = color
        bar.layer.cornerRadius = 3
        bar.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            bar.topAnchor.constraint(equalTo: track.topAnchor),
            bar.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            bar.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: max(0.02, min(1, fraction))),
        ])
        let stack = Bank.vstack([top, track, Bank.label(detail, .regular, 13, color: color == Bank.blue ? Bank.muted : color, style: .footnote, lines: 0)], spacing: 8)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(c.rawValue), \(amount), \(detail)"
        addAction(UIAction { [weak self] _ in self?.onTap() }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Money in and money out per month, side by side, with a legend. Tap a month to see it. The selected month carries
/// its two values; the others are lighter. Brand blue for money in, orange for money out (validated for colour-blind
/// readers); values are written out, so colour is never the only cue.
final class CashflowChart: UIView {
    static let inColor = Bank.blue
    static let outColor = UIColor(hex: 0xF47230)

    private let months: [MonthSummary]
    private let selected: Date
    private let onPick: (Date) -> Void
    private let plot = UIView()
    private let chartHeight: CGFloat = 140

    init(_ months: [MonthSummary], selected: Date, currency: String, wallet: WalletStore, onPick: @escaping (Date) -> Void) {
        self.months = months
        self.selected = selected
        self.onPick = onPick
        super.init(frame: .zero)
        let legend = Bank.hstack([swatch(Self.inColor), Bank.label("Money in", .semibold, 12, color: Bank.text, style: .caption1),
                                  swatch(Self.outColor), Bank.label("Money out", .semibold, 12, color: Bank.text, style: .caption1), UIView()],
                                 spacing: 6)
        legend.setCustomSpacing(16, after: legend.arrangedSubviews[1])
        let sel = months.first { Calendar.current.isDate($0.month, equalTo: selected, toGranularity: .month) }
        let values = Bank.label(sel.map { "\(Self.monthName($0.month, long: true)): in \(currency) \(wallet.amount($0.income)) · out \(currency) \(wallet.amount($0.spending))" } ?? "",
                                .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
        plot.heightAnchor.constraint(equalToConstant: chartHeight + 22).isActive = true
        let stack = Bank.vstack([legend, plot, values], spacing: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func swatch(_ color: UIColor) -> UIView {
        let v = UIView()
        v.backgroundColor = color
        v.layer.cornerRadius = 3
        v.widthAnchor.constraint(equalToConstant: 10).isActive = true
        v.heightAnchor.constraint(equalToConstant: 10).isActive = true
        return v
    }

    static func monthName(_ d: Date, long: Bool = false) -> String {
        let f = DateFormatter()
        f.dateFormat = long ? "MMMM" : "MMM"
        return f.string(from: d)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        plot.subviews.forEach { $0.removeFromSuperview() }
        let width = plot.bounds.width
        guard width > 0, !months.isEmpty else { return }
        let top = months.map { max($0.income, $0.spending) }.max() ?? 1
        let scale = top > 0 ? chartHeight / CGFloat(NSDecimalNumber(decimal: top).doubleValue) : 0
        let slot = width / CGFloat(months.count)
        let barWidth = min(16, (slot - 14) / 2)
        for (i, m) in months.enumerated() {
            let isSel = Calendar.current.isDate(m.month, equalTo: selected, toGranularity: .month)
            let x = CGFloat(i) * slot + (slot - (barWidth * 2 + 2)) / 2
            for (j, pair) in [(m.income, Self.inColor), (m.spending, Self.outColor)].enumerated() {
                let h = max(pair.0 > 0 ? 2 : 0, CGFloat(NSDecimalNumber(decimal: pair.0).doubleValue) * scale)
                let bar = UIView(frame: CGRect(x: x + CGFloat(j) * (barWidth + 2), y: chartHeight - h, width: barWidth, height: h))
                bar.backgroundColor = pair.1.withAlphaComponent(isSel ? 1 : 0.35)
                bar.layer.cornerRadius = min(4, barWidth / 2)
                bar.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                bar.isUserInteractionEnabled = false
                plot.addSubview(bar)
            }
            let label = UILabel(frame: CGRect(x: CGFloat(i) * slot, y: chartHeight + 6, width: slot, height: 16))
            label.text = Self.monthName(m.month)
            label.font = Bank.font(isSel ? .bold : .regular, 12)
            label.textColor = isSel ? Bank.text : Bank.muted
            label.textAlignment = .center
            plot.addSubview(label)
            // The whole column is the tap target.
            let hit = UIButton(frame: CGRect(x: CGFloat(i) * slot, y: 0, width: slot, height: chartHeight + 22))
            hit.accessibilityLabel = "\(Self.monthName(m.month, long: true)): money in \(m.income), money out \(m.spending)"
            hit.accessibilityTraits = isSel ? [.button, .selected] : .button
            let month = m.month
            hit.addAction(UIAction { [weak self] _ in self?.onPick(month) }, for: .touchUpInside)
            plot.addSubview(hit)
        }
        let base = UIView(frame: CGRect(x: 0, y: chartHeight, width: width, height: 1))
        base.backgroundColor = Bank.line
        plot.addSubview(base)
    }
}
