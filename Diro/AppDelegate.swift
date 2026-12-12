import UIKit

/// App entry point. No storyboard and no SwiftUI: the window shows the onboarding
/// landing page built in UIKit, and the app logs the results of calls into C++,
/// C# and the DIRACO SDKs to the Xcode console.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // The first screen is the onboarding landing page (Onboarding/), then sign-in (Login/).
        let window = UIWindow(frame: UIScreen.main.bounds)
        let onboarding = OnboardingViewController()
        onboarding.onFinish = { [weak self] in self?.showLogin() }
        window.rootViewController = onboarding
        window.makeKeyAndVisible()
        self.window = window

        DiroEngine.runDemo()
        DiracoServices.runDemo()
        return true
    }

    /// After onboarding: the sign-in screen, in the design of ArabicDiraco.auth.
    private func showLogin() {
        guard let window else { return }
        let login = LoginViewController()
        login.onSignedIn = { [weak login] user in
            print("[Auth] signed in as \(user.name ?? user.email ?? user.id)")
            let alert = UIAlertController(title: "Signed in", message: user.email ?? user.name, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            login?.present(alert, animated: true)
        }
        UIView.transition(with: window, duration: 0.3, options: .transitionCrossDissolve) {
            window.rootViewController = login
        }
    }
}
