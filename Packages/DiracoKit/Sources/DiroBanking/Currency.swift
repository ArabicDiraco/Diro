import Foundation

/// The currencies a Diro account can hold.
public enum Currency: String, CaseIterable, Codable, Sendable {
    case aed = "AED", eur = "EUR", usd = "USD", gbp = "GBP"

    public var name: String {
        switch self {
        case .aed: return "UAE dirham"
        case .eur: return "Euro"
        case .usd: return "US dollar"
        case .gbp: return "British pound"
        }
    }

    /// Digits after the decimal point (all four use 2).
    public var minorUnits: Int { 2 }
}

public enum Amounts {
    /// Rounds half to even ("banker's rounding") to `scale` digits, as ledgers do.
    public static func round(_ value: Decimal, _ scale: Int = 2) -> Decimal {
        var v = value
        var r = Decimal()
        NSDecimalRound(&r, &v, scale, .bankers)
        return r
    }

    /// Rounds up (in the bank's favour never: used for fees shown before they're charged).
    public static func roundUp(_ value: Decimal, _ scale: Int = 2) -> Decimal {
        var v = value
        var r = Decimal()
        NSDecimalRound(&r, &v, scale, .up)
        return r
    }

    /// "12,50" or "12.50" → 12.5. Nil when it isn't a positive amount with at most 2 decimals.
    public static func parse(_ text: String?) -> Decimal? {
        let clean = (text ?? "").replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, clean.filter({ $0 == "." }).count <= 1,
              clean.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              let value = Decimal(string: clean, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
        if let dot = clean.firstIndex(of: "."), clean[clean.index(after: dot)...].count > 2 { return nil }
        return value
    }

    /// Decimal string as the backend wants it: "1250.5" → "1250.50".
    public static func wire(_ value: Decimal) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f.string(from: round(value) as NSDecimalNumber) ?? "\(value)"
    }

    public static func fromWire(_ text: String?) -> Decimal? {
        guard let text = text else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }
}
