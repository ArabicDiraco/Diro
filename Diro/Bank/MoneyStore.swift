import Foundation

/// Accounts in AED, EUR, USD and GBP, currency exchange, beneficiaries, transfers abroad, scheduled and recurring
/// payments, direct debits, payment requests and spending per category.
///
/// Sandbox by default: sample data in memory, and nothing leaves the phone. When Diraco Pay banking is connected
/// (`BankingAPI.isConnected`), accounts, beneficiaries, quotes, exchanges and transfers abroad go to the backend,
/// which keeps the ledger and does the screening, monitoring and approvals. Scheduled payments, direct debits and
/// payment requests have no backend endpoints yet and stay in the sandbox (see docs/BACKEND-AND-COMPLIANCE.md).
final class MoneyStore {
    static let shared = MoneyStore()
    static let didChange = Notification.Name("MoneyStoreDidChange")
    private let wallet = WalletStore.shared

    enum MoneyError: LocalizedError {
        case notEnough, quoteExpired, needsVerification, notCleared, sameCurrency, backend(String)
        var errorDescription: String? {
            switch self {
            case .notEnough: return "There isn't enough money in that account."
            case .quoteExpired: return "The rate has expired. Check the new rate and try again."
            case .needsVerification: return "Verify your identity first: Profile → Identity verification."
            case .notCleared: return "This beneficiary is still being checked. You can send once the check is done."
            case .sameCurrency: return "Choose two different currencies."
            case .backend(let message): return message
            }
        }
    }

    // MARK: Accounts and currencies

    enum Currency: String, CaseIterable {
        case aed = "AED", eur = "EUR", usd = "USD", gbp = "GBP"
        var name: String {
            switch self {
            case .aed: return "UAE dirham"
            case .eur: return "Euro"
            case .usd: return "US dollar"
            case .gbp: return "British pound"
            }
        }
        var symbol: String {
            switch self {
            case .aed: return "د.إ"
            case .eur: return "€"
            case .usd: return "$"
            case .gbp: return "£"
            }
        }
        /// Sample mid-market rate: dirhams for one unit. AED is pegged to USD at 3.6725; the others are examples.
        var aedPerUnit: Decimal {
            switch self {
            case .aed: return 1
            case .usd: return Decimal(string: "3.6725") ?? 3.6725
            case .eur: return Decimal(string: "3.9800") ?? 3.98
            case .gbp: return Decimal(string: "4.6200") ?? 4.62
            }
        }
    }

    struct Account: Identifiable, Equatable {
        let id: UUID
        let currency: Currency
        var name: String
        let iban: String
        /// Not used for AED: that balance is the main Diro balance.
        var balance: Decimal
        /// The account's id at Diraco Pay, once connected.
        var remoteID: UUID? = nil
    }

    /// A line in a currency account's own history (the AED account uses Activity).
    struct Line: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let amount: Decimal
        let date: Date
    }

    private(set) var accounts: [Account]
    private(set) var lines: [UUID: [Line]] = [:]

    /// The AED account is the main Diro balance until Diraco Pay gives the real one.
    func balance(_ account: Account) -> Decimal {
        account.currency == .aed && account.remoteID == nil ? wallet.balance : account.balance
    }

    /// Connected: loads your accounts and beneficiaries from Diraco Pay. Sandbox: does nothing.
    func refresh() async {
        guard BankingAPI.isConnected else { return }
        if let remote = try? await BankingAPI.accounts() {
            let list = remote.compactMap { a -> Account? in
                guard let c = Currency(rawValue: a.currency) else { return nil }
                return Account(id: a.id, currency: c, name: a.name, iban: a.number,
                               balance: Decimal(string: a.balance.available) ?? 0, remoteID: a.id)
            }
            await MainActor.run { accounts = list.sorted { $0.currency == .aed && $1.currency != .aed }; changed() }
        }
        if let remote = try? await BankingAPI.beneficiaries() {
            let list = remote.compactMap { b -> Beneficiary? in
                guard let c = Currency(rawValue: b.currency) else { return nil }
                return Beneficiary(id: b.id, name: b.name, iban: b.iban ?? "", bic: b.bic ?? "", bank: b.bankName ?? "",
                                   country: b.countryCode, currency: c, screening: Self.screening(b.screeningStatus), remoteID: b.id)
            }
            await MainActor.run { beneficiaries = list; changed() }
        }
    }

    var canOpen: [Currency] { Currency.allCases.filter { c in !accounts.contains { $0.currency == c } } }

    /// Everything you have, in dirhams at the sample mid rate.
    var totalInAED: Decimal { accounts.reduce(0) { $0 + balance($1) * $1.currency.aedPerUnit } }

    var isVerified: Bool { ProfileStore.shared.verificationSummary.title == "Verified" }

    func openAccount(_ currency: Currency) async throws {
        guard isVerified else { throw MoneyError.needsVerification }
        let name = "\(currency.name) account"
        var account = Account(id: UUID(), currency: currency, name: name, iban: Self.sampleIBAN(), balance: 0)
        if BankingAPI.isConnected {
            let remote = try await mapped { try await BankingAPI.openAccount(currency: currency.rawValue, name: name) }
            account = Account(id: UUID(), currency: currency, name: remote.name, iban: remote.number,
                              balance: Decimal(string: remote.balance.available) ?? 0, remoteID: remote.id)
        }
        await MainActor.run {
            accounts.append(account)
            changed()
        }
    }

    // MARK: Exchange

    /// A rate held for 30 seconds: sell `sellAmount`, get `buyAmount`, after the spread and fee.
    struct Quote: Equatable {
        let id: UUID
        let sell: Currency
        let buy: Currency
        let sellAmount: Decimal
        let buyAmount: Decimal
        /// Units of `buy` for one unit of `sell`, after the spread.
        let rate: Decimal
        let fee: Decimal
        let expires: Date
        var isExpired: Bool { expires < Date() }
    }

    /// The spread on the sample rate: 0.5%.
    static let spread = Decimal(string: "0.005") ?? 0.005

    func quote(sell: Currency, buy: Currency, amount: Decimal) async throws -> Quote {
        guard sell != buy else { throw MoneyError.sameCurrency }
        if BankingAPI.isConnected {
            let q = try await mapped { try await BankingAPI.quote(sell: sell.rawValue, buy: buy.rawValue, amount: amount) }
            return Quote(id: q.id, sell: sell, buy: buy, sellAmount: Decimal(string: q.sellAmount) ?? amount,
                         buyAmount: Decimal(string: q.buyAmount) ?? 0, rate: Decimal(string: q.customerRate) ?? 0,
                         fee: Decimal(string: q.fee) ?? 0, expires: q.expiresAtUtc)
        }
        return sampleQuote(sell: sell, buy: buy, amount: amount)
    }

    func sampleQuote(sell: Currency, buy: Currency, amount: Decimal) -> Quote {
        let mid = sell.aedPerUnit / buy.aedPerUnit
        let rate = Self.round(mid * (1 - Self.spread), 4)
        return Quote(id: UUID(), sell: sell, buy: buy, sellAmount: amount, buyAmount: Self.round(amount * rate, 2),
                     rate: rate, fee: 0, expires: Date().addingTimeInterval(30))
    }

    /// Exchanges between two of your accounts. The same `key` twice does it once (a double tap, a retry).
    func exchange(_ q: Quote, key: UUID) async throws {
        guard !done.contains(key) else { return }
        guard !q.isExpired else { throw MoneyError.quoteExpired }
        guard let from = accounts.first(where: { $0.currency == q.sell }),
              let to = accounts.first(where: { $0.currency == q.buy }) else { throw MoneyError.sameCurrency }
        guard balance(from) >= q.sellAmount + q.fee else { throw MoneyError.notEnough }
        if BankingAPI.isConnected {
            guard let fromID = from.remoteID else { throw MoneyError.backend("Your accounts are still loading. Try again in a moment.") }
            _ = try await mapped {
                try await BankingAPI.transfer(type: "fx", from: fromID, toAccountNumber: to.iban, amount: q.sellAmount, quote: q.id,
                                              description: "Exchange \(q.sell.rawValue) to \(q.buy.rawValue)", idempotencyKey: key)
            }
        }
        await MainActor.run {
            done.insert(key)
            let title = "Exchanged \(q.sell.rawValue) → \(q.buy.rawValue)"
            post(-(q.sellAmount + q.fee), to: from, title: title, kind: .payment)
            post(q.buyAmount, to: to, title: title, kind: .topUp)
            changed()
        }
    }

    // MARK: Beneficiaries and transfers abroad

    enum Screening: String { case checking = "Being checked", cleared = "Checked", review = "Needs review" }

    struct Beneficiary: Identifiable, Equatable {
        let id: UUID
        let name: String
        let iban: String
        let bic: String
        let bank: String
        /// ISO country code, "DE".
        let country: String
        let currency: Currency
        var screening: Screening
        var remoteID: UUID? = nil

        var isAbroad: Bool { country != "AE" }
        var maskedIBAN: String {
            let clean = iban.filter { $0.isLetter || $0.isNumber }
            return "\(clean.prefix(4)) •••• \(clean.suffix(4))"
        }
        var initials: String {
            let parts = name.split(separator: " ")
            return String([parts.first?.first, parts.count > 1 ? parts.last?.first : nil].compactMap { $0 }).uppercased()
        }
    }

    static let countries: [(code: String, name: String, currency: Currency)] = [
        ("AE", "United Arab Emirates", .aed), ("DE", "Germany", .eur), ("NL", "Netherlands", .eur), ("FR", "France", .eur),
        ("GB", "United Kingdom", .gbp), ("US", "United States", .usd), ("IN", "India", .usd), ("PK", "Pakistan", .usd),
        ("EG", "Egypt", .usd), ("PH", "Philippines", .usd),
    ]

    static func countryName(_ code: String) -> String { countries.first { $0.code == code }?.name ?? code }

    /// UAE banks ask the reason for every transfer abroad.
    static let purposes = ["Family support", "Salary", "Rent", "Education", "Medical costs", "Goods and services",
                           "Savings or investment", "Gift", "Travel"]

    private(set) var beneficiaries: [Beneficiary]

    /// The backend screens every new beneficiary against sanctions lists before money can go to them.
    /// Sandbox: "Checked" after two seconds; a name with "test review" in it shows the "Needs review" path.
    func addBeneficiary(name: String, iban: String, bic: String, bank: String, country: String, currency: Currency) async throws {
        let cleanIBAN = iban.uppercased().filter { $0.isLetter || $0.isNumber }
        var b = Beneficiary(id: UUID(), name: name, iban: cleanIBAN, bic: bic.uppercased(), bank: bank, country: country,
                            currency: currency, screening: .checking)
        if BankingAPI.isConnected {
            let r = try await mapped {
                try await BankingAPI.addBeneficiary(name: name, iban: cleanIBAN, bic: b.bic, bankName: bank, country: country,
                                                    currency: currency.rawValue)
            }
            b.remoteID = r.id
            b.screening = Self.screening(r.screeningStatus)
        }
        let added = b
        await MainActor.run {
            beneficiaries.insert(added, at: 0)
            changed()
        }
        guard !BankingAPI.isConnected else { return }
        let review = name.lowercased().contains("test review")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, let i = self.beneficiaries.firstIndex(where: { $0.id == added.id }) else { return }
            self.beneficiaries[i].screening = review ? .review : .cleared
            if review {
                ProfileStore.shared.add(.security, "Beneficiary needs a review",
                                        "Our compliance team checks \(name) before you can send. This can take a working day.")
            }
            self.changed()
        }
    }

    func removeBeneficiary(_ id: UUID) {
        if BankingAPI.isConnected, let remote = beneficiaries.first(where: { $0.id == id })?.remoteID {
            Task { try? await BankingAPI.removeBeneficiary(remote) }
        }
        beneficiaries.removeAll { $0.id == id }
        changed()
    }

    /// What a transfer abroad costs: the amount they get, what you pay in your currency, the rate and the fee.
    struct AbroadQuote {
        let receive: Decimal
        let currency: Currency
        let pay: Decimal
        let fee: Decimal
        let rate: Decimal
        let from: Currency
    }

    /// Fixed sample fee per transfer abroad, in the sending currency's dirham value.
    static let abroadFeeAED: Decimal = 15

    func abroadQuote(receive: Decimal, in currency: Currency, from: Currency) -> AbroadQuote {
        let q = sampleQuote(sell: from, buy: currency, amount: 1)
        let rate = from == currency ? 1 : q.rate
        let pay = rate > 0 ? Self.round(receive / rate, 2) : 0
        let fee = Self.round(Self.abroadFeeAED / from.aedPerUnit, 2)
        return AbroadQuote(receive: receive, currency: currency, pay: pay, fee: fee, rate: rate, from: from)
    }

    /// Sends money to a beneficiary. Needs a verified identity and a cleared beneficiary. The same `key` twice sends once.
    func sendAbroad(to b: Beneficiary, from account: Account, quote q: AbroadQuote, purpose: String, note: String, key: UUID) async throws {
        guard !done.contains(key) else { return }
        guard isVerified else { throw MoneyError.needsVerification }
        guard b.screening == .cleared else { throw MoneyError.notCleared }
        guard balance(account) >= q.pay + q.fee else { throw MoneyError.notEnough }
        if BankingAPI.isConnected {
            guard let from = account.remoteID, let to = b.remoteID else { throw MoneyError.backend("Still loading. Try again in a moment.") }
            _ = try await mapped {
                try await BankingAPI.transfer(type: "external", from: from, beneficiary: to, amount: q.pay,
                                              description: note.isEmpty ? purpose : "\(purpose): \(note)", idempotencyKey: key)
            }
        }
        await MainActor.run {
            done.insert(key)
            post(-(q.pay + q.fee), to: account, title: "To \(b.name)",
                 detail: "\(q.currency.rawValue) \(wallet.amount(q.receive)) · \(purpose)", kind: .transfer)
            ProfileStore.shared.add(.outgoing, "\(q.currency.rawValue) \(wallet.amount(q.receive)) to \(b.name)",
                                    "On its way to \(b.bank), \(Self.countryName(b.country)). Usually 1–2 working days.")
            changed()
        }
    }

    // MARK: Scheduled and recurring payments

    enum Repeat: String, CaseIterable { case once = "Once", weekly = "Every week", monthly = "Every month", yearly = "Every year" }

    struct StandingOrder: Identifiable, Equatable {
        let id = UUID()
        let payee: String
        let payeeDetail: String
        let amount: Decimal
        let note: String
        let repeats: Repeat
        var next: Date
        /// Stop after this many payments; nil: until you cancel.
        let times: Int?
        var made = 0
        var paused = false

        var isScheduled: Bool { repeats == .once }
        var summary: String {
            if repeats == .once { return "On \(DateFormatter.localizedString(from: next, dateStyle: .medium, timeStyle: .none))" }
            let left = times.map { " · \($0 - made) left" } ?? ""
            return "\(repeats.rawValue) · next \(DateFormatter.localizedString(from: next, dateStyle: .medium, timeStyle: .none))\(left)"
        }
    }

    private(set) var orders: [StandingOrder]

    func addOrder(payee: String, detail: String, amount: Decimal, note: String, first: Date, repeats: Repeat, times: Int?) {
        orders.append(StandingOrder(payee: payee, payeeDetail: detail, amount: amount, note: note, repeats: repeats,
                                    next: Calendar.current.startOfDay(for: first), times: repeats == .once ? 1 : times))
        orders.sort { $0.next < $1.next }
        changed()
    }

    func setPaused(_ id: UUID, _ paused: Bool) {
        guard let i = orders.firstIndex(where: { $0.id == id }) else { return }
        orders[i].paused = paused
        changed()
    }

    func cancelOrder(_ id: UUID) {
        orders.removeAll { $0.id == id }
        changed()
    }

    /// Sandbox: makes the payments that are due (called when the app opens and when Payments shows).
    /// For real, the backend runs them on the day, with the same checks as any transfer.
    func runDueOrders() {
        let now = Date()
        var any = false
        for i in orders.indices where !orders[i].paused {
            while orders[i].next <= now, orders[i].times.map({ orders[i].made < $0 }) ?? true {
                let o = orders[i]
                guard wallet.balance >= o.amount else {
                    ProfileStore.shared.add(.reminder, "Payment to \(o.payee) not made",
                                            "There wasn't enough money for \(wallet.currency) \(wallet.amount(o.amount)). Add money and it's tried again tomorrow.")
                    orders[i].next = Calendar.current.date(byAdding: .day, value: 1, to: o.next) ?? o.next.addingTimeInterval(86_400)
                    break
                }
                wallet.book(-o.amount, title: "To \(o.payee)", detail: o.note.isEmpty ? o.repeats.rawValue : o.note, kind: .transfer, category: .transfers)
                ProfileStore.shared.add(.outgoing, "\(wallet.currency) \(wallet.amount(o.amount)) to \(o.payee)",
                                        o.isScheduled ? "Your scheduled payment was made." : "Your repeating payment was made.")
                orders[i].made += 1
                orders[i].next = Self.after(o.next, o.repeats)
                any = true
            }
        }
        let before = orders.count
        orders.removeAll { o in o.times.map { o.made >= $0 } ?? false }
        if any || orders.count != before { changed() }
    }

    private static func after(_ date: Date, _ r: Repeat) -> Date {
        let c = Calendar.current
        switch r {
        case .once: return date
        case .weekly: return c.date(byAdding: .weekOfYear, value: 1, to: date) ?? date
        case .monthly: return c.date(byAdding: .month, value: 1, to: date) ?? date
        case .yearly: return c.date(byAdding: .year, value: 1, to: date) ?? date
        }
    }

    // MARK: Direct debits

    /// A company you allowed to take money from your account (a mandate).
    struct DirectDebit: Identifiable, Equatable {
        let id = UUID()
        let creditor: String
        let what: String
        let reference: String
        let since: Date
        var lastAmount: Decimal
        var next: Date
        /// Refuse a collection above this; nil: no cap.
        var cap: Decimal?
        var isActive = true
    }

    private(set) var directDebits: [DirectDebit]
    /// Refuse every new mandate until switched off again.
    private(set) var blockNewDirectDebits = false

    func setCap(_ id: UUID, _ cap: Decimal?) {
        guard let i = directDebits.firstIndex(where: { $0.id == id }) else { return }
        directDebits[i].cap = cap
        changed()
    }

    /// The company can't collect any more. Payments already sent aren't taken back.
    func cancelDirectDebit(_ id: UUID) {
        guard let i = directDebits.firstIndex(where: { $0.id == id }) else { return }
        directDebits[i].isActive = false
        ProfileStore.shared.add(.security, "Direct debit cancelled", "\(directDebits[i].creditor) can no longer collect from your account.")
        changed()
    }

    func setBlockNewDirectDebits(_ on: Bool) {
        blockNewDirectDebits = on
        changed()
    }

    // MARK: Payment requests

    struct PaymentRequest: Identifiable, Equatable {
        enum Direction { case sent, received }
        enum Status: String { case waiting = "Waiting", paid = "Paid", declined = "Declined", cancelled = "Cancelled" }
        let id = UUID()
        let direction: Direction
        let person: String
        let amount: Decimal
        let note: String
        let date: Date
        var status: Status
    }

    private(set) var requests: [PaymentRequest]

    /// The link to send: your pay link with the amount filled in. Whoever has it can pay on the Diro site.
    func requestMoney(from person: String, amount: Decimal, note: String) -> (PaymentRequest, URL) {
        let r = PaymentRequest(direction: .sent, person: person, amount: amount, note: note, date: Date(), status: .waiting)
        requests.insert(r, at: 0)
        changed()
        return (r, DiroAccountService.shared.payURL(amount: amount))
    }

    func cancelRequest(_ id: UUID) { setStatus(id, .cancelled) }

    func declineRequest(_ id: UUID) { setStatus(id, .declined) }

    /// Pays a request someone sent you.
    func payRequest(_ id: UUID, key: UUID) throws {
        guard !done.contains(key) else { return }
        guard let r = requests.first(where: { $0.id == id }), r.status == .waiting else { return }
        guard wallet.balance >= r.amount else { throw MoneyError.notEnough }
        done.insert(key)
        wallet.book(-r.amount, title: "To \(r.person)", detail: r.note.isEmpty ? "Payment request" : r.note, kind: .transfer, category: .transfers)
        setStatus(id, .paid)
    }

    /// Sandbox: pretend the person paid your request.
    func simulatePaid(_ id: UUID) {
        guard let r = requests.first(where: { $0.id == id }), r.status == .waiting, r.direction == .sent else { return }
        wallet.book(r.amount, title: "From \(r.person)", detail: r.note.isEmpty ? "Payment request" : r.note, kind: .received)
        ProfileStore.shared.add(.incoming, "\(wallet.currency) \(wallet.amount(r.amount)) from \(r.person)", "They paid your request.")
        setStatus(id, .paid)
    }

    private func setStatus(_ id: UUID, _ s: PaymentRequest.Status) {
        guard let i = requests.firstIndex(where: { $0.id == id }) else { return }
        requests[i].status = s
        changed()
    }

    // MARK: Spending

    struct CategoryTotal: Identifiable {
        var id: WalletStore.Category { category }
        let category: WalletStore.Category
        let amount: Decimal
        let count: Int
    }

    /// Money that left in the month of `month`, per category, largest first. Moves between your own accounts don't count.
    func spending(inMonthOf month: Date) -> [CategoryTotal] {
        var totals: [WalletStore.Category: (Decimal, Int)] = [:]
        for t in wallet.transactions(inMonthOf: month) where t.amount < 0 && t.spendingCategory.isSpending {
            let c = totals[t.spendingCategory] ?? (0, 0)
            totals[t.spendingCategory] = (c.0 - t.amount, c.1 + 1)
        }
        return totals.map { CategoryTotal(category: $0.key, amount: $0.value.0, count: $0.value.1) }.sorted { $0.amount > $1.amount }
    }

    // MARK: Plumbing

    /// Idempotency keys already used: a confirm screen makes one key, so tapping twice or retrying pays once.
    /// The backend does the same with the `Idempotency-Key` header.
    private var done = Set<UUID>()

    private func post(_ amount: Decimal, to account: Account, title: String, detail: String? = nil, kind: WalletStore.Transaction.Kind) {
        if account.remoteID != nil {
            Task { await refresh() }    // the ledger at Diraco Pay is the record; load the new balances
            return
        }
        if account.currency == .aed {
            wallet.book(amount, title: title, detail: detail ?? "AED account", kind: kind,
                        category: kind == .transfer ? .transfers : .exchange)
        } else if let i = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[i].balance += amount
            lines[account.id, default: []].insert(Line(title: detail.map { "\(title) · \($0)" } ?? title, amount: amount, date: Date()), at: 0)
        }
    }

    private func mapped<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch BankingAPI.Failure.refused(let message) {
            throw MoneyError.backend(message)
        } catch BankingAPI.Failure.signedOut {
            throw MoneyError.backend("Please sign in again.")
        } catch {
            throw MoneyError.backend("Diraco Pay can't be reached. Nothing was sent; try again.")
        }
    }

    private static func screening(_ s: String) -> Screening {
        switch s.lowercased() {
        case "clear", "cleared", "passed", "approved": return .cleared
        case "pending", "checking", "screening": return .checking
        default: return .review
        }
    }

    static func round(_ value: Decimal, _ scale: Int) -> Decimal {
        var v = value
        var r = Decimal()
        NSDecimalRound(&r, &v, scale, .bankers)
        return r
    }

    private static func sampleIBAN() -> String {
        let digits = (0..<19).map { _ in String(Int.random(in: 0...9)) }.joined()
        return "AE\(Int.random(in: 10...99))" + digits
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private init() {
        let now = Date()
        let day: TimeInterval = 86_400
        let calendar = Calendar.current
        accounts = [
            Account(id: UUID(), currency: .aed, name: "Diro current account", iban: "AE070331234567890123456", balance: 0),
            Account(id: UUID(), currency: .eur, name: "Euro account", iban: "AE470331234567890123901", balance: 320),
        ]
        beneficiaries = [
            Beneficiary(id: UUID(), name: "Hans Becker", iban: "DE89370400440532013000", bic: "COBADEFFXXX", bank: "Sample Bank Berlin",
                        country: "DE", currency: .eur, screening: .cleared),
            Beneficiary(id: UUID(), name: "Emily Clarke", iban: "GB29NWBK60161331926819", bic: "NWBKGB2LXXX", bank: "Sample Bank London",
                        country: "GB", currency: .gbp, screening: .cleared),
            Beneficiary(id: UUID(), name: "Ahmed Hassan", iban: "AE580331234567897392", bic: "", bank: "Partner bank",
                        country: "AE", currency: .aed, screening: .cleared),
        ]
        let fifteenth = calendar.nextDate(after: now, matching: DateComponents(day: 15), matchingPolicy: .nextTime) ?? now.addingTimeInterval(7 * day)
        let saturday = calendar.nextDate(after: now, matching: DateComponents(weekday: 7), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3 * day)
        orders = [
            StandingOrder(payee: "Ahmed Hassan", payeeDetail: "AE58 •••• 7392", amount: 4_500, note: "Rent", repeats: .monthly,
                          next: calendar.startOfDay(for: fifteenth), times: nil),
            StandingOrder(payee: "Layla Mansoori", payeeDetail: "AE33 •••• 1180", amount: 100, note: "Pocket money", repeats: .weekly,
                          next: calendar.startOfDay(for: saturday), times: 10, made: 3),
        ]
        directDebits = [
            DirectDebit(creditor: "City Utilities", what: "Electricity and water", reference: "CU-2291-0047",
                        since: now.addingTimeInterval(-400 * day), lastAmount: 412.75, next: now.addingTimeInterval(23 * day), cap: 800),
            DirectDebit(creditor: "Falcon Mobile", what: "Phone plan", reference: "FM-883120",
                        since: now.addingTimeInterval(-200 * day), lastAmount: 199, next: now.addingTimeInterval(9 * day), cap: nil),
            DirectDebit(creditor: "FitLife Gym", what: "Membership", reference: "FL-55102",
                        since: now.addingTimeInterval(-90 * day), lastAmount: 250, next: now.addingTimeInterval(16 * day), cap: nil),
        ]
        requests = [
            PaymentRequest(direction: .received, person: "Fatima Noor", amount: 45, note: "Lunch on Thursday",
                           date: now.addingTimeInterval(-3 * 3600), status: .waiting),
            PaymentRequest(direction: .sent, person: "Omar Al Mansoori", amount: 120, note: "Concert tickets",
                           date: now.addingTimeInterval(-2 * day), status: .waiting),
            PaymentRequest(direction: .sent, person: "Layla Mansoori", amount: 75, note: "Dinner",
                           date: now.addingTimeInterval(-9 * day), status: .paid),
        ]
    }
}
