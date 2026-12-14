import UIKit

// Help and support: FAQs, live chat, support tickets, report fraud and complaints, plus `FormViewController`,
// the simple form used here and for reporting a transaction.
// Sandbox: tickets and chat stay on this phone and the chat answers automatically. For real they go to
// Diraco Pay support.

// MARK: - Form

/// A title, a short intro, optional choices (one can be picked), text fields, and a button. After sending it
/// shows "Sent" and goes back.
final class FormViewController: AccountScreen, UITextViewDelegate {
    struct Field {
        let label: String
        let multiline: Bool
        let required: Bool
        var keyboard: UIKeyboardType = .default
    }

    private let intro: String
    private let choices: [String]
    private let fields: [Field]
    private let submitTitle: String
    private let onSubmit: (String?, [String]) -> Void
    private var choice: String?
    private var inputs: [UIView] = []
    private var sent = false
    private let error = Bank.label("", .regular, 13, color: Bank.red, style: .footnote, lines: 0)

    init(title: String, intro: String, choices: [String] = [], fields: [Field], submit: String,
         onSubmit: @escaping (String?, [String]) -> Void) {
        self.intro = intro
        self.choices = choices
        self.fields = fields
        submitTitle = submit
        self.onSubmit = onSubmit
        choice = choices.first
        super.init(title: title)
        inputs = fields.map { f -> UIView in
            if f.multiline {
                let v = UITextView()
                v.font = Bank.font(.regular, 15)
                v.backgroundColor = .clear
                v.textContainerInset = .zero
                v.textContainer.lineFragmentPadding = 0
                v.heightAnchor.constraint(equalToConstant: 110).isActive = true
                v.accessibilityLabel = f.label
                return v
            }
            let t = UITextField()
            t.font = Bank.font(.regular, 15)
            t.keyboardType = f.keyboard
            t.accessibilityLabel = f.label
            return t
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        if sent {
            let check = UIImageView(image: Bank.symbol("checkmark.circle.fill", 56, .regular))
            check.tintColor = Bank.green
            let t = Bank.label("Sent", .heavy, 24, color: Bank.text, style: .title2)
            let s = Bank.label("Thanks. You can follow it in Help → Support tickets or on the transaction.", .regular, 15, color: Bank.muted, lines: 0)
            s.textAlignment = .center
            let done = BankButton("Done", size: 16)
            done.addAction(UIAction { [weak self] _ in self?.navigationController?.popViewController(animated: true) }, for: .touchUpInside)
            add(Bank.vstack([check, t, s], spacing: 12, alignment: .center), 32)
            add(done, 0)
            return
        }
        add(Bank.label(intro, .regular, 15, color: Bank.muted, lines: 0), 20)
        if !choices.isEmpty {
            let rows: [UIView] = choices.map { c -> UIView in
                // A filled blue tick when chosen, an empty white circle when not.
                let mark = UIImageView(image: Bank.symbol("checkmark.circle.fill", 18))
                mark.tintColor = c == choice ? Bank.blue : .white
                mark.accessibilityLabel = c == choice ? "Chosen" : nil
                return AccountRow(icon: nil, title: c, trailing: mark, chevron: false) { [weak self] in
                    self?.choice = c
                    self?.rebuild()
                }
            }
            add(SoftGroup(rows), 20)
        }
        for (f, input) in zip(fields, inputs) {
            add(caption(f.label.uppercased()), 8)
            add(PanelView(input, padding: 14, color: Bank.panel, radius: 12), 16)
        }
        error.isHidden = true
        add(error, 12)
        let button = BankButton(submitTitle, size: 16)
        button.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        add(button, 0)
    }

    private func rebuild() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    private func value(_ v: UIView) -> String {
        let raw = (v as? UITextField)?.text ?? (v as? UITextView)?.text ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func submit() {
        let values = inputs.map(value)
        if let missing = zip(fields, values).first(where: { $0.0.required && $0.1.isEmpty })?.0 {
            error.text = "Fill in \(missing.label.lowercased())."
            error.isHidden = false
            UIAccessibility.post(notification: .announcement, argument: error.text)
            return
        }
        view.endEditing(true)
        sent = true
        onSubmit(choice, values)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        rebuild()
    }
}

// MARK: - Help and support (hub)

final class SupportViewController: AccountScreen {
    private let profile = ProfileStore.shared

    init() { super.init(title: "Help and support") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let open = profile.tickets.filter { $0.status != .closed }.count
        let fraud = PanelView(Bank.vstack([
            Bank.label("Card lost or a payment you don't know?", .bold, 15, color: Bank.text, lines: 0),
            Bank.label("Freeze your cards and tell us at once. Day and night.", .regular, 13, color: Bank.muted, style: .footnote, lines: 0),
            {
                let b = BankButton("Report fraud", icon: "lock", size: 15)
                b.addAction(UIAction { [weak self] _ in
                    self?.navigationController?.pushViewController(ReportFraudViewController(), animated: true)
                }, for: .touchUpInside)
                return b
            }(),
        ], spacing: 10), padding: 16, color: UIColor(hex: 0xFDECEC), radius: 16)

        add(fraud, 28)
        add(caption("TALK TO US"), 8)
        add(SoftGroup([
            AccountRow(icon: "icon-person", title: "Live chat", detail: "Ask anything, we answer here") { [weak self] in
                self?.navigationController?.pushViewController(ChatViewController(), animated: true)
            },
            AccountRow(icon: "icon-list", title: "Support tickets", detail: open == 0 ? "No open tickets" : "\(open) open") { [weak self] in
                self?.navigationController?.pushViewController(TicketsViewController(), animated: true)
            },
            AccountRow(icon: "icon-info", title: "Make a complaint", detail: "If something went wrong with us") { [weak self] in
                self?.complain()
            },
        ]), 28)
        add(caption("FREQUENT QUESTIONS"), 8)
        add(SoftGroup(profile.faqs.map { FAQRow($0) }), 0)
    }

    private func complain() {
        let form = FormViewController(
            title: "Complaint",
            intro: "We're sorry. Tell us what happened; we answer within 5 working days. If you're not happy with our answer, you can take it further with the banking ombudsman.",
            choices: ["Payments", "Cards", "Account", "Service", "Something else"],
            fields: [.init(label: "Subject", multiline: false, required: true), .init(label: "What happened", multiline: true, required: true)],
            submit: "Send complaint"
        ) { choice, values in
            ProfileStore.shared.openTicket(.complaint, subject: "\(choice ?? "Complaint"): \(values[0])", message: values[1])
        }
        navigationController?.pushViewController(form, animated: true)
    }
}

/// A question that opens to show its answer.
private final class FAQRow: UIControl {
    private let answer: UILabel
    private let chevron = UIImageView(image: Bank.symbol("chevron.up.chevron.down", 13))

    init(_ faq: ProfileStore.FAQ) {
        answer = Bank.label(faq.answer, .regular, 14, color: Bank.muted, lines: 0)
        super.init(frame: .zero)
        let q = Bank.label(faq.question, .bold, 15, color: Bank.text, lines: 0)
        chevron.tintColor = Bank.muted
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        answer.isHidden = true
        let stack = Bank.vstack([Bank.hstack([q, chevron], spacing: 12), answer], spacing: 8)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
        addTarget(self, action: #selector(toggle), for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = faq.question
        accessibilityHint = "Shows the answer"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func toggle() {
        UIView.animate(withDuration: 0.2) { self.answer.isHidden.toggle() }
        accessibilityValue = answer.isHidden ? nil : answer.text
        if !answer.isHidden { UIAccessibility.post(notification: .announcement, argument: answer.text) }
    }
}

// MARK: - Report fraud

/// First stop the damage (freeze all cards), then tell us. Sent as an urgent ticket and a security alert.
final class ReportFraudViewController: AccountScreen {
    init() { super.init(title: "Report fraud") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let cards = store.cards
        let allFrozen = !cards.isEmpty && cards.allSatisfy(\.isLocked)
        let freeze = BankButton(allFrozen ? "All cards are frozen" : "Freeze all cards now", icon: "lock", size: 16)
        freeze.isEnabled = !allFrozen
        freeze.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            for c in self.store.cards where !c.isLocked { self.store.toggleLock(c.id) }
            ProfileStore.shared.add(.security, "Cards frozen", "All your cards are frozen. Unfreeze them under Cards when it's safe.")
        }, for: .touchUpInside)

        let devices = SmallButton("Sign out other devices") { [weak self] _ in
            let p = ProfileStore.shared
            for d in p.devices where !d.isThisDevice { p.removeDevice(d.id) }
            self?.notice("Signed out", "Your other devices are signed out. Change your password too.")
        }

        add(Bank.label("1. Stop more payments", .bold, 17, color: Bank.text, style: .headline), 8)
        add(freeze, 10)
        add(Bank.hstack([devices, UIView()]), 28)
        add(Bank.label("2. Tell us what happened", .bold, 17, color: Bank.text, style: .headline), 8)
        add(Bank.label("A fraud report goes to the front of the queue. Never share your PIN, codes or passwords: Diro will never ask for them.",
                       .regular, 14, color: Bank.muted, lines: 0), 12)
        add(SoftGroup([
            AccountRow(icon: "icon-info", title: "Write a fraud report", detail: "Payments you don't know, a lost phone or card, a scam") { [weak self] in
                self?.write()
            },
        ]), 0)
    }

    private func write() {
        let form = FormViewController(
            title: "Fraud report",
            intro: "What happened? Name the payments you don't recognise if you can.",
            choices: ["Payments I don't recognise", "My card was lost or stolen", "My phone was lost or stolen", "I was tricked into paying (scam)", "Someone signed in to my account"],
            fields: [.init(label: "What happened", multiline: true, required: true)],
            submit: "Send fraud report"
        ) { choice, values in
            ProfileStore.shared.openTicket(.fraud, subject: choice ?? "Fraud", message: values[0])
            ProfileStore.shared.add(.security, "Fraud report received", "We'll contact you as a priority.")
        }
        navigationController?.pushViewController(form, animated: true)
    }
}

// MARK: - Support tickets

final class TicketsViewController: AccountScreen {
    init() { super.init(title: "Support tickets") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let profile = ProfileStore.shared
        let rows: [UIView] = profile.tickets.map { t -> UIView in
            let date = DateFormatter.localizedString(from: t.date, dateStyle: .medium, timeStyle: .none)
            let status = Bank.label(t.status.rawValue, .semibold, 12, color: t.status == .open ? Bank.blue : Bank.green, style: .caption1)
            return AccountRow(icon: t.kind == .fraud ? "lock" : "icon-list", title: t.subject,
                              detail: "\(t.number) · \(t.kind.rawValue) · \(date)", trailing: status) { [weak self] in
                self?.notice(t.number, "\(t.subject)\n\n\(t.message)\n\nStatus: \(t.status.rawValue)")
            }
        }
        let new = BankButton("New ticket", icon: "plus", size: 16)
        new.addAction(UIAction { [weak self] _ in self?.newTicket() }, for: .touchUpInside)
        if rows.isEmpty {
            add(Bank.label("No tickets yet.", .regular, 15, color: Bank.muted), 20)
        } else {
            add(SoftGroup(rows), 20)
        }
        add(new, 0)
    }

    private func newTicket() {
        let form = FormViewController(
            title: "New ticket",
            intro: "Ask us anything. We answer within one working day.",
            fields: [.init(label: "Subject", multiline: false, required: true), .init(label: "Your question", multiline: true, required: true)],
            submit: "Send"
        ) { _, values in
            ProfileStore.shared.openTicket(.question, subject: values[0], message: values[1])
        }
        navigationController?.pushViewController(form, animated: true)
    }
}

// MARK: - Live chat

final class ChatViewController: UIViewController, UITextFieldDelegate {
    private let profile = ProfileStore.shared
    private let list = Bank.vstack([], spacing: 8)
    private let scroll = UIScrollView()
    private let field = UITextField()

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "Live chat"
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        list.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(list)

        field.placeholder = "Write a message"
        field.font = Bank.font(.regular, 15)
        field.returnKeyType = .send
        field.delegate = self
        let send = UIButton(type: .system)
        send.setImage(Bank.symbol("paperplane", 18), for: .normal)
        send.tintColor = .white
        send.backgroundColor = Bank.ink
        send.layer.cornerRadius = 20
        send.accessibilityLabel = "Send"
        send.addAction(UIAction { [weak self] _ in self?.sendTapped() }, for: .touchUpInside)
        send.widthAnchor.constraint(equalToConstant: 40).isActive = true
        send.heightAnchor.constraint(equalToConstant: 40).isActive = true
        send.useSystemGlass(prominent: true, tint: Bank.ink)
        let input = PanelView(Bank.hstack([field, send], spacing: 8), padding: 6, color: Bank.panel, radius: 26)
        input.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(input)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: input.topAnchor, constant: -8),
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
            list.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 16),
            list.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -16),
            input.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            input.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            input.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: ProfileStore.didChange, object: nil)
        reload()
    }

    @objc private func reload() {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let note = Bank.label("Sandbox: answers are automatic. When support is connected, our team answers here.",
                              .regular, 12, color: Bank.muted, style: .caption1, lines: 0)
        note.textAlignment = .center
        list.addArrangedSubview(note)
        for m in profile.chat {
            let text = Bank.label(m.text, .regular, 15, color: m.fromMe ? .white : Bank.text, lines: 0)
            let bubble = PanelView(text, padding: 12, color: m.fromMe ? Bank.ink : Bank.panel, radius: 18)
            bubble.widthAnchor.constraint(lessThanOrEqualTo: list.widthAnchor, multiplier: 0.8).isActive = true
            bubble.isAccessibilityElement = true
            bubble.accessibilityLabel = "\(m.fromMe ? "You" : "Diro support"): \(m.text)"
            let row = Bank.hstack(m.fromMe ? [UIView(), bubble] : [bubble, UIView()], spacing: 0, alignment: .top)
            list.addArrangedSubview(row)
        }
        view.layoutIfNeeded()
        let bottom = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        if bottom > 0 { scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: true) }
        if let last = profile.chat.last, !last.fromMe { UIAccessibility.post(notification: .announcement, argument: last.text) }
    }

    private func sendTapped() {
        let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        field.text = ""
        profile.send(chat: text)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        sendTapped()
        return false
    }
}
