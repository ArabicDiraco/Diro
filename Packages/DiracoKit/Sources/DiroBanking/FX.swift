import Foundation

/// Exchange rates, quotes and fees.
///
/// A quote is what the customer sees before confirming: how much they sell, how much they get, the customer rate
/// (mid-market minus the spread), the fee, and until when it's valid. The ledger at Diraco Pay is the record; these
/// sums are for showing and for the sandbox.
public struct FXRates: Sendable, Equatable {
    /// Dirhams for one unit of each currency (mid-market).
    public var aedPerUnit: [Currency: Decimal]
    public var asOf: Date

    public init(aedPerUnit: [Currency: Decimal], asOf: Date = Date()) {
        self.aedPerUnit = aedPerUnit
        self.asOf = asOf
    }

    /// Sample rates. AED is pegged to USD at 3.6725; EUR and GBP are examples.
    public static let sample = FXRates(aedPerUnit: [
        .aed: 1, .usd: Decimal(string: "3.6725")!, .eur: Decimal(string: "3.98")!, .gbp: Decimal(string: "4.62")!,
    ])

    /// Units of `buy` for one `sell`, mid-market. Nil when a rate is missing.
    public func mid(_ sell: Currency, _ buy: Currency) -> Decimal? {
        guard let s = aedPerUnit[sell], let b = aedPerUnit[buy], b > 0 else { return nil }
        return sell == buy ? 1 : s / b
    }
}

/// How Diro charges for an exchange.
public struct FXPricing: Sendable, Equatable {
    /// Taken from the mid rate: 0.005 is 0.5%.
    public var spread: Decimal
    /// A fixed fee in the sell currency below `freeFrom`, zero from there.
    public var smallAmountFee: Decimal
    public var freeFrom: Decimal
    /// How long a quote holds.
    public var validity: TimeInterval
    public var minimum: Decimal

    public init(spread: Decimal, smallAmountFee: Decimal, freeFrom: Decimal, validity: TimeInterval, minimum: Decimal) {
        self.spread = spread
        self.smallAmountFee = smallAmountFee
        self.freeFrom = freeFrom
        self.validity = validity
        self.minimum = minimum
    }

    public static let standard = FXPricing(spread: Decimal(string: "0.005")!, smallAmountFee: 2, freeFrom: 100,
                                           validity: 30, minimum: 10)
}

public struct FXQuote: Sendable, Equatable {
    public let id: UUID
    public let sell: Currency
    public let buy: Currency
    public let sellAmount: Decimal
    public let buyAmount: Decimal
    public let midRate: Decimal
    /// Units of `buy` for one `sell`, after the spread.
    public let rate: Decimal
    /// In the sell currency, on top of `sellAmount`.
    public let fee: Decimal
    public let expires: Date

    public init(id: UUID, sell: Currency, buy: Currency, sellAmount: Decimal, buyAmount: Decimal, midRate: Decimal, rate: Decimal, fee: Decimal, expires: Date) {
        self.id = id
        self.sell = sell
        self.buy = buy
        self.sellAmount = sellAmount
        self.buyAmount = buyAmount
        self.midRate = midRate
        self.rate = rate
        self.fee = fee
        self.expires = expires
    }

    public var total: Decimal { sellAmount + fee }
    /// What the spread costs, in the sell currency: the difference with the mid rate.
    public var spreadCost: Decimal {
        guard midRate > 0 else { return 0 }
        return Amounts.round(sellAmount - buyAmount / midRate)
    }
    public func isExpired(at now: Date = Date()) -> Bool { now >= expires }
    public func secondsLeft(at now: Date = Date()) -> Int { max(0, Int(expires.timeIntervalSince(now).rounded(.down))) }
}

public enum FXError: Error, Equatable {
    case sameCurrency, missingRate, belowMinimum(Decimal)
}

public enum FX {
    public static func quote(sell: Currency, buy: Currency, amount: Decimal, rates: FXRates = .sample,
                             pricing: FXPricing = .standard, now: Date = Date(), id: UUID = UUID()) throws -> FXQuote {
        guard sell != buy else { throw FXError.sameCurrency }
        guard let mid = rates.mid(sell, buy) else { throw FXError.missingRate }
        guard amount >= pricing.minimum else { throw FXError.belowMinimum(pricing.minimum) }
        let rate = Amounts.round(mid * (1 - pricing.spread), 6)
        let fee = amount < pricing.freeFrom ? pricing.smallAmountFee : 0
        return FXQuote(id: id, sell: sell, buy: buy, sellAmount: Amounts.round(amount), buyAmount: Amounts.round(amount * rate),
                       midRate: Amounts.round(mid, 6), rate: rate, fee: fee, expires: now.addingTimeInterval(pricing.validity))
    }

    /// The pairs shown on the rates board: each currency against the others.
    public static func pairs(_ currencies: [Currency] = Currency.allCases) -> [(Currency, Currency)] {
        currencies.flatMap { s in currencies.filter { $0 != s }.map { (s, $0) } }
    }
}
