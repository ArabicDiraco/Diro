import DiroBanking
import UIKit

/// The people and companies you send bank transfers to, in the UAE and abroad. Each new one is screened
/// (sanctions lists) before money can go to them.
final class BeneficiariesViewController: AccountScreen {
    private let money = MoneyStore.shared

    init() { super.init(title: "Beneficiaries") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: Bank.symbol("plus", 17), style: .plain, target: self, action: #selector(addTapped))
        navigationItem.rightBarButtonItem?.accessibilityLabel = "Add a beneficiary"
    }

    override func render() {
        if !money.isVerified {
            let verify = BankButton("Verify my identity", icon: "icon-check-circle", size: 15)
            verify.addAction(UIAction { [weak self] _ in
                self?.navigationController?.pushViewController(VerificationViewController(), animated: true)
            }, for: .touchUpInside)
            add(PanelView(Bank.vstack([
                Bank.label("Transfers abroad need a verified identity", .bold, 15, color: Bank.amberText, lines: 0),
                Bank.label("You can add beneficiaries now and send once you're verified.", .regular, 13, color: Bank.amberText, style: .footnote, lines: 0),
                verify,
            ], spacing: 10), padding: 16, color: Bank.amber, radius: 16), 20)
        }
        let active = PaymentEngine.shared.active.count
        add(SoftGroup([AccountRow(icon: "icon-list", title: "Your transfers",
                                  detail: active > 0 ? "\(active) on the way · status and proof of payment" : "Status and proof of payment") { [weak self] in
            self?.navigationController?.pushViewController(TransfersListViewController(), animated: true)
        }]), 24)
        if money.beneficiaries.isEmpty {
            add(EmptyStateView(icon: "person.2", title: "No beneficiaries yet",
                               message: "Add the people and companies you pay by bank transfer, in the UAE or abroad."), 20)
        }
        let groups: [(String, [MoneyStore.Beneficiary])] = [
            ("ABROAD", money.beneficiaries.filter(\.isAbroad)),
            ("IN THE UAE", money.beneficiaries.filter { !$0.isAbroad }),
        ]
        for (title, list) in groups where !list.isEmpty {
            add(caption(title), 8)
            add(SoftGroup(list.map { b -> UIView in
                let pill: UIView
                switch b.screening {
                case .cleared: pill = MoneyUI.pill(b.currency.rawValue, Bank.text, .white)
                case .checking: pill = MoneyUI.pill("Being checked", Bank.amberText, Bank.amber)
                case .review: pill = MoneyUI.pill("Needs review", Bank.red, .white)
                }
                return AccountRow(icon: nil, title: b.name, detail: "\(b.maskedIBAN) · \(MoneyStore.countryName(b.country))", trailing: pill) { [weak self] in
                    self?.open(b)
                }
            }), 20)
        }
        let addButton = BankButton("Add a beneficiary", icon: "plus", style: .outline, size: 15)
        addButton.addTarget(self, action: #selector(addTapped), for: .touchUpInside)
        add(addButton, 12)
        add(MoneyUI.footnote("Every new beneficiary is checked against sanctions lists before you can send. \(MoneyUI.sandboxNote)"), 0)
    }

    private func open(_ b: MoneyStore.Beneficiary) {
        let sheet = UIAlertController(title: b.name, message: "\(b.bank) · \(MoneyStore.countryName(b.country))\nIBAN \(b.maskedIBAN)", preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Send money", style: .default) { [weak self] _ in
            self?.navigationController?.pushViewController(SendAbroadViewController(b.id), animated: true)
        })
        sheet.addAction(UIAlertAction(title: "Remove", style: .destructive) { _ in MoneyStore.shared.removeBeneficiary(b.id) })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(sheet, animated: true)
    }

    @objc private func addTapped() {
        navigationController?.pushViewController(AddBeneficiaryViewController(), animated: true)
    }
}

/// Name, country, IBAN, BIC/SWIFT, bank, currency.
final class AddBeneficiaryViewController: AccountScreen {
    private var country = "DE"
    private var currency = MoneyStore.Currency.eur
    private let name = MoneyUI.field("Full name, as at their bank", label: "Name")
    private let iban = MoneyUI.field("IBAN", label: "IBAN")
    private let bic = MoneyUI.field("BIC / SWIFT", label: "BIC or SWIFT code")
    private let bank = MoneyUI.field("Bank name", label: "Bank name")
    private let error = Bank.label("", .regular, 13, color: Bank.red, style: .footnote, lines: 0)
    private var saving = false

    init() {
        super.init(title: "New beneficiary")
        name.0.autocapitalizationType = .words
        iban.0.autocapitalizationType = .allCharacters
        bic.0.autocapitalizationType = .allCharacters
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        add(caption("NAME"), 8)
        add(name.1, 16)
        add(caption("COUNTRY OF THEIR BANK"), 8)
        add(MoneyUI.picker("Country", current: MoneyStore.countryName(country), options: MoneyStore.countries.map(\.name)) { [weak self] pick in
            guard let self = self, let c = MoneyStore.countries.first(where: { $0.name == pick }) else { return }
            self.country = c.code
            self.currency = c.currency
            self.redraw()
        }, 16)
        add(caption("ACCOUNT"), 8)
        add(iban.1, 8)
        if country != "AE" { add(bic.1, 8) }
        add(bank.1, 16)
        add(caption("THEY RECEIVE"), 8)
        add(MoneyUI.picker("Currency", current: currency.rawValue, options: MoneyStore.Currency.allCases.map(\.rawValue)) { [weak self] pick in
            self?.currency = MoneyStore.Currency(rawValue: pick) ?? .eur
            self?.redraw()
        }, 12)
        add(error, 12)
        let save = BankButton("Save and check", size: 16)
        save.addAction(UIAction { [weak self] _ in self?.save() }, for: .touchUpInside)
        add(save, 12)
        add(MoneyUI.footnote("We check the name against sanctions lists; that usually takes a moment. Only the last four digits are shown afterwards."), 0)
    }

    private func redraw() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    private func save() {
        let n = (name.0.text ?? "").trimmingCharacters(in: .whitespaces)
        let i = (iban.0.text ?? "").uppercased().filter { $0.isLetter || $0.isNumber }
        let b = (bic.0.text ?? "").uppercased().filter { $0.isLetter || $0.isNumber }
        let bankName = (bank.0.text ?? "").trimmingCharacters(in: .whitespaces)
        if n.split(separator: " ").count < 2 { error.text = "Enter their first and last name."; return }
        if !Self.isIBAN(i) { error.text = "That IBAN doesn't look right. Check it with them."; return }
        if !i.hasPrefix(country) { error.text = "This IBAN starts with \(i.prefix(2)), not \(country). Check the country."; return }
        if country != "AE", !BIC.isValid(b) { error.text = "A BIC / SWIFT code has 8 or 11 characters: 4 for the bank, 2 for the country, then letters or digits."; return }
        if country != "AE", let bc = BIC.country(b), bc != country { error.text = "This BIC is for a bank in \(MoneyStore.countryName(bc)), not \(MoneyStore.countryName(country))."; return }
        if bankName.isEmpty { error.text = "Enter the name of their bank."; return }
        guard !saving else { return }
        saving = true
        error.text = ""
        let (c, cur) = (country, currency)
        Task { [weak self] in
            do {
                try await MoneyStore.shared.addBeneficiary(name: n, iban: i, bic: b, bank: bankName, country: c, currency: cur)
                await MainActor.run { self?.navigationController?.popViewController(animated: true) }
            } catch {
                await MainActor.run {
                    self?.saving = false
                    self?.error.text = error.localizedDescription
                }
            }
        }
    }

    /// The IBAN check digits (ISO 13616, mod 97) and the length for the country (`DiroBanking.IBAN`, tested).
    static func isIBAN(_ s: String) -> Bool { IBAN.isValid(s) }
}

/// Send to a beneficiary: from which account, how much they get, how it travels (UAE instant, UAEFTS or SWIFT), who
/// pays the SWIFT charges, the rate, fee and arrival, and the purpose. After sending, the transfer's status page opens.
final class SendAbroadViewController: AccountScreen {
    private let beneficiaryID: UUID
    private var fromID: UUID?
    private var purpose = MoneyStore.purposes[0]
    private var rail: Rail?
    private var charges = Charges.sha
    private let amount = MoneyUI.field("0.00", keyboard: .decimalPad, label: "Amount they receive")
    private let note = MoneyUI.field("Reference for them (optional)", label: "Reference")
    private let railBox = Bank.vstack([], spacing: 0)
    private let summary = Bank.vstack([], spacing: 0)
    private let send = BankButton("Review and send", size: 16)
    /// One key per screen: tapping Send twice, or retrying after a lost connection, sends once.
    private let key = UUID()

    init(_ beneficiaryID: UUID) {
        self.beneficiaryID = beneficiaryID
        super.init(title: "Send money")
        amount.0.font = Bank.font(.heavy, 26)
        amount.0.addAction(UIAction { [weak self] _ in self?.updateSummary() }, for: .editingChanged)
        send.addAction(UIAction { [weak self] _ in self?.confirm() }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var beneficiary: MoneyStore.Beneficiary? { MoneyStore.shared.beneficiaries.first { $0.id == beneficiaryID } }
    private var from: MoneyStore.Account? {
        let money = MoneyStore.shared
        guard let b = beneficiary else { return nil }
        return money.accounts.first { $0.id == fromID }
            ?? money.accounts.first { $0.currency == b.currency } ?? money.accounts.first
    }

    /// The rails that fit, and the chosen one (the first, unless you picked another that still fits).
    private func rails() -> (options: [Rail], chosen: Rail) {
        guard let b = beneficiary else { return ([.swift], .swift) }
        let options = MoneyStore.shared.rails(for: b, receive: MoneyUI.amount(amount.0.text) ?? 0)
        let chosen = rail.flatMap { options.contains($0) ? $0 : nil } ?? options.first ?? .swift
        return (options, chosen)
    }

    override func render() {
        let money = MoneyStore.shared
        guard let b = beneficiary, let from = from else { return }
        add(SoftGroup([AccountRow(icon: nil, title: b.name, detail: "\(b.bank) · \(MoneyStore.countryName(b.country)) · \(b.maskedIBAN)", chevron: false)]), 20)
        add(caption("THEY RECEIVE (\(b.currency.rawValue))"), 8)
        add(amount.1, 16)
        add(caption("PAY FROM"), 8)
        let names = money.accounts.map { "\($0.name) · \(MoneyUI.money(money.balance($0), $0.currency))" }
        let current = "\(from.name) · \(MoneyUI.money(money.balance(from), from.currency))"
        add(MoneyUI.picker("Pay from", current: current, options: names) { [weak self] pick in
            guard let self = self, let i = names.firstIndex(of: pick) else { return }
            self.fromID = MoneyStore.shared.accounts[i].id
            self.redraw()
        }, 16)
        add(caption("HOW IT TRAVELS"), 8)
        add(railBox, 16)
        add(caption("PURPOSE OF THE PAYMENT"), 8)
        add(MoneyUI.picker("Purpose", current: purpose, options: MoneyStore.purposes) { [weak self] pick in
            self?.purpose = pick
            self?.redraw()
        }, 8)
        add(note.1, 20)
        add(summary, 20)
        add(send, 12)
        add(MoneyUI.footnote("UAE rules ask for the purpose of every transfer abroad. Large or unusual transfers can be held for a check. \(MoneyUI.sandboxNote)"), 0)
        updateSummary()
    }

    private func redraw() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    /// The rail choice (only when there's more than one) and, for SWIFT, who pays the charges.
    private func updateRails() {
        railBox.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let (options, chosen) = rails()
        var rows: [UIView] = options.map { r -> UIView in
            let price = TransferFee.price(rail: r, charges: charges)
            let cost = price.total == 0 ? "Free" : "AED \(store.amount(price.total))"
            let tick = UIImageView(image: Bank.symbol(r == chosen ? "checkmark.circle.fill" : "circle", 20))
            tick.tintColor = r == chosen ? Bank.blue : Bank.muted
            return AccountRow(icon: nil, title: r.title, detail: "\(r.arrival) · \(cost)", trailing: tick, chevron: false) { [weak self] in
                self?.rail = r
                self?.updateSummary()
            }
        }
        if chosen == .swift {
            rows.append(MoneyUI.picker("Charges", current: "\(charges.rawValue) · \(charges.title)",
                                       options: Charges.allCases.map { "\($0.rawValue) · \($0.title)" }) { [weak self] pick in
                self?.charges = Charges(rawValue: String(pick.prefix(3))) ?? .sha
                self?.updateSummary()
            })
            rows.append(Bank.label(charges.detail, .regular, 13, color: Bank.muted, style: .footnote, lines: 0))
        } else if options.count == 1, chosen == .uaefts {
            rows.append(Bank.label("Above AED \(store.amount(Rail.instantLimitAED)) UAE instant payments aren't possible; it goes by UAEFTS.",
                                   .regular, 13, color: Bank.muted, style: .footnote, lines: 0))
        }
        railBox.addArrangedSubview(SoftGroup(rows))
    }

    private func quote() -> MoneyStore.AbroadQuote? {
        guard let b = beneficiary, let from = from, let value = MoneyUI.amount(amount.0.text) else { return nil }
        return MoneyStore.shared.abroadQuote(receive: value, in: b.currency, from: from.currency, rail: rails().chosen, charges: charges)
    }

    private func updateSummary() {
        updateRails()
        summary.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let q = quote() else {
            send.isEnabled = false
            return
        }
        var lines: [(String, String)] = [
            ("They receive", MoneyUI.money(q.receive, q.currency) + (q.charges == .ben && q.rail == .swift ? " less their banks' fees" : "")),
            ("Rate", q.from == q.currency ? "Same currency" : "1 \(q.from.rawValue) = \(q.rate) \(q.currency.rawValue)"),
            ("Amount", MoneyUI.money(q.pay, q.from)),
            ("Fee", q.fee == 0 ? "Free" : MoneyUI.money(q.fee, q.from)),
            ("You pay", MoneyUI.money(q.total, q.from)),
            ("Arrives", q.rail.arrival),
        ]
        if let from = from, MoneyStore.shared.balance(from) < q.total {
            lines.append(("Available", MoneyUI.money(MoneyStore.shared.balance(from), from.currency)))
        }
        summary.addArrangedSubview(SoftGroup(lines.map { line -> UIView in
            let value = Bank.label(line.1, .bold, 14, color: Bank.text, lines: 2)
            return AccountRow(icon: nil, title: line.0, trailing: value, chevron: false)
        }))
        send.isEnabled = true
    }

    private func confirm() {
        let money = MoneyStore.shared
        guard let b = beneficiary, let from = from, let q = quote() else { return }
        let text = (note.0.text ?? "").trimmingCharacters(in: .whitespaces)
        view.endEditing(true)
        let a = UIAlertController(title: "Send \(MoneyUI.money(q.receive, q.currency))?",
                                  message: "To \(b.name) by \(q.rail.title).\nYou pay \(MoneyUI.money(q.total, q.from)), fee included. \(q.rail.arrival).",
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Not now", style: .cancel))
        a.addAction(UIAlertAction(title: "Send", style: .default) { [weak self] _ in
            guard let self = self else { return }
            CallGuard.check(on: self, highRisk: CallGuard.isHighRisk(amount: q.total, abroad: true), cancelled: { [weak self] in
                self?.navigationController?.popViewController(animated: true)
            }) { [weak self] in
                guard let self = self else { return }
                MoneyUI.confirm("Send \(MoneyUI.money(q.receive, q.currency)) to \(b.name)", on: self) { [weak self] in
                    guard let self = self else { return }
                    self.send.isEnabled = false
                    Task {
                        do {
                            let id = try await money.sendAbroad(to: b, from: from, quote: q, purpose: self.purpose, note: text, key: self.key)
                            await MainActor.run { self.showStatus(id) }
                        } catch {
                            await MainActor.run {
                                self.send.isEnabled = true
                                MoneyUI.errorAlert(error, on: self)
                            }
                        }
                    }
                }
            }
        })
        present(a, animated: true)
    }

    /// Replaces this screen with the transfer's status page, so Back goes to the beneficiaries.
    private func showStatus(_ id: UUID) {
        guard let nav = navigationController else { return }
        var stack = nav.viewControllers
        stack.removeLast()
        stack.append(TransferStatusViewController(id))
        nav.setViewControllers(stack, animated: true)
    }
}
