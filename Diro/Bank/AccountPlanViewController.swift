import DiroBanking
import UIKit

// Account plan and fees: your plan, its monthly fee, the next billing date, past payments with their
// invoices, and changing plan. Every price, feature and term comes from Diraco Pay
// (`…/billing`); nothing about pricing is written in the app. In the sandbox there is no plan to show.

enum BillingText {
    static func fee(_ amount: String?, _ currency: String) -> String {
        guard let amount = amount else { return "Price agreed with you" }
        return Amounts.fromWire(amount) == 0 ? "Free" : "\(currency) \(amount) / month"
    }

    static func date(_ text: String?) -> String {
        guard let day = BillingDTO.day(text) else { return text ?? "—" }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: day)
    }

    static func subscription(_ status: String) -> (String, UIColor, UIColor) {
        switch status {
        case "active": return ("Active", Bank.green, Bank.greenSoft)
        case "pending_review": return ("Waiting for review", Bank.amberText, Bank.amber)
        case "pending_activation": return ("Starts when your account is ready", Bank.amberText, Bank.amber)
        default: return ("Ended", Bank.muted, Bank.panel)
        }
    }

    static func invoice(_ status: String) -> (String, UIColor, UIColor) {
        switch status {
        case "paid": return ("Paid", Bank.green, Bank.greenSoft)
        case "pending": return ("Due", Bank.amberText, Bank.amber)
        case "failed": return ("Not taken yet", Bank.amberText, Bank.amber)
        case "overdue": return ("Overdue", Bank.red, Bank.amber)
        case "waived": return ("Waived", Bank.muted, Bank.panel)
        default: return ("Cancelled", Bank.muted, Bank.panel)
        }
    }

    /// "Business Pro · AED 99.00": one line for a plan in a list.
    static func planLine(_ plan: BillingDTO.Plan) -> String {
        "\(plan.name) · \(fee(plan.monthlyFee, plan.currency))"
    }
}

/// The hub: Account → Account plan & fees.
final class AccountPlanViewController: AccountScreen {
    private var overview: BillingDTO.Overview?
    private var loading = false
    private var failure: String?

    init() { super.init(title: "Account plan & fees") }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        load()
    }

    func load() {
        guard BankingAPI.isConnected else { return }
        loading = true
        rerender()
        Task { @MainActor in
            do {
                overview = try await BankingAPI.billing()
                failure = nil
            } catch {
                failure = ErrorText.message(for: error)
            }
            loading = false
            rerender()
        }
    }

    private func rerender() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    override func render() {
        guard BankingAPI.isConnected else {
            add(PanelView(Bank.vstack([
                Bank.label("Your plan comes from Diraco Pay", .bold, 16, color: Bank.text, lines: 0),
                Bank.label("Plans, monthly fees and invoices are shown once Diro is connected to your Diraco Pay account. Diro never shows sample prices.",
                           .regular, 14, color: Bank.muted, lines: 0),
            ], spacing: 6)), 16)
            add(SandboxBanner(), 0)
            return
        }
        if loading && overview == nil {
            add(MoneyUI.footnote("Loading your plan…"), 0)
            return
        }
        if let failure = failure, overview == nil {
            add(PanelView(Bank.label(failure, .regular, 14, color: Bank.amberText, lines: 0), color: Bank.amber), 12)
            let retry = BankButton("Try again", style: .outline)
            retry.addAction(UIAction { [weak self] _ in self?.load() }, for: .touchUpInside)
            add(retry, 0)
            return
        }
        guard let overview = overview else { return }

        guard let sub = overview.subscription else {
            add(PanelView(Bank.vstack([
                Bank.label("No account plan yet", .bold, 18, color: Bank.text),
                Bank.label("Choose a plan to see what it includes and what it costs before you agree.", .regular, 14, color: Bank.muted, lines: 0),
            ], spacing: 6)), 16)
            let choose = BankButton("Choose a plan")
            choose.addAction(UIAction { [weak self] _ in self?.openPlans(change: false) }, for: .touchUpInside)
            add(choose, 0)
            return
        }

        // The plan
        let status = BillingText.subscription(sub.status)
        let head = Bank.hstack([Bank.label(sub.plan.name, .heavy, 22, color: Bank.text, style: .title2, lines: 0), UIView(),
                                MoneyUI.pill(status.0, status.1, status.2)], spacing: 8)
        var planLines: [UIView] = [
            head,
            Bank.label(BillingText.fee(sub.monthlyFee, sub.plan.currency), .bold, 17, color: Bank.text),
        ]
        if sub.status == "active", let next = sub.nextBillingDate, Amounts.fromWire(sub.monthlyFee) != 0 {
            planLines.append(Bank.label("Next payment on \(BillingText.date(next))", .regular, 14, color: Bank.muted))
        }
        if let discount = sub.activeDiscount {
            planLines.append(Bank.label(discount, .semibold, 13, color: Bank.green, lines: 0))
        }
        add(PanelView(Bank.vstack(planLines, spacing: 6)), 12)

        if let pending = sub.pendingPlan {
            let text = "\(pending) starts on \(BillingText.date(sub.pendingFrom))" + (sub.pendingFee.map { " · \(BillingText.fee($0, sub.plan.currency))" } ?? "")
            let keep = UIButton(type: .system)
            keep.setAttributedTitle(NSAttributedString(string: "Keep \(sub.plan.name)", attributes: [.font: Bank.font(.semibold, 14), .foregroundColor: Bank.blue]), for: .normal)
            keep.contentHorizontalAlignment = .leading
            keep.addAction(UIAction { [weak self] _ in self?.cancelChange() }, for: .touchUpInside)
            add(PanelView(Bank.vstack([Bank.label(text, .semibold, 14, color: Bank.text, lines: 0), keep], spacing: 4), padding: 14, color: Bank.blueSoft, radius: 12), 12)
        }

        // Money due
        if let due = overview.amountDue, Amounts.fromWire(due) ?? 0 > 0 {
            var lines: [UIView] = [Bank.label("\(sub.plan.currency) \(due) to pay", .bold, 16, color: Bank.amberText)]
            lines += overview.notes.map { Bank.label($0, .regular, 13, color: Bank.amberText, style: .footnote, lines: 0) }
            add(PanelView(Bank.vstack(lines, spacing: 4), color: Bank.amber), 8)
            if let oldest = overview.invoices.filter(\.isPayable).min(by: { $0.billingDate < $1.billingDate }) {
                let pay = BankButton("Pay \(oldest.currency) \(oldest.amount) now")
                pay.addAction(UIAction { [weak self] _ in self?.pay(oldest) }, for: .touchUpInside)
                add(pay, 20)
            }
        } else {
            for note in overview.notes { add(MoneyUI.footnote(note), 8) }
            add(UIView(), 12)
        }

        let change = BankButton(sub.status == "active" ? "Upgrade or change plan" : "See other plans", style: .outline)
        change.addAction(UIAction { [weak self] _ in self?.openPlans(change: true) }, for: .touchUpInside)
        add(change, 24)

        // Included
        add(caption("INCLUDED IN YOUR PLAN"), 8)
        add(SoftGroup(sub.plan.features.map { f in
            AccountRow(icon: "icon-check-circle", title: f.label, chevron: false)
        }), 24)

        // Payments
        add(caption("PREVIOUS PAYMENTS"), 8)
        if overview.invoices.isEmpty {
            add(MoneyUI.footnote(Amounts.fromWire(sub.monthlyFee) == 0
                ? "This plan is free: nothing is ever taken."
                : "Your first monthly payment is on \(BillingText.date(sub.nextBillingDate)). The first month is included."), 24)
        } else {
            add(SoftGroup(overview.invoices.map { inv in
                let s = BillingText.invoice(inv.status)
                let trailing = Bank.vstack([Bank.label("\(inv.currency) \(inv.amount)", .bold, 14, color: Bank.text),
                                            MoneyUI.pill(s.0, s.1, s.2)], spacing: 4, alignment: .trailing)
                return AccountRow(icon: "doc.text", title: "\(inv.planName) · \(BillingText.date(inv.billingDate))",
                                  detail: inv.reference, trailing: trailing) { [weak self] in self?.invoiceActions(inv) }
            }), 24)
        }
        add(MoneyUI.footnote("Fees are taken from your AED account on the billing day, never more than your balance. No overdraft and no late fees."), 0)
    }

    private func openPlans(change: Bool) {
        navigationController?.pushViewController(PlanPickerViewController(change: change, current: overview?.subscription?.plan.key), animated: true)
    }

    private func invoiceActions(_ inv: BillingDTO.Invoice) {
        let sheet = UIAlertController(title: "\(inv.planName) · \(inv.period)", message: inv.reference, preferredStyle: .actionSheet)
        if inv.isPayable {
            sheet.addAction(UIAlertAction(title: "Pay \(inv.currency) \(inv.amount) now", style: .default) { [weak self] _ in self?.pay(inv) })
        }
        sheet.addAction(UIAlertAction(title: "Download invoice", style: .default) { [weak self] _ in self?.download(inv) })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        present(sheet, animated: true)
    }

    private func pay(_ inv: BillingDTO.Invoice) {
        MoneyUI.confirm("Pay \(inv.currency) \(inv.amount) for \(inv.planName)", on: self) { [weak self] in
            Task { @MainActor in
                do {
                    let paid = try await BankingAPI.payInvoice(inv.id)
                    self?.notice(paid.status == "paid" ? "Paid" : "Not paid", paid.status == "paid"
                                 ? "\(paid.currency) \(paid.amount) was taken from your AED account."
                                 : "The fee couldn't be taken. Add money to your AED account and try again.")
                    self?.load()
                } catch {
                    guard let self = self else { return }
                    MoneyUI.errorAlert(error, on: self)
                }
            }
        }
    }

    private func download(_ inv: BillingDTO.Invoice) {
        Task { @MainActor in
            do {
                let data = try await BankingAPI.invoiceDocument(inv.id)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("Invoice-\(inv.reference).html")
                try data.write(to: url, options: .atomic)
                share([url], from: view)
            } catch {
                MoneyUI.errorAlert(error, on: self)
            }
        }
    }

    private func cancelChange() {
        Task { @MainActor in
            do {
                overview = try await BankingAPI.cancelPlanChange()
                rerender()
            } catch {
                MoneyUI.errorAlert(error, on: self)
            }
        }
    }
}

/// The plans this customer can choose, with prices from the server.
final class PlanPickerViewController: AccountScreen {
    private let change: Bool
    private let current: String?
    private var plans: [BillingDTO.Plan] = []
    private var failure: String?
    private var loaded = false

    init(change: Bool, current: String?) {
        self.change = change
        self.current = current
        super.init(title: "Choose a plan")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { @MainActor in
            do { plans = try await BankingAPI.billingPlans().sorted { $0.sortOrder < $1.sortOrder } } catch { failure = ErrorText.message(for: error) }
            loaded = true
            content.arrangedSubviews.forEach { $0.removeFromSuperview() }
            render()
        }
    }

    override func render() {
        guard loaded else { add(MoneyUI.footnote("Loading plans…"), 0); return }
        if let failure = failure { add(PanelView(Bank.label(failure, .regular, 14, color: Bank.amberText, lines: 0), color: Bank.amber), 0); return }
        if change { add(MoneyUI.footnote("A new plan starts on your next billing date, so you never pay twice in one month."), 16) }
        for plan in plans {
            let name = Bank.label(plan.name, .bold, 17, color: Bank.text, lines: 0)
            let fee = Bank.label(BillingText.fee(plan.monthlyFee, plan.currency), .semibold, 15, color: Bank.text)
            let features = Bank.label(plan.features.prefix(5).map(\.label).joined(separator: " · "), .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
            var lines: [UIView] = [Bank.hstack([name, UIView(), fee], spacing: 8, alignment: .firstBaseline), features]
            if plan.key == current { lines.insert(MoneyUI.pill("Your plan", Bank.green, Bank.greenSoft), at: 0) }
            if plan.requiresReview { lines.append(Bank.label("Price agreed with you after a review", .regular, 12, color: Bank.amberText, style: .caption1)) }
            let panel = PanelView(Bank.vstack(lines, spacing: 6), padding: 16, color: Bank.panel, radius: 16)
            panel.isAccessibilityElement = true
            panel.accessibilityLabel = BillingText.planLine(plan)
            panel.accessibilityTraits = .button
            if plan.key != current {
                panel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
                panel.tag = plans.firstIndex(of: plan) ?? 0
            }
            add(panel, 10)
        }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let i = g.view?.tag, plans.indices.contains(i) else { return }
        navigationController?.pushViewController(PlanQuoteViewController(plan: plans[i].key, change: change), animated: true)
    }
}

/// Everything about one plan before agreeing: the fee, when it is taken, what's included and the terms.
final class PlanQuoteViewController: AccountScreen {
    private let planKey: String
    private let change: Bool
    private var quote: BillingDTO.Quote?
    private var failure: String?
    private let agreeTerms = UISwitch()
    private let agreeCollection = UISwitch()
    private let confirm = BankButton("Agree and choose this plan")

    init(plan: String, change: Bool) {
        planKey = plan
        self.change = change
        super.init(title: "Plan details")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        load()
    }

    private func load() {
        Task { @MainActor in
            do { quote = try await BankingAPI.billingQuote(plan: planKey); failure = nil } catch { failure = ErrorText.message(for: error) }
            content.arrangedSubviews.forEach { $0.removeFromSuperview() }
            render()
        }
    }

    override func render() {
        if let failure = failure { add(PanelView(Bank.label(failure, .regular, 14, color: Bank.amberText, lines: 0), color: Bank.amber), 0); return }
        guard let q = quote else { add(MoneyUI.footnote("Loading…"), 0); return }
        let plan = q.plan
        add(Bank.label(plan.name, .heavy, 26, color: Bank.text, style: .title1, lines: 0), 4)
        add(Bank.label(BillingText.fee(q.monthlyFee, plan.currency), .bold, 18, color: Bank.text), 16)

        var facts: [(String, String)] = []
        if q.isChange, let currentPlan = q.currentPlan {
            facts.append(("Now", "\(currentPlan) · \(BillingText.fee(q.currentFee, plan.currency))"))
            facts.append(("Starts", BillingText.date(q.effectiveFrom)))
        }
        if let first = q.firstBillingDate { facts.append(("First payment", BillingText.date(first))) }
        facts.append(("Billed", q.billingFrequency == "monthly" ? "Every month" : q.billingFrequency))
        add(SoftGroup(facts.map { AccountRow(icon: nil, title: $0.0, trailing: Bank.label($0.1, .bold, 14, color: Bank.text, lines: 2), chevron: false) }), 16)
        for note in q.notes { add(MoneyUI.footnote(note), 8) }
        add(UIView(), 12)

        add(caption("INCLUDED"), 8)
        add(SoftGroup(plan.features.map { AccountRow(icon: "icon-check-circle", title: $0.label, chevron: false) }), 20)
        if let conditions = plan.conditions, !conditions.isEmpty {
            add(caption("CONDITIONS"), 8)
            add(MoneyUI.footnote(conditions), 20)
        }
        add(caption("FEES AND TERMS"), 8)
        let order = ["billingFrequency", "firstBilling", "collection", "cardIssuance", "internationalTransfers", "currencyConversion", "taxes", "changes"]
        let titles = ["billingFrequency": "Billing", "firstBilling": "First payment", "collection": "How it's paid", "cardIssuance": "Cards",
                      "internationalTransfers": "Transfers abroad", "currencyConversion": "Currency exchange", "taxes": "VAT", "changes": "Changing plan"]
        let keys = order.filter { plan.disclosures[$0] != nil } + plan.disclosures.keys.filter { !order.contains($0) }.sorted()
        add(SoftGroup(keys.map { k in
            AccountRow(icon: nil, title: titles[k] ?? k, detail: plan.disclosures[k], chevron: false)
        }), 20)

        agreeTerms.onTintColor = Bank.blue
        agreeCollection.onTintColor = Bank.blue
        agreeTerms.accessibilityLabel = "I agree to this plan, its fees and terms"
        agreeCollection.accessibilityLabel = "Take the monthly fee from my AED account automatically"
        // Same identifier: a re-render replaces the action instead of adding another.
        for s in [agreeTerms, agreeCollection] {
            s.addAction(UIAction(identifier: .init("plan.agree")) { [weak self] _ in self?.refreshConfirm() }, for: .valueChanged)
        }
        add(SoftGroup([
            AccountRow(icon: nil, title: "I agree to this plan, its fees and terms", trailing: agreeTerms, chevron: false),
            AccountRow(icon: nil, title: "Take the monthly fee from my AED account automatically", trailing: agreeCollection, chevron: false),
        ]), 16)
        if plan.requiresReview {
            add(MoneyUI.footnote("Diraco Pay reviews this plan and agrees the price with you before it starts. Nothing is taken until then."), 12)
        }
        confirm.addAction(UIAction(identifier: .init("plan.choose")) { [weak self] _ in self?.choose() }, for: .touchUpInside)
        add(confirm, 0)
        refreshConfirm()
    }

    private func refreshConfirm() {
        confirm.isEnabled = agreeTerms.isOn && agreeCollection.isOn
    }

    private func choose() {
        guard let q = quote else { return }
        confirm.isEnabled = false
        MoneyUI.confirm("Choose \(q.plan.name)", on: self) { [weak self] in
            guard let self = self else { return }
            Task { @MainActor in
                do {
                    _ = try await BankingAPI.choosePlan(q.plan.key, pricingVersion: q.plan.pricingVersion, change: self.change)
                    if let nav = self.navigationController,
                       let hub = nav.viewControllers.first(where: { $0 is AccountPlanViewController }) as? AccountPlanViewController {
                        hub.load()
                        nav.popToViewController(hub, animated: true)
                    } else {
                        self.navigationController?.popViewController(animated: true)
                    }
                } catch {
                    // A new price since the quote: show the new one; nothing was agreed.
                    MoneyUI.errorAlert(error, on: self)
                    self.load()
                }
            }
        }
    }
}
