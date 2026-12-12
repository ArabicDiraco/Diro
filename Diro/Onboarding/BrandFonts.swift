import CoreText
import UIKit

/// Plus Jakarta Sans, the brand font (ArabicDiraco.kitpack/fonts; Regular and Bold from the same
/// open-source font, see Resources/Fonts/SOURCE.md). Registered at launch, so no Info.plist entry
/// is needed.
enum BrandFonts {
    private static let files = [
        "PlusJakartaSans-Regular", "PlusJakartaSans-SemiBold", "PlusJakartaSans-Bold", "PlusJakartaSans-ExtraBold",
    ]
    private static var registered = false

    static func register() {
        guard !registered else { return }
        registered = true
        for name in files {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static func extraBold(_ size: CGFloat) -> UIFont {
        UIFont(name: "PlusJakartaSans-ExtraBold", size: size) ?? .systemFont(ofSize: size, weight: .heavy)
    }

    static func regular(_ size: CGFloat) -> UIFont {
        UIFont(name: "PlusJakartaSans-Regular", size: size) ?? .systemFont(ofSize: size)
    }

    static func bold(_ size: CGFloat) -> UIFont {
        UIFont(name: "PlusJakartaSans-Bold", size: size) ?? .systemFont(ofSize: size, weight: .bold)
    }

    /// Scales with the person's text size setting.
    static func scaled(_ font: UIFont, _ style: UIFont.TextStyle = .body) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: font)
    }

    static func semiBold(_ size: CGFloat) -> UIFont {
        UIFont(name: "PlusJakartaSans-SemiBold", size: size) ?? .systemFont(ofSize: size, weight: .semibold)
    }
}
