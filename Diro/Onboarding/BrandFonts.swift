import CoreText
import UIKit

/// Plus Jakarta Sans from the brand kit (ArabicDiraco.kitpack/fonts), registered at launch
/// so no Info.plist entry is needed.
enum BrandFonts {
    private static let files = ["PlusJakartaSans-ExtraBold", "PlusJakartaSans-SemiBold"]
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

    static func semiBold(_ size: CGFloat) -> UIFont {
        UIFont(name: "PlusJakartaSans-SemiBold", size: size) ?? .systemFont(ofSize: size, weight: .semibold)
    }
}
