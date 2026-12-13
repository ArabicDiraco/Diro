import LocalAuthentication
import SafariServices
import UIKit

// Security center: Face ID / Touch ID app lock (real, on this phone), sign-in security at auth.diraco.com
// (password today; two-factor and passkeys when the auth site offers them), trusted devices and login history
// (sample data until the auth site shares them).

// MARK: - Face ID / Touch ID

enum AppLock {
    /// "Face ID", "Touch ID", or "your passcode" when the phone has no biometrics.
    static var methodName: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "your passcode"
        }
    }

    /// False when the phone has no passcode: then nothing can protect the app.
    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// Face ID / Touch ID, falling back to the phone's passcode. Calls back on the main queue.
    static func authenticate(reason: String, completion: @escaping (Bool) -> Void) {
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Cancel"
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { completion(ok) }
        }
    }

    /// For sensitive steps (card numbers, PIN): asks only when "Confirm with Face ID" is on.
    static func confirm(_ reason: String, then action: @escaping () -> Void) {
        guard ProfileStore.shared.confirmWithBiometrics, isAvailable else { action(); return }
        authenticate(reason: reason) { ok in if ok { action() } }
    }
}

/// Covers the app when it is locked (and in the app switcher), with an Unlock button.
final class LockViewController: UIViewController {
    var onUnlock: (() -> Void)?
    private var trying = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page
        let logo = UIImageView(image: UIImage(named: "DiracoLogo"))
        logo.contentMode = .scaleAspectFit
        logo.heightAnchor.constraint(equalToConstant: 40).isActive = true
        let title = Bank.label("Diro is locked", .heavy, 24, color: Bank.text, style: .title2)
        let unlock = BankButton("Unlock with \(AppLock.methodName)", icon: "lock.open", size: 16)
        unlock.addAction(UIAction { [weak self] _ in self?.tryUnlock() }, for: .touchUpInside)
        let stack = Bank.vstack([logo, title, unlock], spacing: 24, alignment: .center)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 40),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -40),
            unlock.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    func tryUnlock() {
        guard !trying else { return }
        trying = true
        AppLock.authenticate(reason: "Unlock Diro") { [weak self] ok in
            self?.trying = false
            if ok { self?.onUnlock?() }
        }
    }
}

// MARK: - Security center

final class SecurityViewController: AccountScreen {
    private let profile = ProfileStore.shared

    init() { super.init(title: "Security") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let method = AppLock.methodName
        let lock = UISwitch()
        lock.isOn = profile.appLock
        lock.onTintColor = Bank.blue
        lock.accessibilityLabel = "Lock Diro with \(method)"
        lock.addAction(UIAction { [weak self] _ in self?.setAppLock(lock) }, for: .valueChanged)
        let confirm = UISwitch()
        confirm.isOn = profile.confirmWithBiometrics
        confirm.onTintColor = Bank.blue
        confirm.accessibilityLabel = "Confirm card details and PIN with \(method)"
        confirm.addAction(UIAction { [weak self] _ in self?.profile.confirmWithBiometrics = confirm.isOn }, for: .valueChanged)

        let failed = profile.logins.filter { !$0.succeeded }.count
        let status = failed > 0
            ? PanelView(Bank.vstack([
                Bank.label("\(failed) blocked sign-in this week", .bold, 15, color: Bank.amberText),
                Bank.label("Someone tried to sign in and was stopped. If it wasn't you, change your password.", .regular, 13, color: Bank.amberText, style: .footnote, lines: 0),
            ], spacing: 4), padding: 16, color: Bank.amber, radius: 16)
            : PanelView(Bank.label("Your account looks safe.", .bold, 15, color: Bank.green), padding: 16, color: Bank.greenSoft, radius: 16)

        add(status, 28)
        add(caption("ON THIS PHONE"), 8)
        add(SoftGroup([
            AccountRow(icon: "lock", title: "Lock with \(method)", detail: "Asked each time Diro opens", trailing: lock, chevron: false),
            AccountRow(icon: "icon-card", title: "Confirm sensitive steps", detail: "Card numbers and PIN need \(method)", trailing: confirm, chevron: false),
        ]), 28)
        add(caption("SIGN-IN · AUTH.DIRACO.COM"), 8)
        add(SoftGroup([
            AccountRow(icon: "lock.open", title: "Change password", detail: "On your DIRACO account page") { [weak self] in
                self?.openAuth("profile")
            },
            AccountRow(icon: "icon-check-circle", title: "Two-factor authentication", detail: "Coming soon to your DIRACO account") { [weak self] in
                self?.notice("Two-factor authentication", "A code from an authenticator app at every sign-in. It's coming to auth.diraco.com; when it's there, you turn it on there and this page shows it.")
            },
            AccountRow(icon: "icon-person", title: "Passkeys", detail: "Coming soon: sign in with \(method), no password") { [weak self] in
                self?.notice("Passkeys", "A passkey lets you sign in with \(method) instead of a password. auth.diraco.com doesn't offer passkeys yet; Diro will as soon as it does.")
            },
        ]), 28)
        add(caption("DEVICES AND SIGN-INS"), 8)
        add(SoftGroup([
            AccountRow(icon: "icon-home", title: "Trusted devices", detail: "\(profile.devices.count) devices signed in") { [weak self] in
                self?.navigationController?.pushViewController(DevicesViewController(), animated: true)
            },
            AccountRow(icon: "icon-list", title: "Login history", detail: "Where and when your account was used") { [weak self] in
                self?.navigationController?.pushViewController(LoginHistoryViewController(), animated: true)
            },
        ]), 0)
    }

    private func setAppLock(_ toggle: UISwitch) {
        guard AppLock.isAvailable else {
            toggle.setOn(false, animated: true)
            notice("Set a passcode first", "Your phone has no passcode, so Diro can't be locked. Set one in Settings → Face ID & Passcode.")
            return
        }
        let on = toggle.isOn
        // Check it's really the owner before changing the lock either way.
        AppLock.authenticate(reason: on ? "Turn on the Diro lock" : "Turn off the Diro lock") { [weak self] ok in
            if ok { self?.profile.appLock = on } else { toggle.setOn(!on, animated: true) }
        }
    }

    private func openAuth(_ path: String) {
        present(SFSafariViewController(url: DiracoServices.authSiteURL.appendingPathComponent(path)), animated: true)
    }
}

// MARK: - Trusted devices

final class DevicesViewController: AccountScreen {
    init() { super.init(title: "Trusted devices") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let profile = ProfileStore.shared
        let rows: [UIView] = profile.devices.map { d -> UIView in
            let seen = d.isThisDevice ? "Now" : RelativeDateTimeFormatter().localizedString(for: d.lastSeen, relativeTo: Date())
            if d.isThisDevice {
                return AccountRow(icon: "icon-person", title: d.name, detail: "\(d.place) · \(seen)", trailing: Bank.label("This device", .semibold, 12, color: Bank.green, style: .caption1), chevron: false)
            }
            let remove = SmallButton("Sign out") { _ in
                profile.removeDevice(d.id)
                profile.add(.security, "Device signed out", "\(d.name) is no longer signed in.")
            }
            return AccountRow(icon: "icon-home", title: d.name, detail: "\(d.place) · \(seen)", trailing: remove)
        }
        add(SoftGroup(rows), 12)
        add(Bank.label("Don't know a device? Sign it out and change your password. Sample devices in the sandbox.",
                       .regular, 13, color: Bank.muted, style: .footnote, lines: 0), 0)
    }
}

// MARK: - Login history

final class LoginHistoryViewController: AccountScreen {
    init() { super.init(title: "Login history") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let rows: [UIView] = ProfileStore.shared.logins.map { l -> UIView in
            let when = DateFormatter.localizedString(from: l.date, dateStyle: .medium, timeStyle: .short)
            let result = Bank.label(l.succeeded ? "Signed in" : "Blocked", .semibold, 12, color: l.succeeded ? Bank.green : Bank.red, style: .caption1)
            return AccountRow(icon: l.succeeded ? "icon-check-circle" : "icon-close", title: l.device, detail: "\(l.place) · \(when)", trailing: result, chevron: false)
        }
        add(SoftGroup(rows), 12)
        add(Bank.label("Sample sign-ins in the sandbox. For real they come from auth.diraco.com.",
                       .regular, 13, color: Bank.muted, style: .footnote, lines: 0), 0)
    }
}
