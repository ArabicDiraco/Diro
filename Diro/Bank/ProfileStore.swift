import Foundation
import UserNotifications

/// Verification, security, notifications and support: sample data for the sandbox, kept in memory, except the
/// app lock and notification choices, which are kept on this phone (UserDefaults).
///
/// For real: identity checks are done by Diraco Pay's verification partner, sign-in security (two-factor,
/// passkeys, password, devices) lives at auth.diraco.com, and tickets and chat go to Diraco Pay support.
/// Photos of documents and selfies are never stored by the app.
final class ProfileStore {
    static let shared = ProfileStore()
    static let didChange = Notification.Name("ProfileStoreDidChange")
    private let defaults = UserDefaults.standard

    // MARK: Identity verification (KYC)

    enum StepState: Equatable { case todo, inReview, verified }

    struct VerificationStep: Identifiable, Equatable {
        enum Kind: String, CaseIterable { case emiratesID, passport, selfie, address }
        var id: Kind { kind }
        let kind: Kind
        var state: StepState

        var title: String {
            switch kind {
            case .emiratesID: return "Emirates ID"
            case .passport: return "Passport"
            case .selfie: return "Selfie and liveness"
            case .address: return "Home address"
            }
        }
        var detail: String {
            switch kind {
            case .emiratesID: return "Photos of the front and the back"
            case .passport: return "A photo of the page with your photo"
            case .selfie: return "A short check that it's really you"
            case .address: return "Your address and a recent bill or tenancy contract"
            }
        }
        var icon: String {
            switch kind {
            case .emiratesID: return "icon-card"
            case .passport: return "icon-doc"
            case .selfie: return "icon-person"
            case .address: return "icon-home"
            }
        }
    }

    private(set) var verification: [VerificationStep] = VerificationStep.Kind.allCases.map { VerificationStep(kind: $0, state: .todo) }

    /// "Verified", "In review", "Not verified" and how many steps are done.
    var verificationSummary: (title: String, done: Int, total: Int) {
        let done = verification.filter { $0.state != .todo }.count
        let all = verification.allSatisfy { $0.state == .verified }
        let title = all ? "Verified" : done == verification.count ? "In review" : "Not verified"
        return (title, done, verification.count)
    }

    /// Sandbox: the step goes to "in review", then to "verified" after a moment. Nothing is sent or kept.
    func submit(_ kind: VerificationStep.Kind) {
        set(kind, .inReview)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.set(kind, .verified) }
    }

    private func set(_ kind: VerificationStep.Kind, _ state: StepState) {
        guard let i = verification.firstIndex(where: { $0.kind == kind }) else { return }
        verification[i].state = state
        changed()
    }

    // MARK: Security

    /// Ask for Face ID / Touch ID (or the phone's passcode) when Diro opens.
    var appLock: Bool {
        get { defaults.bool(forKey: "diro.appLock") }
        set { defaults.set(newValue, forKey: "diro.appLock"); changed() }
    }

    /// Ask for Face ID before showing card numbers and before sending money.
    /// Minutes Diro may stay in the background before it asks for Face ID again (0: at once).
    var autoLockMinutes: Int {
        get { defaults.object(forKey: "diro.autoLockMinutes") as? Int ?? 0 }
        set { defaults.set(newValue, forKey: "diro.autoLockMinutes"); changed() }
    }

    var confirmWithBiometrics: Bool {
        get { defaults.object(forKey: "diro.confirmBiometrics") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "diro.confirmBiometrics"); changed() }
    }

    struct Device: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let place: String
        let lastSeen: Date
        let isThisDevice: Bool
    }

    struct Login: Identifiable, Equatable {
        let id = UUID()
        let device: String
        let place: String
        let date: Date
        let succeeded: Bool
    }

    private(set) var devices: [Device] = [
        Device(name: "This iPhone", place: "Dubai, UAE", lastSeen: Date(), isThisDevice: true),
        Device(name: "MacBook · Safari", place: "Dubai, UAE", lastSeen: Date().addingTimeInterval(-2 * 86_400), isThisDevice: false),
        Device(name: "iPad", place: "Abu Dhabi, UAE", lastSeen: Date().addingTimeInterval(-12 * 86_400), isThisDevice: false),
    ]

    let logins: [Login] = [
        Login(device: "This iPhone · Diro app", place: "Dubai, UAE", date: Date().addingTimeInterval(-600), succeeded: true),
        Login(device: "MacBook · Safari", place: "Dubai, UAE", date: Date().addingTimeInterval(-2 * 86_400), succeeded: true),
        Login(device: "Unknown · Chrome", place: "Lagos, Nigeria", date: Date().addingTimeInterval(-3 * 86_400), succeeded: false),
        Login(device: "iPad · Diro app", place: "Abu Dhabi, UAE", date: Date().addingTimeInterval(-12 * 86_400), succeeded: true),
    ]

    func removeDevice(_ id: UUID) {
        devices.removeAll { $0.id == id && !$0.isThisDevice }
        changed()
    }

    // MARK: Notifications

    struct Alert: Identifiable, Equatable {
        enum Kind: String, CaseIterable {
            case incoming = "Money in", outgoing = "Money out", card = "Card", security = "Security", reminder = "Reminders"
        }
        let id = UUID()
        let kind: Kind
        let title: String
        let body: String
        let date: Date
        var isRead: Bool
    }

    private(set) var alerts: [Alert] = {
        let now = Date()
        return [
            Alert(kind: .incoming, title: "AED 500.00 added", body: "Top up by bank is in your balance.", date: now.addingTimeInterval(-2 * 3600), isRead: false),
            Alert(kind: .security, title: "Sign-in blocked", body: "Someone tried to sign in from Lagos, Nigeria. If it wasn't you, nothing is needed: it was blocked.", date: now.addingTimeInterval(-3 * 86_400), isRead: false),
            Alert(kind: .card, title: "AED 86.50 at Al Noor Market", body: "Digital card •••• 4487.", date: now.addingTimeInterval(-86_400), isRead: true),
            Alert(kind: .outgoing, title: "AED 75.00 to Layla Mansoori", body: "Dinner.", date: now.addingTimeInterval(-86_400 - 7200), isRead: true),
            Alert(kind: .reminder, title: "Rent is due in 3 days", body: "AED 4,500.00 to Ahmed Hassan on the 15th.", date: now.addingTimeInterval(-5 * 3600), isRead: true),
        ]
    }()

    var unreadCount: Int { alerts.filter { !$0.isRead }.count }

    func add(_ kind: Alert.Kind, _ title: String, _ body: String) {
        alerts.insert(Alert(kind: kind, title: title, body: body, date: Date(), isRead: false), at: 0)
        changed()
        guard wants(kind) else { return }
        // Also as a notification on the phone, when allowed.
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func markAllRead() {
        for i in alerts.indices { alerts[i].isRead = true }
        changed()
    }

    func wants(_ kind: Alert.Kind) -> Bool {
        defaults.object(forKey: "diro.notify.\(kind.rawValue)") as? Bool ?? true
    }

    func setWants(_ kind: Alert.Kind, _ on: Bool) {
        defaults.set(on, forKey: "diro.notify.\(kind.rawValue)")
        changed()
    }

    struct Reminder: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let amount: Decimal
        let date: Date
    }

    private(set) var reminders: [Reminder] = []

    /// A payment reminder: a notification on the phone at 9:00 that day.
    func addReminder(title: String, amount: Decimal, date: Date) {
        let r = Reminder(title: title, amount: amount, date: date)
        reminders.append(r)
        reminders.sort { $0.date < $1.date }
        changed()
        let content = UNMutableNotificationContent()
        content.title = "Payment reminder"
        content.body = "\(title): \(WalletStore.shared.currency) \(WalletStore.shared.amount(amount)) today."
        content.sound = .default
        var when = Calendar.current.dateComponents([.year, .month, .day], from: date)
        when.hour = 9
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: r.id.uuidString, content: content,
                                                                    trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
    }

    func removeReminder(_ id: UUID) {
        reminders.removeAll { $0.id == id }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        changed()
    }

    /// Asks once for permission to show notifications.
    func askForNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    // MARK: Support

    struct Ticket: Identifiable, Equatable {
        enum Kind: String, CaseIterable { case question = "Question", complaint = "Complaint", fraud = "Fraud report" }
        enum Status: String { case open = "Open", answered = "Answered", closed = "Closed" }
        let id = UUID()
        let number: String
        let kind: Kind
        let subject: String
        let message: String
        let date: Date
        var status: Status
    }

    struct ChatMessage: Equatable {
        let fromMe: Bool
        let text: String
        let date: Date
    }

    private(set) var tickets: [Ticket] = [
        Ticket(number: "T-48213", kind: .question, subject: "When does my physical card arrive?", message: "I ordered it last week.",
               date: Date().addingTimeInterval(-6 * 86_400), status: .answered),
    ]

    private(set) var chat: [ChatMessage] = [
        ChatMessage(fromMe: false, text: "Hi! This is Diro support. How can we help?", date: Date()),
    ]

    @discardableResult
    func openTicket(_ kind: Ticket.Kind, subject: String, message: String) -> Ticket {
        let t = Ticket(number: "T-\(Int.random(in: 10_000...99_999))", kind: kind, subject: subject, message: message, date: Date(), status: .open)
        tickets.insert(t, at: 0)
        changed()
        return t
    }

    /// Sandbox chat: a short automatic answer. Real chat connects to Diraco Pay support.
    func send(chat text: String) {
        chat.append(ChatMessage(fromMe: true, text: text, date: Date()))
        changed()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self = self else { return }
            let lower = text.lowercased()
            let answer: String
            if lower.contains("card") {
                answer = "You can freeze, unfreeze and replace your card under Cards. Tap the card for all its settings."
            } else if lower.contains("fraud") || lower.contains("scam") || lower.contains("stolen") {
                answer = "Please freeze your cards right away in Help → Report fraud. We'll contact you as a priority."
            } else if lower.contains("verify") || lower.contains("id") {
                answer = "Verification is under Profile → Identity verification. It usually takes a few minutes."
            } else {
                answer = "Thanks! In the sandbox this is an automatic answer. When support is connected, a person from our team replies here."
            }
            self.chat.append(ChatMessage(fromMe: false, text: answer, date: Date()))
            self.changed()
        }
    }

    struct FAQ { let question: String; let answer: String }

    let faqs: [FAQ] = [
        FAQ(question: "How do I add money?", answer: "On Home, tap Add money. Pay by bank is free and the fastest way."),
        FAQ(question: "How do I receive money?", answer: "Go to Payments → Receive and share your pay link or QR code. Anyone can pay it on the Diro site, without an account."),
        FAQ(question: "My card is lost. What now?", answer: "Freeze it at once under Cards, then tap the card → Replace card. The old number stops working."),
        FAQ(question: "Why do I need to verify my identity?", answer: "The law asks every bank account to know who its customers are. We check your Emirates ID or passport, a selfie and your address."),
        FAQ(question: "Is my money safe?", answer: "Diro is the app; the account is held by Diraco Pay's licensed partner bank. Today Diro runs in sandbox mode and no real money moves."),
        FAQ(question: "How do I dispute a payment?", answer: "Open the payment in Activity and tap Report this transaction. You can follow the case on the same page."),
    ]

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
