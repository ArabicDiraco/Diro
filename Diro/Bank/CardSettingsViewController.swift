import UIKit

/// Everything for one card: freeze or unfreeze, show the card details (after Face ID), change the PIN,
/// where it may be used (online, abroad, contactless, cash), limits, and replace a lost card.
/// Sandbox: the card number is a sample and the PIN is never kept, only when it was changed.
final class CardSettingsViewController: AccountScreen {
    private let cardID: UUID
    private var revealed = false
    private var hideTimer: Timer?

    init(cardID: UUID) {
        self.cardID = cardID
        super.init(title: "Card")
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        hideDetails()
    }

    private var card: WalletStore.Card? { store.cards.first { $0.id == cardID } }

    override func render() {
        guard let card = card else {
            add(Bank.label("This card was replaced.", .regular, 15, color: Bank.muted), 0)
            return
        }
        title = card.name

        let cardView = PaymentCardView(card: card)
        cardView.heightAnchor.constraint(equalTo: cardView.widthAnchor, multiplier: 0.6).isActive = true
        add(cardView, 16)

        if revealed {
            add(detailsPanel(card), 16)
        } else {
            let show = BankButton("Show card details", icon: "icon-card", style: .outline, size: 15)
            show.addAction(UIAction { [weak self] _ in self?.reveal() }, for: .touchUpInside)
            add(show, 16)
        }

        let freeze = toggle(card.isLocked, label: "Freeze card") { [weak self] on in
            guard let self = self, let c = self.card, c.isLocked != on else { return }
            self.store.toggleLock(c.id)
            ProfileStore.shared.add(.card, on ? "Card frozen" : "Card unfrozen", "\(c.name) •••• \(c.last4).")
        }
        add(SoftGroup([
            AccountRow(icon: card.isLocked ? "lock" : "lock.open", title: card.isLocked ? "Frozen" : "Freeze card",
                       detail: card.isLocked ? "Nothing can be paid with this card" : "Stop payments for now; unfreeze any time",
                       trailing: freeze, chevron: false),
        ]), 28)

        add(caption("WHERE IT WORKS"), 8)
        add(SoftGroup([
            settingRow("icon-link", "Online payments", "Shops and apps on the internet", card.allowsOnline, .online),
            settingRow("icon-bank", "International payments", "In shops and online outside the UAE", card.allowsInternational, .international),
            settingRow("wave.3.right", "Contactless", "Tap to pay in shops", card.allowsContactless, .contactless),
            settingRow("banknote", "Cash withdrawals", "At cash machines", card.allowsCashWithdrawals, .cash),
        ]), 28)

        let pinDetail = card.pinChanged.map { "Changed \(DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none))" }
            ?? "Choose a new 4-digit PIN"
        add(caption("MANAGE"), 8)
        if card.isVirtual {
            // Virtual cards have no PIN and nothing to replace: delete one and make another.
            let limit = card.monthlyLimit.map { "\(store.currency) \(store.amount($0)) a month" } ?? "No limit of its own"
            add(SoftGroup([
                AccountRow(icon: "icon-sandbox", title: "Spending limit", detail: limit, chevron: false),
                AccountRow(icon: "icon-close", title: "Delete card", detail: "The number stops working for good") { [weak self] in
                    self?.delete(card)
                },
            ]), 0)
            return
        }
        add(SoftGroup([
            AccountRow(icon: "lock", title: "Change PIN", detail: pinDetail) { [weak self] in
                AppLock.confirm("Change your card PIN") {
                    self?.navigationController?.pushViewController(ChangePINViewController(cardID: card.id), animated: true)
                }
            },
            AccountRow(icon: "icon-sandbox", title: "Limits", detail: "How much per day") { [weak self] in
                self?.navigationController?.pushViewController(LimitsViewController(), animated: true)
            },
            AccountRow(icon: "icon-card-plus", title: "Replace card", detail: "Lost, stolen or damaged") { [weak self] in
                self?.replace(card)
            },
        ]), 0)
    }

    private func delete(_ card: WalletStore.Card) {
        let a = UIAlertController(title: "Delete \(card.name)?",
                                  message: "Shops that saved this number can't charge it any more. Subscriptions on it will fail.",
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Keep", style: .cancel))
        a.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
            WalletStore.shared.deleteCard(card.id)
            ProfileStore.shared.add(.card, "Virtual card deleted", "\(card.name) •••• \(card.last4) no longer works.")
            self?.navigationController?.popViewController(animated: true)
        })
        present(a, animated: true)
    }

    // MARK: Card details

    private func detailsPanel(_ card: WalletStore.Card) -> UIView {
        // A sample number in the sandbox; for real it comes from the card issuer, only after Face ID.
        let number = "1234 5678 9012 \(card.last4)"
        let copy = SmallButton("Copy") { b in
            UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: number.replacingOccurrences(of: " ", with: "")]],
                                          options: [.expirationDate: Date().addingTimeInterval(60), .localOnly: true])
            b.configuration?.attributedTitle = AttributedString("Copied", attributes: AttributeContainer([.font: Bank.font(.semibold, 13, .footnote)]))
        }
        let rows: [UIView] = [
            AccountRow(icon: nil, title: number, detail: "Card number", trailing: copy),
            AccountRow(icon: nil, title: card.expiry, detail: "Valid until"),
            AccountRow(icon: nil, title: "123", detail: "Security code (CVV)"),
        ]
        let hide = SmallButton("Hide") { [weak self] _ in self?.hideDetails() }
        let note = Bank.label("Hidden again in 30 seconds. Copied numbers are removed after a minute. Sandbox sample number.",
                              .regular, 12, color: Bank.muted, style: .caption1, lines: 0)
        return Bank.vstack([SoftGroup(rows), Bank.hstack([note, hide], spacing: 12)], spacing: 8)
    }

    private func reveal() {
        AppLock.confirm("Show your card details") { [weak self] in
            guard let self = self else { return }
            self.revealed = true
            self.rebuild()
            self.hideTimer?.invalidate()
            self.hideTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in self?.hideDetails() }
        }
    }

    private func hideDetails() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard revealed else { return }
        revealed = false
        rebuild()
    }

    private func rebuild() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    // MARK: Controls

    private func toggle(_ on: Bool, label: String, changed: @escaping (Bool) -> Void) -> UISwitch {
        let s = UISwitch()
        s.isOn = on
        s.onTintColor = Bank.blue
        s.accessibilityLabel = label
        s.addAction(UIAction { _ in changed(s.isOn) }, for: .valueChanged)
        return s
    }

    private func settingRow(_ icon: String, _ title: String, _ detail: String, _ on: Bool, _ setting: WalletStore.CardSetting) -> UIView {
        let s = toggle(on, label: title) { [weak self] value in
            guard let self = self else { return }
            self.store.setCard(self.cardID, setting, value)
        }
        return AccountRow(icon: icon, title: title, detail: detail, trailing: s, chevron: false)
    }

    private func replace(_ card: WalletStore.Card) {
        let sheet = UIAlertController(title: "Replace \(card.name.lowercased())",
                                      message: "The card •••• \(card.last4) stops working at once. The new card gets a new number.",
                                      preferredStyle: .actionSheet)
        for reason in ["It's lost", "It was stolen", "It's damaged"] {
            sheet.addAction(UIAlertAction(title: reason, style: reason == "It's damaged" ? .default : .destructive) { [weak self] _ in
                guard let self = self, let new = self.store.replaceCard(card.id) else { return }
                ProfileStore.shared.add(.card, "Card replaced", "\(card.name) •••• \(card.last4) is blocked. Your new card ends in \(new.last4).")
                let arrives = card.kind == .physical ? "Your new card arrives in 5–7 working days. " : ""
                self.notice("Card replaced", "\(arrives)Your new card ends in \(new.last4). Update it where you pay with it online.")
                self.navigationController?.popViewController(animated: true)
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(sheet, animated: true)
    }
}

/// New PIN, then the same again. The PIN is checked here and never kept (sandbox).
final class ChangePINViewController: AccountScreen, UITextFieldDelegate {
    private let cardID: UUID
    private let first = UITextField()
    private let second = UITextField()
    private let error = Bank.label("", .regular, 13, color: Bank.red, style: .footnote, lines: 0)

    init(cardID: UUID) {
        self.cardID = cardID
        super.init(title: "Change PIN")
        for f in [first, second] {
            f.isSecureTextEntry = true
            f.keyboardType = .numberPad
            f.textContentType = .oneTimeCode
            f.font = Bank.font(.heavy, 28, .title1)
            f.textAlignment = .center
            f.delegate = self
        }
        first.accessibilityLabel = "New PIN"
        second.accessibilityLabel = "New PIN again"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        first.becomeFirstResponder()
    }

    override func render() {
        add(Bank.label("Choose 4 digits that are hard to guess: not 1234, not your birth year.", .regular, 15, color: Bank.muted, lines: 0), 20)
        add(caption("NEW PIN"), 8)
        add(PanelView(first, padding: 14, color: Bank.panel, radius: 12), 16)
        add(caption("NEW PIN AGAIN"), 8)
        add(PanelView(second, padding: 14, color: Bank.panel, radius: 12), 12)
        error.isHidden = true
        add(error, 12)
        let save = BankButton("Save PIN", size: 16)
        save.addAction(UIAction { [weak self] _ in self?.save() }, for: .touchUpInside)
        add(save, 0)
    }

    private func save() {
        let a = first.text ?? "", b = second.text ?? ""
        let weak: Set<String> = ["0000", "1111", "1234", "4321", "2222", "1212", "9999"]
        let message: String?
        if a.count != 4 { message = "Enter 4 digits." }
        else if weak.contains(a) { message = "That PIN is too easy to guess." }
        else if a != b { message = "The two PINs are different." }
        else { message = nil }
        if let message = message {
            error.text = message
            error.isHidden = false
            UIAccessibility.post(notification: .announcement, argument: message)
            return
        }
        first.text = nil
        second.text = nil
        view.endEditing(true)
        store.pinChanged(cardID)
        ProfileStore.shared.add(.security, "Card PIN changed", "If this wasn't you, freeze your card and contact us.")
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        navigationController?.popViewController(animated: true)
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let next = ((textField.text ?? "") as NSString).replacingCharacters(in: range, with: string)
        return next.count <= 4 && next.allSatisfy(\.isNumber)
    }
}
