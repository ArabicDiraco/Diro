import DiracoAuth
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
        BrandFonts.register()
        let window = UIWindow(frame: UIScreen.main.bounds)
        if let session = DiracoServices.auth?.currentSession {
            window.rootViewController = bank(user: session.user)
        } else {
            let onboarding = OnboardingViewController()
            onboarding.onFinish = { [weak self] in self?.showLogin() }
            window.rootViewController = onboarding
        }
        window.makeKeyAndVisible()
        self.window = window

        DiroEngine.runDemo()
        DiracoServices.runDemo()
        return true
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
