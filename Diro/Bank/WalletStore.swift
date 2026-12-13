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
        enum Kind { case topUp, payment, withdrawal, transfer, received }
        let id = UUID()
        let title: String
        let detail: String
        let amount: Decimal      // positive in, negative out
        let date: Date
        let kind: Kind
        /// For Spending. Nil: worked out from the kind (transfers, cash, money in).
        var category: Category? = nil
        /// Shown on the receipt, for support: "DRO-7K2M9QXA".
        let reference: String = Transaction.newReference()
        /// The payment's id at Diraco Pay, for money that came in through the pay link (used to refund it).
        var remoteID: String? = nil

        /// Who paid or was paid: "From Sara Ali" → "Sara Ali".
        var counterparty: String {
            for prefix in ["From ", "To "] where title.hasPrefix(prefix) { return String(title.dropFirst(prefix.count)) }
            return title
        }

        var spendingCategory: Category {
            if let category = category { return category }
            switch kind {
            case .transfer: return .transfers
            case .withdrawal: return .cash
            case .topUp, .received: return .moneyIn
            case .payment: return .shopping
            }
        }

        static func newReference() -> String {
            let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
            return "DRO-" + String((0..<8).map { _ in chars.randomElement() ?? "X" })
        }
    }

    /// What money was spent on, for Spending.
    enum Category: String, CaseIterable {
        case groceries = "Groceries", dining = "Eating out", transport = "Transport", shopping = "Shopping"
        case bills = "Bills", entertainment = "Fun", transfers = "Transfers", cash = "Cash and withdrawals"
        case exchange = "Exchange", moneyIn = "Money in"

        var icon: String {
            switch self {
            case .groceries: return "bag"
            case .dining: return "icon-family"
            case .transport: return "arrow.right"
            case .shopping: return "bag"
            case .bills: return "icon-doc"
            case .entertainment: return "icon-invest"
            case .transfers: return "paperplane"
            case .cash: return "banknote"
            case .exchange: return "chevron.up.chevron.down"
            case .moneyIn: return "arrow.down.left"
            }
        }
        /// Counted in Spending (money that left, not money moved between your own accounts).
        var isSpending: Bool { self != .moneyIn && self != .exchange }
    }

    /// A transaction someone reported: why, and how far the case is.
    struct Dispute: Equatable {
        enum Reason: String, CaseIterable {
            case notRecognised = "I don't recognise it"
            case wrongAmount = "The amount is wrong"
            case notReceived = "I didn't get what I paid for"
            case refund = "I was promised a refund"
            case duplicate = "I was charged twice"
        }
        let reason: Reason
        let note: String
        let opened: Date
        let caseNumber: String
        /// 0 sent, 1 under review, 2 decided. Sandbox: stays "under review".
        var stage: Int
    }

    struct Card: Identifiable, Equatable {
        enum Kind: String { case digital = "Digital", physical = "Physical" }
        let id = UUID()
        let name: String
        let last4: String
        let kind: Kind
        /// Frozen: nothing can be paid with it until it is unfrozen.
        var isLocked: Bool
        var expiry = "12/29"
        var allowsOnline = true
        var allowsInternational = false
        var allowsContactless = true
        var allowsCashWithdrawals = true
        var pinChanged: Date? = nil
        /// Virtual: made in the app, for online payments; can be deleted. Single use: a new number after each payment.
        var isVirtual = false
        var singleUse = false
        var monthlyLimit: Decimal? = nil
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

    /// Someone you send money to: a name and a masked IBAN.
    struct Contact: Identifiable, Equatable {
        let id = UUID()
        let name: String
        /// Masked IBAN, such as "AE07 •••• 4521".
        let detail: String

        /// "OM" for "Omar Al Mansoori".
        var initials: String {
            let parts = name.split(separator: " ").filter { !$0.isEmpty }
            let letters = [parts.first, parts.count > 1 ? parts.last : nil].compactMap { $0?.first }
            return String(letters).uppercased()
        }
    }

    /// The Diro account's own details (sample; the real ones come from Diraco Pay's partner bank).
    struct AccountInfo {
        let iban: String
        let accountNumber: String
        let bic: String
        let bank: String
        let type: String
        let opened: Date
    }

    /// A bank account at another bank, used to add money and to withdraw.
    struct LinkedAccount: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let bank: String
        let last4: String
        var isDefault: Bool
    }

    /// A spending limit: how much is used today (or this month) of how much is allowed.
    struct Limit: Identifiable, Equatable {
        enum Kind: String, CaseIterable { case card, atm, transfers, topUps }
        var id: Kind { kind }
        let kind: Kind
        var used: Decimal
        var max: Decimal
        /// The amounts you can choose from.
        let options: [Decimal]

        var title: String {
            switch kind {
            case .card: return "Card payments"
            case .atm: return "Cash withdrawals"
            case .transfers: return "Transfers to contacts"
            case .topUps: return "Adding money"
            }
        }
        var period: String { kind == .topUps ? "per month" : "per day" }
        var icon: String {
            switch kind {
            case .card: return "creditcard"
            case .atm: return "banknote"
            case .transfers: return "paperplane"
            case .topUps: return "arrow.down.left"
            }
        }
        /// 0…1
        var progress: Double {
            guard max > 0 else { return 0 }
            return min(Swift.max(NSDecimalNumber(decimal: used / max).doubleValue, 0), 1)
        }
    }

    let currency = "AED"
    /// Sandbox account details: not a real IBAN.
    let account = AccountInfo(iban: "AE07 0331 2345 6789 0123 456", accountNumber: "1234 5678 9012 3456",
                              bic: "Given by the partner bank", bank: "Partner bank, through Diraco Pay",
                              type: "Current account, AED", opened: Date(timeIntervalSince1970: 1_767_225_600))
    private(set) var linkedAccounts: [LinkedAccount]
    private(set) var limits: [Limit]
    private(set) var balance: Decimal
    private(set) var transactions: [Transaction]
    private(set) var cards: [Card]
    private(set) var savings: [SavingsGoal]
    private(set) var contacts: [Contact]
    private(set) var disputes: [UUID: Dispute] = [:]
    /// The secret part of your personal pay link, `https://<diro>/t/{token}` (see `DiroAccountService`).
    private(set) var payToken = DiroAccountService.sampleToken()
    /// Backend payment IDs already in `transactions`.
    private var remoteIDs = Set<String>()
    /// Sample loyalty points and the member number they belong to.
    let points = 1_250
    let pointsNumber = "DRP0 0042 9735 8"

    private init() {
        let now = Date()
        let day: TimeInterval = 86_400
        transactions = [
            Transaction(title: "Top up", detail: "Pay by bank", amount: 500, date: now.addingTimeInterval(-2 * 3600), kind: .topUp),
            Transaction(title: "To Layla Mansoori", detail: "Dinner", amount: -75, date: now.addingTimeInterval(-day - 2 * 3600), kind: .transfer),
            Transaction(title: "Al Noor Market", detail: "Digital card •••• 4487", amount: -86.50, date: now.addingTimeInterval(-day), kind: .payment),
            Transaction(title: "Payment link DEMO42", detail: "Diro checkout", amount: -120, date: now.addingTimeInterval(-day - 5 * 3600), kind: .payment),
            Transaction(title: "Withdrawal", detail: "To bank •••• 5678", amount: -43.50, date: now.addingTimeInterval(-3 * day), kind: .withdrawal),
            Transaction(title: "Green Basket Supermarket", detail: "Physical card •••• 9021", amount: -214.30, date: now.addingTimeInterval(-4 * day), kind: .payment, category: .groceries),
            Transaction(title: "City taxi", detail: "Digital card •••• 4487", amount: -38, date: now.addingTimeInterval(-5 * day), kind: .payment, category: .transport),
            Transaction(title: "Electricity and water", detail: "Direct debit · City Utilities", amount: -412.75, date: now.addingTimeInterval(-7 * day), kind: .payment, category: .bills),
            Transaction(title: "Cinema", detail: "Digital card •••• 4487", amount: -90, date: now.addingTimeInterval(-8 * day), kind: .payment, category: .entertainment),
            Transaction(title: "Harbour Café", detail: "Physical card •••• 9021", amount: -64, date: now.addingTimeInterval(-10 * day), kind: .payment, category: .dining),
            Transaction(title: "Green Basket Supermarket", detail: "Physical card •••• 9021", amount: -188.40, date: now.addingTimeInterval(-34 * day), kind: .payment, category: .groceries),
            Transaction(title: "Electricity and water", detail: "Direct debit · City Utilities", amount: -398.10, date: now.addingTimeInterval(-37 * day), kind: .payment, category: .bills),
            Transaction(title: "Metro card top up", detail: "Digital card •••• 4487", amount: -100, date: now.addingTimeInterval(-40 * day), kind: .payment, category: .transport),
            Transaction(title: "Harbour Café", detail: "Physical card •••• 9021", amount: -142, date: now.addingTimeInterval(-45 * day), kind: .payment, category: .dining),
        ]
        transactions[1].category = .dining
        transactions[2].category = .groceries
        balance = 250
        cards = [
            Card(name: "Digital card", last4: "4487", kind: .digital, isLocked: false),
            Card(name: "Physical card", last4: "9021", kind: .physical, isLocked: false),
        ]
        savings = [
            SavingsGoal(name: "Savings", saved: 1_250, target: 5_000, members: []),
            SavingsGoal(name: "Family savings", saved: 3_400, target: 10_000, members: ["SA", "OM", "LM"]),
        ]
        linkedAccounts = [
            LinkedAccount(name: "Current account", bank: "Your bank", last4: "5678", isDefault: true),
        ]
        limits = [
            Limit(kind: .card, used: 86.50, max: 5_000, options: [1_000, 2_500, 5_000, 10_000]),
            Limit(kind: .atm, used: 0, max: 2_000, options: [500, 1_000, 2_000, 3_000]),
            Limit(kind: .transfers, used: 75, max: 10_000, options: [2_000, 5_000, 10_000, 20_000]),
            Limit(kind: .topUps, used: 500, max: 50_000, options: [10_000, 25_000, 50_000]),
        ]
        contacts = [
            Contact(name: "Omar Al Mansoori", detail: "AE07 •••• 4521"),
            Contact(name: "Layla Mansoori", detail: "AE33 •••• 1180"),
            Contact(name: "Ahmed Hassan", detail: "AE58 •••• 7392"),
            Contact(name: "Fatima Noor", detail: "AE21 •••• 0647"),
        ]
    }

    /// Sandbox top-up: adds a sample transaction; no money moves.
    func addMoney(_ amount: Decimal, via method: PaymentMethod) {
        balance += amount
        transactions.insert(Transaction(title: "Top up", detail: method.title, amount: amount, date: Date(), kind: .topUp), at: 0)
        NotificationCenter.default.post(name: Self.didChange, object: self)
        ProfileStore.shared.add(.incoming, "\(currency) \(self.amount(amount)) added", "Top up by \(method.title) is in your balance.")
    }

    /// Sandbox withdrawal to the linked account.
    func withdraw(_ amount: Decimal) {
        guard amount > 0, amount <= balance else { return }
        balance -= amount
        transactions.insert(Transaction(title: "Withdrawal", detail: "To bank •••• 5678", amount: -amount, date: Date(), kind: .withdrawal), at: 0)
        NotificationCenter.default.post(name: Self.didChange, object: self)
        ProfileStore.shared.add(.outgoing, "\(currency) \(self.amount(amount)) withdrawn", "To your bank account •••• 5678.")
    }

    /// Sandbox payment to a contact: lowers the sample balance and adds a line to Activity.
    /// No money moves; real transfers belong to Diraco Pay and its backend.
    @discardableResult
    func send(_ amount: Decimal, to contact: Contact, note: String) -> Bool {
        guard amount > 0, amount <= balance else { return false }
        balance -= amount
        let detail = note.isEmpty ? contact.detail : note
        transactions.insert(Transaction(title: "To \(contact.name)", detail: detail, amount: -amount, date: Date(), kind: .transfer), at: 0)
        if let i = contacts.firstIndex(of: contact), i > 0 {
            contacts.insert(contacts.remove(at: i), at: 0)   // most recent first
        }
        NotificationCenter.default.post(name: Self.didChange, object: self)
        ProfileStore.shared.add(.outgoing, "\(currency) \(self.amount(amount)) to \(contact.name)", note.isEmpty ? "Sent from your Diro account." : note)
        return true
    }

    /// Saves a contact with only the last four digits of the IBAN visible.
    @discardableResult
    func addContact(name: String, iban: String) -> Contact {
        let clean = iban.uppercased().filter { $0.isLetter || $0.isNumber }
        let contact = Contact(name: name, detail: "\(clean.prefix(4)) •••• \(clean.suffix(4))")
        contacts.insert(contact, at: 0)
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return contact
    }

    /// Sandbox: links another bank account by IBAN (only the last four digits are kept).
    @discardableResult
    func linkAccount(name: String, iban: String) -> LinkedAccount {
        let clean = iban.uppercased().filter { $0.isLetter || $0.isNumber }
        let account = LinkedAccount(name: name, bank: "Bank \(clean.prefix(2))", last4: String(clean.suffix(4)),
                                    isDefault: linkedAccounts.isEmpty)
        linkedAccounts.append(account)
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return account
    }

    func makeDefault(_ id: UUID) {
        for i in linkedAccounts.indices { linkedAccounts[i].isDefault = linkedAccounts[i].id == id }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    func unlinkAccount(_ id: UUID) {
        let wasDefault = linkedAccounts.first(where: { $0.id == id })?.isDefault ?? false
        linkedAccounts.removeAll { $0.id == id }
        if wasDefault, !linkedAccounts.isEmpty { linkedAccounts[0].isDefault = true }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    func setLimit(_ kind: Limit.Kind, to value: Decimal) {
        guard let i = limits.firstIndex(where: { $0.kind == kind }) else { return }
        limits[i].max = value
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Transactions in the month that contains `month`, newest first.
    func transactions(inMonthOf month: Date) -> [Transaction] {
        let calendar = Calendar.current
        return transactions.filter { calendar.isDate($0.date, equalTo: month, toGranularity: .month) }
    }

    func setPayToken(_ token: String) {
        guard token != payToken else { return }
        payToken = token
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Someone paid your pay link: adds it to the balance and Activity. Nil when that payment is already there.
    @discardableResult
    func received(_ amount: Decimal, from payer: String, note: String, date: Date, remoteID: String) -> Transaction? {
        guard amount > 0, !remoteIDs.contains(remoteID) else { return nil }
        remoteIDs.insert(remoteID)
        balance += amount
        let detail = note.isEmpty || note == "Pay link" ? "Paid your pay link" : note
        var t = Transaction(title: "From \(payer)", detail: detail, amount: amount, date: date, kind: .received)
        if !remoteID.hasPrefix("sample") { t.remoteID = remoteID }
        let i = transactions.firstIndex(where: { $0.date < date }) ?? transactions.count
        transactions.insert(t, at: i)
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return t
    }

    /// Money that came in through your pay link, newest first.
    var receivedPayments: [Transaction] { transactions.filter { $0.kind == .received } }

    /// Payments to contacts, newest first.
    var transfers: [Transaction] { transactions.filter { $0.kind == .transfer } }

    func toggleLock(_ cardID: UUID) {
        guard let i = cards.firstIndex(where: { $0.id == cardID }) else { return }
        cards[i].isLocked.toggle()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    enum CardSetting { case online, international, contactless, cash }

    func setCard(_ cardID: UUID, _ setting: CardSetting, _ on: Bool) {
        guard let i = cards.firstIndex(where: { $0.id == cardID }) else { return }
        switch setting {
        case .online: cards[i].allowsOnline = on
        case .international: cards[i].allowsInternational = on
        case .contactless: cards[i].allowsContactless = on
        case .cash: cards[i].allowsCashWithdrawals = on
        }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Sandbox: the PIN itself is never kept; only when it was changed.
    func pinChanged(_ cardID: UUID) {
        guard let i = cards.firstIndex(where: { $0.id == cardID }) else { return }
        cards[i].pinChanged = Date()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Lost, stolen or damaged: the old card stops working and a new one with a new number takes its place.
    @discardableResult
    func replaceCard(_ cardID: UUID) -> Card? {
        guard let i = cards.firstIndex(where: { $0.id == cardID }) else { return nil }
        let old = cards[i]
        var new = Card(name: old.name, last4: String(format: "%04d", Int.random(in: 0...9999)), kind: old.kind, isLocked: false)
        new.allowsOnline = old.allowsOnline
        new.allowsInternational = old.allowsInternational
        cards[i] = new
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return new
    }

    /// Reports a transaction; support looks into it (sandbox: the case stays under review).
    func report(_ transactionID: UUID, reason: Dispute.Reason, note: String) {
        disputes[transactionID] = Dispute(reason: reason, note: note, opened: Date(),
                                          caseNumber: "CASE-\(Int.random(in: 100_000...999_999))", stage: 1)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Sandbox: a virtual card for online payments, active at once (on the backend: `POST …/cards` with form virtual).
    @discardableResult
    func addVirtualCard(name: String, singleUse: Bool, monthlyLimit: Decimal?) -> Card {
        var card = Card(name: name, last4: String(format: "%04d", Int.random(in: 0...9999)), kind: .digital, isLocked: false)
        card.isVirtual = true
        card.singleUse = singleUse
        card.monthlyLimit = monthlyLimit
        card.allowsContactless = false
        card.allowsCashWithdrawals = false
        cards.append(card)
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return card
    }

    /// Deletes a virtual card for good; its number stops working.
    func deleteCard(_ cardID: UUID) {
        cards.removeAll { $0.id == cardID && $0.isVirtual }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Sandbox posting for the money screens (exchange, transfers abroad, scheduled payments, direct debits,
    /// requests): changes the sample AED balance and adds a line to Activity. No money moves.
    @discardableResult
    func book(_ amount: Decimal, title: String, detail: String, kind: Transaction.Kind, category: Category? = nil) -> Transaction {
        balance += amount
        let t = Transaction(title: title, detail: detail, amount: amount, date: Date(), kind: kind, category: category)
        transactions.insert(t, at: 0)
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return t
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

    /// "12.50": dot, no grouping, for addresses.
    func plainAmount(_ value: Decimal) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: value as NSDecimalNumber) ?? "\(value)"
    }

    /// "250.00"
    func amount(_ value: Decimal) -> String {
        formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
    }

    /// "+ AED 500.00" / "− AED 86.50"
    func signed(_ value: Decimal) -> String {
        "\(value < 0 ? "−" : "+") \(currency) \(amount(abs(value)))"
    }
}
