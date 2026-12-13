import Foundation

/// A posting as Financial overview sees it.
public struct CashEntry: Sendable, Equatable {
    public let date: Date
    /// Positive in, negative out, in AED.
    public let amount: Decimal
    public let category: String
    /// Moves between your own accounts (exchange, savings): neither income nor spending.
    public let isInternal: Bool

    public init(date: Date, amount: Decimal, category: String, isInternal: Bool = false) {
        self.date = date
        self.amount = amount
        self.category = category
        self.isInternal = isInternal
    }
}

public struct MonthSummary: Sendable, Equatable {
    public let month: Date
    public let income: Decimal
    public let spending: Decimal
    public var net: Decimal { income - spending }
    /// Category → amount spent, largest first.
    public let byCategory: [(category: String, amount: Decimal, count: Int)]

    public static func == (a: MonthSummary, b: MonthSummary) -> Bool {
        a.month == b.month && a.income == b.income && a.spending == b.spending
            && a.byCategory.map(\.category) == b.byCategory.map(\.category) && a.byCategory.map(\.amount) == b.byCategory.map(\.amount)
    }
}

public enum Cashflow {
    /// The first moment of the month that holds `date`.
    public static func startOfMonth(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    public static func summary(of entries: [CashEntry], month: Date, calendar: Calendar = .current) -> MonthSummary {
        let start = startOfMonth(month, calendar: calendar)
        var income: Decimal = 0
        var spending: Decimal = 0
        var cats: [String: (Decimal, Int)] = [:]
        for e in entries where !e.isInternal && calendar.isDate(e.date, equalTo: start, toGranularity: .month) {
            if e.amount > 0 {
                income += e.amount
            } else if e.amount < 0 {
                spending -= e.amount
                let c = cats[e.category] ?? (0, 0)
                cats[e.category] = (c.0 - e.amount, c.1 + 1)
            }
        }
        let by = cats.map { (category: $0.key, amount: $0.value.0, count: $0.value.1) }
            .sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.category < $1.category }
        return MonthSummary(month: start, income: income, spending: spending, byCategory: by)
    }

    /// The last `count` months, oldest first, ending with the month of `until`.
    public static func series(of entries: [CashEntry], months count: Int, until: Date, calendar: Calendar = .current) -> [MonthSummary] {
        (0..<count).reversed().map { back in
            summary(of: entries, month: calendar.date(byAdding: .month, value: -back, to: startOfMonth(until, calendar: calendar)) ?? until,
                    calendar: calendar)
        }
    }

    /// Average monthly spending over the months that had any.
    public static func averageSpending(_ months: [MonthSummary]) -> Decimal {
        let active = months.filter { $0.spending > 0 }
        guard !active.isEmpty else { return 0 }
        return Amounts.round(active.reduce(0) { $0 + $1.spending } / Decimal(active.count))
    }
}

/// A monthly limit you set for a category.
public struct Budget: Codable, Sendable, Equatable {
    public let category: String
    public var limit: Decimal

    public init(category: String, limit: Decimal) {
        self.category = category
        self.limit = limit
    }

    public enum State: Equatable, Sendable { case fine, nearLimit, over }

    /// Where you are: over 100% is over, from 80% near the limit.
    public func state(spent: Decimal) -> State {
        guard limit > 0 else { return .over }
        if spent > limit { return .over }
        if spent * 5 >= limit * 4 { return .nearLimit }
        return .fine
    }

    public func left(spent: Decimal) -> Decimal { limit - spent }

    /// 0…1 for the bar (capped at 1).
    public func fraction(spent: Decimal) -> Double {
        guard limit > 0 else { return 1 }
        return min(max(NSDecimalNumber(decimal: spent / limit).doubleValue, 0), 1)
    }

    /// At today's pace, what the month ends at.
    public static func projected(spent: Decimal, on date: Date, calendar: Calendar = .current) -> Decimal {
        guard let days = calendar.range(of: .day, in: .month, for: date)?.count else { return spent }
        let day = calendar.component(.day, from: date)
        guard day > 0 else { return spent }
        return Amounts.round(spent / Decimal(day) * Decimal(days))
    }
}
