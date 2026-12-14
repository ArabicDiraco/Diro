import UIKit

/// Where the money went: the month's total, the change from the month before, and one bar per category
/// (largest first, one colour; the name and amount are written next to it). Tap a category for its payments.
/// Money in and exchanges between your own accounts don't count.
final class SpendingViewController: AccountScreen {
    private var monthsBack = 0

    init() { super.init(title: "Spending") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func month(_ back: Int) -> Date {
        Calendar.current.date(byAdding: .month, value: -back, to: Date()) ?? Date()
    }

    override func render() {
        let money = MoneyStore.shared
        let titles = ["This month", "Last month", "2 months ago"]
        let picker = UISegmentedControl(items: titles)
        picker.selectedSegmentIndex = monthsBack
        picker.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.monthsBack = picker.selectedSegmentIndex
            self.content.arrangedSubviews.forEach { $0.removeFromSuperview() }
            self.render()
        }, for: .valueChanged)
        add(picker, 20)

        let totals = money.spending(inMonthOf: month(monthsBack))
        let before = money.spending(inMonthOf: month(monthsBack + 1))
        let sum = totals.reduce(Decimal(0)) { $0 + $1.amount }
        let sumBefore = before.reduce(Decimal(0)) { $0 + $1.amount }
        let f = DateFormatter()
        f.dateFormat = "LLLL yyyy"

        // Hero number: the month's total, and how it compares.
        let compare: String
        if sumBefore == 0 {
            compare = "Nothing spent the month before."
        } else {
            let diff = sum - sumBefore
            compare = diff == 0 ? "The same as the month before."
                : diff < 0 ? "\(store.currency) \(store.amount(abs(diff))) less than the month before."
                : "\(store.currency) \(store.amount(abs(diff))) more than the month before."
        }
        let hero = Bank.vstack([
            Bank.label("Spent in \(f.string(from: month(monthsBack)))", .semibold, 13, color: Bank.blue, style: .footnote),
            Bank.label("\(store.currency) \(store.amount(sum))", .heavy, 34, color: Bank.text, style: .largeTitle),
            Bank.label(compare, .regular, 13, color: Bank.muted, style: .footnote, lines: 0),
        ], spacing: 6)
        add(PanelView(hero, padding: 20, color: Bank.blueSoft, radius: 20), 24)

        add(caption("BY CATEGORY"), 8)
        guard let largest = totals.first?.amount, largest > 0 else {
            add(PanelView(Bank.label("No spending this month yet.", .regular, 14, color: Bank.muted), padding: 16, color: Bank.panel, radius: 16), 0)
            return
        }
        add(SoftGroup(totals.map { t -> UIView in
            let share = sum > 0 ? NSDecimalNumber(decimal: t.amount / sum).doubleValue : 0
            let row = CategoryBar(t, fraction: CGFloat(NSDecimalNumber(decimal: t.amount / largest).doubleValue), share: share)
            row.addAction(UIAction { [weak self] _ in
                guard let self = self else { return }
                self.navigationController?.pushViewController(CategoryPaymentsViewController(t.category, month: self.month(self.monthsBack)), animated: true)
            }, for: .touchUpInside)
            return row
        }), 16)
        add(MoneyUI.footnote("Categories are set from where you paid. Transfers to your own accounts, exchanges and money in aren't counted."), 0)
    }
}

/// Icon, name, number of payments, amount and share, and a bar as long as the amount (the largest fills the row).
private final class CategoryBar: UIControl {
    init(_ t: MoneyStore.CategoryTotal, fraction: CGFloat, share: Double) {
        super.init(frame: .zero)
        let store = WalletStore.shared
        let icon = UIImageView(image: Bank.symbol(t.category.icon, 15))
        icon.tintColor = Bank.ink
        icon.contentMode = .center
        let disc = UIView()
        disc.backgroundColor = .white
        disc.layer.cornerRadius = 18
        icon.translatesAutoresizingMaskIntoConstraints = false
        disc.addSubview(icon)
        let name = Bank.label(t.category.rawValue, .bold, 15, color: Bank.text)
        let count = Bank.label("\(t.count) payment\(t.count == 1 ? "" : "s") · \(Int((share * 100).rounded()))%", .regular, 13, color: Bank.muted, style: .footnote)
        let amount = Bank.label("\(store.currency) \(store.amount(t.amount))", .bold, 15, color: Bank.text)
        amount.setContentHuggingPriority(.required, for: .horizontal)
        amount.setContentCompressionResistancePriority(.required, for: .horizontal)
        let bar = UIView()
        bar.backgroundColor = Bank.blue
        bar.layer.cornerRadius = 4
        bar.translatesAutoresizingMaskIntoConstraints = false
        let track = UIView()
        track.addSubview(bar)
        let top = Bank.hstack([Bank.vstack([name, count], spacing: 2), UIView(), amount], spacing: 8)
        let right = Bank.vstack([top, track], spacing: 8)
        let row = Bank.hstack([disc, right], spacing: 12)
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            disc.widthAnchor.constraint(equalToConstant: 36), disc.heightAnchor.constraint(equalToConstant: 36),
            icon.centerXAnchor.constraint(equalTo: disc.centerXAnchor), icon.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
            track.heightAnchor.constraint(equalToConstant: 8),
            bar.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            bar.topAnchor.constraint(equalTo: track.topAnchor),
            bar.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            bar.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: max(min(fraction, 1), 0.02)),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(t.category.rawValue): \(store.currency) \(store.amount(t.amount)), \(t.count) payments, \(Int((share * 100).rounded())) percent"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }
}

/// The payments in one category in one month; each opens its receipt.
final class CategoryPaymentsViewController: AccountScreen {
    private let category: WalletStore.Category
    private let month: Date

    init(_ category: WalletStore.Category, month: Date) {
        self.category = category
        self.month = month
        super.init(title: category.rawValue)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let list = store.transactions(inMonthOf: month).filter { $0.amount < 0 && $0.spendingCategory == category }
        add(SoftGroup(list.map { t -> UIView in
            let row = TapRow(TransactionRow(t), padding: 0)
            row.accessibilityLabel = "\(t.title), \(store.currency) \(store.amount(abs(t.amount)))"
            row.addAction(UIAction { [weak self] _ in
                self?.navigationController?.pushViewController(TransactionDetailViewController(t), animated: true)
            }, for: .touchUpInside)
            return PanelView(row, padding: 8, color: Bank.panel, radius: 0)
        }), 0)
    }
}
