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
        // The first screen is the onboarding landing page (Onboarding/).
        let window = UIWindow(frame: UIScreen.main.bounds)
        let onboarding = OnboardingViewController()
        onboarding.onFinish = { print("[UI]   onboarding finished") }
        window.rootViewController = onboarding
        window.makeKeyAndVisible()
        self.window = window

        DiroEngine.runDemo()
        DiracoServices.runDemo()
        return true
    }
}
