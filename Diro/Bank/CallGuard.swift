import UIKit
import CallKit

/// Phone-call scam protection.
///
/// Scammers phone people and talk them through sending money. Before money leaves Diro, this checks
/// whether the phone is on a call right now (CallKit's `CXCallObserver`), or the person told us they are,
/// and shows a warning first.
///
/// Privacy: only "is a call active now" is read, on this phone. Nothing is recorded: no audio, no phone
/// number, no caller, no call history, no conversation. Nothing about calls is stored or sent anywhere;
/// the only thing passed on is the yes/no `onCall` a payment request may carry.
///
/// Not every payment is blocked: a normal payment during a call gets the warning; a high-risk one
/// (a large amount, a new recipient, money abroad) also gets a short review. A "yes" there stops it.
final class CallGuard: NSObject, CXCallObserverDelegate {
    static let shared = CallGuard()

    /// How long "I am on a call" stays on after the person switches it on.
    static let manualWindow: TimeInterval = 30 * 60
    /// From this amount (in the account's currency) a payment during a call counts as high-risk.
    static let highRiskAmount: Decimal = 1000

    private let observer = CXCallObserver()
    private var manualUntil: Date?

    private override init() {
        super.init()
        observer.setDelegate(self, queue: nil)
    }

    /// The phone has a call that hasn't ended (ringing, active or on hold).
    var isOnPhoneCall: Bool { observer.calls.contains { !$0.hasEnded } }

    /// The person said they are on a call, for example on another phone or a video call. Stays on for 30 minutes.
    var saysOnCall: Bool {
        get { (manualUntil ?? .distantPast) > Date() }
        set { manualUntil = newValue ? Date().addingTimeInterval(Self.manualWindow) : nil }
    }

    /// What a payment request sends as `onCall`.
    var isOnCall: Bool { isOnPhoneCall || saysOnCall }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        // Nothing to keep: `isOnPhoneCall` reads the current state when it is needed.
    }

    /// Whether a payment is high-risk when made during a call.
    static func isHighRisk(amount: Decimal, newRecipient: Bool = false, abroad: Bool = false) -> Bool {
        amount >= highRiskAmount || newRecipient || abroad
    }

    /// Runs `proceed` straight away when there is no call. During a call it first shows the warning, and for
    /// a high-risk payment the review; `cancelled` runs when the person stops the payment.
    @MainActor
    static func check(on host: UIViewController, highRisk: Bool,
                      cancelled: @escaping () -> Void = {}, proceed: @escaping () -> Void) {
        guard shared.isOnCall else { proceed(); return }
        let warning = CallWarningViewController(highRisk: highRisk, cancelled: cancelled, proceed: proceed)
        let nav = UINavigationController(rootViewController: warning)
        nav.modalPresentationStyle = .fullScreen
        nav.setNavigationBarHidden(true, animated: false)
        host.present(nav, animated: true)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

/// "ARE YOU ON A PHONE CALL?" Full screen, so it can't be swiped away by accident.
final class CallWarningViewController: UIViewController {
    private let highRisk: Bool
    private let cancelled: () -> Void
    private let proceed: () -> Void
    private let understand = BankButton("I UNDERSTAND", style: .outline, size: 15)
    private var secondsLeft = 5
    private var timer: Timer?

    init(highRisk: Bool, cancelled: @escaping () -> Void, proceed: @escaping () -> Void) {
        self.highRisk = highRisk
        self.cancelled = cancelled
        self.proceed = proceed
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page
        isModalInPresentation = true

        let icon = UIImageView(image: Bank.symbol("phone.badge.waveform.fill", 40, .semibold) ?? Bank.symbol("phone.fill", 40))
        icon.tintColor = Bank.amberText
        icon.contentMode = .scaleAspectFit
        let iconBox = PanelView(icon, padding: 20, color: Bank.amber, radius: 40)

        let title = Bank.label("ARE YOU ON A PHONE CALL?", .heavy, 26, color: Bank.text, style: .title1, lines: 0)
        title.accessibilityTraits = .header
        let lead = Bank.label("Someone may be trying to manipulate you into sending cryptocurrency.", .semibold, 16, color: Bank.text, lines: 0)

        let never = [
            "Call you to request a crypto transfer.",
            "Ask for your recovery phrase.",
            "Ask for your private keys.",
            "Ask you to share your screen.",
            "Pressure you to transfer funds.",
        ].map { text -> UIView in
            let mark = UIImageView(image: Bank.symbol("xmark.circle.fill", 15, .bold))
            mark.tintColor = Bank.red
            mark.setContentHuggingPriority(.required, for: .horizontal)
            let row = Bank.hstack([mark, Bank.label(text, .regular, 15, color: Bank.text, lines: 0)], spacing: 10, alignment: .firstBaseline)
            row.isAccessibilityElement = true
            row.accessibilityLabel = text
            return row
        }
        let neverBox = PanelView(Bank.vstack([Bank.label("Arabic Diraco will NEVER:", .bold, 15, color: Bank.text)] + never, spacing: 10),
                                 padding: 16, color: Bank.panel, radius: 16)
        let rule = Bank.label("Never send cryptocurrency while someone is pressuring or guiding you on a phone call.",
                              .bold, 15, color: Bank.amberText, lines: 0)
        let ruleBox = PanelView(rule, padding: 16, color: Bank.amber, radius: 16)
        let privacy = Bank.label("Diro only checks whether a call is active. Nothing is recorded and no phone numbers are kept.",
                                 .regular, 12, color: Bank.muted, style: .caption1, lines: 0)

        let cancel = BankButton("CANCEL MY TRANSACTION", size: 15)
        cancel.addAction(UIAction { [weak self] _ in self?.cancelTapped() }, for: .touchUpInside)
        let secure = BankButton("SECURE MY ACCOUNT", icon: "lock", style: .outline, size: 15)
        secure.addAction(UIAction { [weak self] _ in self?.secureTapped() }, for: .touchUpInside)
        understand.addAction(UIAction { [weak self] _ in self?.understandTapped() }, for: .touchUpInside)
        understand.isEnabled = false

        // The icon sits at the leading edge, not stretched.
        let iconRow = Bank.hstack([iconBox, UIView()], spacing: 0)
        let stack = Bank.vstack([iconRow, title, lead, neverBox, ruleBox, privacy, cancel, secure, understand], spacing: 14, alignment: .fill)
        stack.setCustomSpacing(20, after: iconRow)
        stack.setCustomSpacing(22, after: privacy)
        iconBox.translatesAutoresizingMaskIntoConstraints = false

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -28),
            iconBox.widthAnchor.constraint(equalToConstant: 80),
            iconBox.heightAnchor.constraint(equalToConstant: 80),
        ])
        UIAccessibility.post(notification: .screenChanged, argument: title)
        startCountdown()
    }

    /// "I UNDERSTAND" waits a few seconds, so the warning is read and not tapped away under pressure.
    private func startCountdown() {
        updateUnderstand()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            self.secondsLeft -= 1
            self.updateUnderstand()
            if self.secondsLeft <= 0 { t.invalidate() }
        }
    }

    private func updateUnderstand() {
        let title = secondsLeft > 0 ? "I UNDERSTAND (\(secondsLeft))" : "I UNDERSTAND"
        understand.configuration?.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Bank.font(.bold, 15, .headline)]))
        understand.isEnabled = secondsLeft <= 0
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        timer?.invalidate()
    }

    private func cancelTapped() {
        let done = cancelled
        dismiss(animated: true) { done() }
    }

    private func secureTapped() {
        let done = cancelled
        let presenter = presentingViewController
        dismiss(animated: true) {
            done()
            let nav = UINavigationController(rootViewController: SecurityViewController())
            nav.navigationBar.tintColor = Bank.text
            presenter?.topMost.present(nav, animated: true)
        }
    }

    private func understandTapped() {
        guard highRisk else {
            let go = proceed
            dismiss(animated: true) { go() }
            return
        }
        navigationController?.pushViewController(CallReviewViewController(cancelled: cancelled, proceed: proceed), animated: true)
    }
}

/// The short review for a high-risk payment during a call. Any "Yes" stops the payment on this phone.
final class CallReviewViewController: UIViewController {
    private let cancelled: () -> Void
    private let proceed: () -> Void
    private var answers: [Int: Bool] = [:]
    private let send = BankButton("Continue with the payment", style: .outline, size: 15)

    static let questions = [
        "Is someone on the phone telling you to make this payment?",
        "Has anyone asked you to install an app or share your screen?",
        "Were you told your money is unsafe and must be moved?",
        "Did someone promise you a profit, a prize or a refund for sending this?",
    ]

    init(cancelled: @escaping () -> Void, proceed: @escaping () -> Void) {
        self.cancelled = cancelled
        self.proceed = proceed
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page
        let title = Bank.label("A few questions first", .heavy, 24, color: Bank.text, style: .title2, lines: 0)
        title.accessibilityTraits = .header
        let lead = Bank.label("This is a large payment, to someone new or abroad, while you are on a call. Answer honestly: nobody from Arabic Diraco can see these answers.",
                              .regular, 15, color: Bank.muted, lines: 0)
        var views: [UIView] = [title, lead]
        for (i, q) in Self.questions.enumerated() {
            let control = UISegmentedControl(items: ["Yes", "No"])
            control.accessibilityLabel = q
            control.addAction(UIAction { [weak self] _ in
                self?.answers[i] = control.selectedSegmentIndex == 0
                self?.refresh()
            }, for: .valueChanged)
            views.append(PanelView(Bank.vstack([Bank.label(q, .semibold, 15, color: Bank.text, lines: 0), control], spacing: 10),
                                   padding: 16, color: Bank.panel, radius: 16))
        }
        let stop = BankButton("CANCEL MY TRANSACTION", size: 15)
        stop.addAction(UIAction { [weak self] _ in self?.stop() }, for: .touchUpInside)
        send.addAction(UIAction { [weak self] _ in self?.go() }, for: .touchUpInside)
        send.isEnabled = false
        views += [stop, send]

        let stack = Bank.vstack(views, spacing: 14)
        stack.setCustomSpacing(22, after: views[views.count - 3])
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -28),
        ])
    }

    private func refresh() {
        if answers.values.contains(true) { held(); return }
        send.isEnabled = answers.count == Self.questions.count
    }

    /// A "Yes": the payment is stopped and the person is told what to do next.
    private func held() {
        let a = UIAlertController(title: "We stopped this payment",
                                  message: "This looks like a scam. Hang up, don't share any codes, and call Arabic Diraco on the number in the app if you are worried. Your money has not moved.",
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.stop() })
        present(a, animated: true)
    }

    private func stop() {
        let done = cancelled
        navigationController?.dismiss(animated: true) { done() }
    }

    private func go() {
        let done = proceed
        navigationController?.dismiss(animated: true) { done() }
    }
}

private extension UIViewController {
    /// The controller on top of this one's presentation chain.
    var topMost: UIViewController { presentedViewController?.topMost ?? self }
}

/// "I'm on a phone call" switch for the confirm step: on when the phone is on a call, and the person can
/// switch it on themselves (a call on another phone, a video call). Then Diro warns before sending.
final class CallToggleRow: UIView {
    init() {
        super.init(frame: .zero)
        let guardian = CallGuard.shared
        let toggle = UISwitch()
        toggle.onTintColor = Bank.blue
        toggle.isOn = guardian.isOnCall
        toggle.isEnabled = !guardian.isOnPhoneCall
        toggle.accessibilityLabel = "I'm on a phone call"
        toggle.addAction(UIAction { _ in guardian.saysOnCall = toggle.isOn }, for: .valueChanged)
        let detail = guardian.isOnPhoneCall ? "This phone is on a call now" : "On a call on another phone or online? Switch this on"
        let text = Bank.vstack([
            Bank.label("I'm on a phone call", .semibold, 14, color: Bank.text),
            Bank.label(detail, .regular, 12, color: Bank.muted, style: .caption1, lines: 0),
        ], spacing: 2)
        let row = Bank.hstack([text, toggle], spacing: 12)
        let panel = PanelView(row, padding: 14, color: Bank.panel, radius: 12)
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: topAnchor), panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor), panel.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
