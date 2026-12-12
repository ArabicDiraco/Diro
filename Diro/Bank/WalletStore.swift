import Foundation

/// Sample wallet for the bank screens.
///
/// Diro does not hold money: balances, cards, top-ups and withdrawals belong to Diraco Pay and its
/// backend. Until that backend offers wallet endpoints and a licensed partner is connected, this
/// store keeps sample data in memory, and "adding money" only adds a sample transaction.
final class WalletStore {
    static let shared = WalletStore()
    static let didChange = Notification.Name("WalletStoreDidChange")

    struct Transaction: Identifiable, Equatable {
        enum Kind { case topUp, payment, withdrawal }
        let id = UUID()
        let title: String
        let detail: String
        let amount: Decimal      // positive in, negative out
        let date: Date
        let kind: Kind
    }

    struct Card: Identifiable, Equatable {
        enum Kind: String { case digital = "Digital", physical = "Physical" }
        let id = UUID()
        let name: String
        let last4: String
        let kind: Kind
        var isLocked: Bool
    }

    enum PaymentMethod: String, CaseIterable {
        case bank, card, applePay, cash

        var title: String {
            switch self {
            case .bank: return "Pay by bank"
            case .card: return "Card"
            case .applePay: return "Apple Pay"
            case .cash: return "Cash at a partner store"
            }
        }

        var detail: String {
            switch self {
            case .bank: return "Link your bank account once and pay securely from it. No need to sign in to your bank every time."
            case .card: return "Visa or Mastercard debit and credit cards."
            case .applePay: return "Pay with the card in your Wallet."
            case .cash: return "Pay in cash at a partner store with a code. Notes only, no coins."
            }
        }

        var icon: String {
            switch self {
            case .bank: return "building.columns"
            case .card: return "creditcard"
            case .applePay: return "apple.logo"
            case .cash: return "banknote"
            }
        }

        var isRecommended: Bool { self == .bank }
    }

    /// A savings pot: your own, or one shared with your family.
    struct SavingsGoal: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let saved: Decimal
        let target: Decimal
        /// Initials of the people who save into it; empty for your own savings.
        let members: [String]

        var isFamily: Bool { !members.isEmpty }
        /// 0…1
        var progress: Double {
            guard target > 0 else { return 0 }
            return min(max(NSDecimalNumber(decimal: saved / target).doubleValue, 0), 1)
        }
    }

    let currency = "AED"
    private(set) var balance: Decimal
    private(set) var transactions: [Transaction]
    private(set) var cards: [Card]
    private(set) var savings: [SavingsGoal]
    /// Sample loyalty points and the member number they belong to.
    let points = 1_250
    let pointsNumber = "DRP0 0042 9735 8"

    private init() {
        let now = Date()
        let day: TimeInterval = 86_400
        transactions = [
            Transaction(title: "Top up", detail: "Pay by bank", amount: 500, date: now.addingTimeInterval(-2 * 3600), kind: .topUp),
            Transaction(title: "Al Noor Market", detail: "Digital card •••• 4487", amount: -86.50, date: now.addingTimeInterval(-day), kind: .payment),
            Transaction(title: "Payment link DEMO42", detail: "Diro checkout", amount: -120, date: now.addingTimeInterval(-day - 5 * 3600), kind: .payment),
            Transaction(title: "Withdrawal", detail: "To bank •••• 5678", amount: -43.50, date: now.addingTimeInterval(-3 * day), kind: .withdrawal),
        ]
        balance = 250
        cards = [
            Card(name: "Digital card", last4: "4487", kind: .digital, isLocked: false),
            Card(name: "Physical card", last4: "9021", kind: .physical, isLocked: false),
        ]
        savings = [
            SavingsGoal(name: "Savings", saved: 1_250, target: 5_000, members: []),
            SavingsGoal(name: "Family savings", saved: 3_400, target: 10_000, members: ["SA", "OM", "LM"]),
        ]
    }

    /// Sandbox top-up: adds a sample transaction; no money moves.
    func addMoney(_ amount: Decimal, via method: PaymentMethod) {
        balance += amount
        transactions.insert(Transaction(title: "Top up", detail: method.title, amount: amount, date: Date(), kind: .topUp), at: 0)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Sandbox withdrawal to the linked account.
    func withdraw(_ amount: Decimal) {
        guard amount > 0, amount <= balance else { return }
        balance -= amount
        transactions.insert(Transaction(title: "Withdrawal", detail: "To bank •••• 5678", amount: -amount, date: Date(), kind: .withdrawal), at: 0)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    func toggleLock(_ cardID: UUID) {
        guard let i = cards.firstIndex(where: { $0.id == cardID }) else { return }
        cards[i].isLocked.toggle()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    func requestCard(_ kind: Card.Kind) {
        let last4 = String(format: "%04d", Int.random(in: 0...9999))
        cards.append(Card(name: "\(kind.rawValue) card", last4: last4, kind: kind, isLocked: false))
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    // MARK: Formatting

    private lazy var formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    /// "250.00"
    func amount(_ value: Decimal) -> String {
        formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
    }

    /// "+ AED 500.00" / "− AED 86.50"
    func signed(_ value: Decimal) -> String {
        "\(value < 0 ? "−" : "+") \(currency) \(amount(abs(value)))"
    }
}
