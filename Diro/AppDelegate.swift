import DiracoAuth
import DiracoPay
import SafariServices
import UIKit

/// App entry point. No storyboard and no SwiftUI: UIKit screens for onboarding, sign-in and the
/// bank, and the app logs the results of calls into C++, C# and the DIRACO SDKs to the console.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // Onboarding (Onboarding/), then sign-in (Login/), then the bank screens (Bank/).
        // Someone already signed in on this device goes straight to the bank screens.
        Localizer.start()   // English, Arabic, French, Dutch or Spanish, as chosen in iPhone Settings
        BrandFonts.register()
        let window = UIWindow(frame: UIScreen.main.bounds)
        #if DEBUG
        // Screenshots in CI: `-DiroScreenshot Home` (or Payments, Activity, Cards, Profile) opens the sandbox bank on that tab.
        let shot = UserDefaults.standard.string(forKey: "DiroScreenshot")
        #else
        let shot: String? = nil
        #endif
        if let shot = shot {
            let tabs = BankTabBarController(user: nil) {}
            tabs.selectedIndex = ["Home", "Payments", "Activity", "Cards", "Profile"].firstIndex(of: shot) ?? 0
            window.rootViewController = tabs
            if shot == "Background", let home = tabs.selectedViewController as? UINavigationController {
                home.pushViewController(HomeBackgroundViewController(), animated: false)
            }
            if shot == "Gateway", let profile = tabs.viewControllers?.last as? UINavigationController {
                tabs.selectedViewController = profile
                profile.pushViewController(WirelessGatewayViewController(), animated: false)
            }
        } else if let session = DiracoServices.auth.session {
            window.rootViewController = bank(user: session.user)
        } else if let pay = DiracoServices.paySessionStore.load(), !pay.isExpired {
            // Logged in with AUTHENTIC earlier: straight to the bank.
            window.rootViewController = bank(user: DiracoUser(id: pay.userID, email: pay.email, amr: ["hwk", "face"]))
        } else {
            let onboarding = OnboardingViewController()
            onboarding.onFinish = { [weak self] in self?.showLogin() }
            window.rootViewController = onboarding
        }
        window.makeKeyAndVisible()
        self.window = window
        if DiracoServices.auth.isSignedIn || DiracoServices.hasPaySession { lock() }
        // Which Diraco Pay customer to use; the bank screens load again when it changes.
        if DiracoServices.hasPaySession { Task { await BankConnection.refresh() } }
        // The Diraco Pay session ended (the Wireless Gateway was refused): sign out and sign in again.
        NotificationCenter.default.addObserver(forName: DiracoServices.signInAgain, object: nil, queue: .main) { [weak self] _ in
            Task { await DiracoServices.signOut() }
            self?.showLogin()
        }

        DiroEngine.runDemo()
        DiracoServices.runDemo()
        return true
    }

    // MARK: App lock (Profile → Security → Lock with Face ID)

    /// A second window over everything while Diro is locked. It also hides balances in the app switcher.
    private var lockWindow: UIWindow?
    /// Ask for Face ID at the next didBecomeActive. Cleared before asking, since the Face ID sheet itself makes the
    /// app inactive and active again.
    private var askToUnlock = false

    private func lock() {
        guard ProfileStore.shared.appLock, lockWindow == nil else { return }
        let screen = LockViewController()
        screen.onUnlock = { [weak self] in self?.unlock() }
        let w: UIWindow
        if let scene = window?.windowScene { w = UIWindow(windowScene: scene) } else { w = UIWindow(frame: UIScreen.main.bounds) }
        w.windowLevel = .alert + 1
        w.rootViewController = screen
        w.makeKeyAndVisible()
        lockWindow = w
        askToUnlock = true
    }

    private func unlock() {
        guard let w = lockWindow else { return }
        UIView.animate(withDuration: 0.2, animations: { w.alpha = 0 }, completion: { [weak self] _ in
            w.isHidden = true
            self?.lockWindow = nil
            self?.window?.makeKey()
        })
    }

    /// When Diro went to the background: within the auto-lock delay it opens without Face ID.
    private var leftAt: Date?
    /// Time to tell Diraco Pay that the Wireless Gateway stopped, after Diro left the screen.
    private var gatewayStopTask = UIBackgroundTaskIdentifier.invalid

    private func endGatewayStopTask() {
        guard gatewayStopTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(gatewayStopTask)
        gatewayStopTask = .invalid
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        leftAt = Date()
        // iOS suspends Diro now, so the Wireless Gateway stops; a few seconds let it tell Diraco Pay.
        endGatewayStopTask()
        gatewayStopTask = application.beginBackgroundTask(withName: "Wireless Gateway") { [weak self] in self?.endGatewayStopTask() }
        WirelessGatewayService.appDidEnterBackground()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.endGatewayStopTask() }
        // Always covered, so balances never show in the app switcher.
        if DiracoServices.auth.isSignedIn || DiracoServices.hasPaySession { lock() }
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        guard lockWindow != nil else { return }
        let grace = TimeInterval(ProfileStore.shared.autoLockMinutes * 60)
        if grace > 0, let left = leftAt, Date().timeIntervalSince(left) < grace {
            unlock()
        } else {
            askToUnlock = true
        }
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        guard askToUnlock, let screen = lockWindow?.rootViewController as? LockViewController else { return }
        askToUnlock = false
        screen.tryUnlock()
    }

    // MARK: Payment links that open the app

    /// `diro://l/{code}` (and `diro://t/…`, `diro://r/…`), from "Open in the app" on the Diro checkout.
    /// Also `diro://authentic/return?…` when the AUTHENTIC app sends the person back after a sign-in.
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        if DiracoPayAuthentic.isReturn(url) {
            // Only a hint: the sign-in screen asks Diraco Pay for the verified outcome.
            NotificationCenter.default.post(name: DiracoServices.authenticReturned, object: nil)
            return true
        }
        return openPaymentLink(url)
    }

    /// `https://diro.diraco.com/l/{code}`, `/t/{token}` or `/r/{id}` tapped anywhere (Messages, Mail, WhatsApp, a website) while the
    /// app is installed: a universal link (see Diro.entitlements and the site's apple-app-site-association).
    func application(_ application: UIApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL else { return false }
        return openPaymentLink(url)
    }

    private func openPaymentLink(_ url: URL) -> Bool {
        guard let checkout = DiracoServices.checkoutURL(forIncoming: url) else { return false }
        print("[Pay]  opened from link: \(checkout.path)")
        // Let launch finish (and any screen change settle) before showing the checkout.
        DispatchQueue.main.async { [weak self] in self?.showCheckout(checkout) }
        return true
    }

    /// Shows the Diro checkout page `url` in an in-app Safari sheet over whatever is on screen. Paying needs no sign-in, so this
    /// works from onboarding and sign-in too. A checkout that is already open is replaced.
    private func showCheckout(_ url: URL) {
        guard let root = window?.rootViewController else { return }
        var top = root
        while let next = top.presentedViewController { top = next }
        if top is SFSafariViewController {
            let below = top.presentingViewController ?? root
            below.dismiss(animated: false) { Self.present(url, from: below) }
            return
        }
        Self.present(url, from: top)
    }

    private static func present(_ url: URL, from presenter: UIViewController) {
        let safari = SFSafariViewController(url: url)
        safari.dismissButtonStyle = .close
        safari.modalPresentationStyle = .pageSheet
        presenter.present(safari, animated: true)
    }

    /// After onboarding: the sign-in screen, in the design of ArabicDiraco.auth.
    private func showLogin() {
        let login = LoginViewController()
        login.onSignedIn = { [weak self] user in
            if let user { print("[Auth] signed in as \(user.name ?? user.email ?? user.id)") }
            self?.showBank(user: user)
        }
        setRoot(login)
    }

    /// The signed-in app: Home, Activity, Cards and Profile (sample data, see Bank/WalletStore).
    private func showBank(user: DiracoUser?) {
        setRoot(bank(user: user))
    }

    private func bank(user: DiracoUser?) -> UIViewController {
        BankTabBarController(user: user) { [weak self] in self?.showLogin() }
    }

    private func setRoot(_ vc: UIViewController) {
        guard let window else { return }
        UIView.transition(with: window, duration: 0.3, options: .transitionCrossDissolve) {
            window.rootViewController = vc
        }
    }
}
