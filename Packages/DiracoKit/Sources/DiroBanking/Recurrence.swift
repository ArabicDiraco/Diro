import Foundation

public enum Recurrence: String, Codable, Sendable, CaseIterable {
    case once, weekly, monthly, yearly

    /// The date after `date`. A monthly payment on the 31st falls on the last day of shorter months.
    public func next(after date: Date, anchorDay: Int? = nil, calendar: Calendar = .current) -> Date {
        switch self {
        case .once: return date
        case .weekly: return calendar.date(byAdding: .weekOfYear, value: 1, to: date) ?? date
        case .yearly: return calendar.date(byAdding: .year, value: 1, to: date) ?? date
        case .monthly:
            let day = anchorDay ?? calendar.component(.day, from: date)
            guard let nextMonth = calendar.date(byAdding: .month, value: 1, to: Cashflow.startOfMonth(date, calendar: calendar)),
                  let days = calendar.range(of: .day, in: .month, for: nextMonth)?.count else { return date }
            var c = calendar.dateComponents([.year, .month], from: nextMonth)
            let time = calendar.dateComponents([.hour, .minute, .second], from: date)
            c.day = min(day, days)
            c.hour = time.hour
            c.minute = time.minute
            c.second = time.second
            return calendar.date(from: c) ?? date
        }
    }

    /// The payment dates from `first` that fall on or before `now`, at most `limit` (or the payments left).
    public func due(first: Date, made: Int, times: Int?, now: Date, calendar: Calendar = .current, limit: Int = 60) -> [Date] {
        let anchor = calendar.component(.day, from: first)
        var dates: [Date] = []
        var d = first
        var count = 0
        while count < made + limit {
            if let times = times, count >= times { break }
            if d > now { break }
            if count >= made { dates.append(d) }
            count += 1
            if self == .once { break }
            d = next(after: d, anchorDay: anchor, calendar: calendar)
        }
        return dates
    }
}
