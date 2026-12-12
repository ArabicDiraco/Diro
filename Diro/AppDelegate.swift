import UIKit

/// App entry point. No storyboard, no SwiftUI, no on-screen controls:
/// the app creates a bare window and does its work in code, logging the
/// results of calls into C++ and C# to the Xcode console.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // iOS needs a key window to finish launching; it stays empty.
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        self.window = window

        DiroEngine.runDemo()
        DiracoServices.runDemo()
        return true
    }
}
