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
        if country != "AE", !(b.count == 8 || b.count == 11) { error.text = "A BIC / SWIFT code has 8 or 11 letters and digits."; return }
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

    /// The IBAN check digits (ISO 13616, mod 97).
    static func isIBAN(_ s: String) -> Bool {
        guard s.count >= 15, s.count <= 34 else { return false }
        let moved = s.dropFirst(4) + s.prefix(4)
        var rest = 0
        for ch in moved {
            guard let v = ch.isNumber ? ch.wholeNumberValue : (ch.isLetter ? Int(ch.asciiValue ?? 0) - 55 : nil) else { return false }
            for digit in String(v) { rest = (rest * 10 + (digit.wholeNumberValue ?? 0)) % 97 }
        }
        return rest == 1
    }
}

/// Send to a beneficiary: from which account, how much they get, the rate, fee and arrival, and the purpose.
final class SendAbroadViewController: AccountScreen {
    private let beneficiaryID: UUID
    private var fromID: UUID?
    private var purpose = MoneyStore.purposes[0]
    private let amount = MoneyUI.field("0.00", keyboard: .decimalPad, label: "Amount they receive")
    private let note = MoneyUI.field("Reference for them (optional)", label: "Reference")
    private let summary = Bank.vstack([], spacing: 0)
    private let send = BankButton("Send", size: 16)
    private let key = UUID()

    init(_ beneficiaryID: UUID) {
        self.beneficiaryID = beneficiaryID
        super.init(title: "Send abroad")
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

    private func updateSummary() {
        summary.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let b = beneficiary, let from = from, let value = MoneyUI.amount(amount.0.text) else {
            send.isEnabled = false
            return
        }
        let q = MoneyStore.shared.abroadQuote(receive: value, in: b.currency, from: from.currency)
        let lines: [(String, String)] = [
            ("They receive", MoneyUI.money(q.receive, q.currency)),
            ("Rate", q.from == q.currency ? "Same currency" : "1 \(q.from.rawValue) = \(q.rate) \(q.currency.rawValue)"),
            ("Fee", MoneyUI.money(q.fee, q.from)),
            ("You pay", MoneyUI.money(q.pay + q.fee, q.from)),
            ("Arrives", b.isAbroad ? "In 1–2 working days" : "Today"),
        ]
        summary.addArrangedSubview(SoftGroup(lines.map { line -> UIView in
            let value = Bank.label(line.1, .bold, 14, color: Bank.text)
            return AccountRow(icon: nil, title: line.0, trailing: value, chevron: false)
        }))
        send.isEnabled = true
    }

    private func confirm() {
        let money = MoneyStore.shared
        guard let b = beneficiary, let from = from, let value = MoneyUI.amount(amount.0.text) else { return }
        let q = money.abroadQuote(receive: value, in: b.currency, from: from.currency)
        let text = (note.0.text ?? "").trimmingCharacters(in: .whitespaces)
        view.endEditing(true)
        MoneyUI.confirm("Send \(MoneyUI.money(q.receive, q.currency)) to \(b.name)") { [weak self] in
            guard let self = self else { return }
            Task {
                do {
                    try await money.sendAbroad(to: b, from: from, quote: q, purpose: self.purpose, note: text, key: self.key)
                    await MainActor.run {
                        let a = UIAlertController(title: "On its way",
                                                  message: "\(MoneyUI.money(q.receive, q.currency)) to \(b.name). You'll get a notification when it arrives.",
                                                  preferredStyle: .alert)
                        a.addAction(UIAlertAction(title: "Done", style: .default) { _ in self.navigationController?.popViewController(animated: true) })
                        self.present(a, animated: true)
                    }
                } catch {
                    await MainActor.run { MoneyUI.errorAlert(error, on: self) }
                }
            }
        }
    }
}
