import Foundation

/// IBAN and BIC checks, formatting and masking (ISO 13616 and ISO 9362).
public enum IBAN {
    /// Lengths per country for the countries Diro sends to; others only need 15–34 characters.
    public static let lengths: [String: Int] = [
        "AE": 23, "DE": 22, "NL": 18, "FR": 27, "GB": 22, "BE": 16, "ES": 24, "IT": 27, "SA": 24, "EG": 29, "PK": 24,
    ]

    /// Upper case, letters and digits only.
    public static func clean(_ s: String) -> String {
        s.uppercased().filter { ($0.isLetter || $0.isNumber) && $0.isASCII }
    }

    /// True when the check digits are right (mod 97 == 1) and the length fits the country.
    public static func isValid(_ input: String) -> Bool {
        let s = clean(input)
        guard s.count >= 15, s.count <= 34, s.prefix(2).allSatisfy(\.isLetter), s.dropFirst(2).prefix(2).allSatisfy(\.isNumber) else { return false }
        if let expected = lengths[String(s.prefix(2))], expected != s.count { return false }
        var rest = 0
        for ch in s.dropFirst(4) + s.prefix(4) {
            let value: Int
            if let d = ch.wholeNumberValue { value = d } else if let a = ch.asciiValue { value = Int(a) - 55 } else { return false }
            for digit in String(value) { rest = (rest * 10 + (digit.wholeNumberValue ?? 0)) % 97 }
        }
        return rest == 1
    }

    public static func country(_ input: String) -> String { String(clean(input).prefix(2)) }

    /// "AE07 0331 2345 6789 0123 456"
    public static func formatted(_ input: String) -> String {
        let s = clean(input)
        return stride(from: 0, to: s.count, by: 4).map { i -> String in
            let start = s.index(s.startIndex, offsetBy: i)
            let end = s.index(start, offsetBy: 4, limitedBy: s.endIndex) ?? s.endIndex
            return String(s[start..<end])
        }.joined(separator: " ")
    }

    /// "AE07 •••• 3456"
    public static func masked(_ input: String) -> String {
        let s = clean(input)
        guard s.count > 8 else { return s }
        return "\(s.prefix(4)) •••• \(s.suffix(4))"
    }
}

public enum BIC {
    /// 8 or 11 characters: bank (4 letters), country (2 letters), location (2), optional branch (3).
    public static func isValid(_ input: String) -> Bool {
        let s = IBAN.clean(input)
        guard s.count == 8 || s.count == 11 else { return false }
        let chars = Array(s)
        return chars[0..<6].allSatisfy(\.isLetter) && chars[6..<s.count].allSatisfy { $0.isLetter || $0.isNumber }
    }

    public static func country(_ input: String) -> String? {
        let s = IBAN.clean(input)
        guard s.count >= 6 else { return nil }
        return String(Array(s)[4..<6])
    }
}
