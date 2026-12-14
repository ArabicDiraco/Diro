import UIKit

/// Diro's own icon set: SVGs in `Resources/Assets.xcassets/Icons` (24-point grid, 1.75 stroke,
/// round ends, one colour). `Bank.symbol(_:_:_:)` looks here first, so the screens keep using the
/// familiar SF Symbol names and get these drawings instead. Names with no icon here (such as the
/// Apple Pay logo, which must stay Apple's) still use SF Symbols.
enum DiroIcons {
    /// SF Symbol name → icon in the asset catalog.
    /// Icons that point somewhere: mirrored in Arabic.
    private static let directional: Set<String> = ["icon-arrow-right", "icon-chevron-right"]

    static let names: [String: String] = [
        "house": "icon-home", "house.fill": "icon-home",
        "arrow.up.arrow.down": "icon-activity",
        "creditcard": "icon-card", "creditcard.fill": "icon-card",
        "person": "icon-person", "person.fill": "icon-person",
        "qrcode.viewfinder": "icon-scan",
        "plus.rectangle.on.rectangle": "icon-card-plus",
        "list.bullet": "icon-list",
        "lock": "icon-lock", "lock.fill": "icon-lock",
        "lock.open": "icon-lock-open",
        "ellipsis": "icon-more",
        "xmark": "icon-close",
        "chevron.up.chevron.down": "icon-updown",
        "plus": "icon-plus",
        "arrow.right": "icon-arrow-right",
        "arrow.up.right": "icon-arrow-up-right",
        "arrow.down.left": "icon-arrow-down-left",
        "bag": "icon-bag",
        "building.columns": "icon-bank", "building.columns.fill": "icon-bank",
        "banknote": "icon-cash",
        "wave.3.right": "icon-contactless",
        "testtube.2": "icon-sandbox",
        "checkmark.circle.fill": "icon-check-circle",
        "paperplane": "icon-send", "paperplane.fill": "icon-send",
        "person.2": "icon-contacts", "person.2.fill": "icon-contacts",
        "magnifyingglass": "icon-search",
    ]

    private static let cache = NSCache<NSString, UIImage>()

    /// The icon for an SF Symbol name, drawn about as large as that symbol would be at
    /// `pointSize`, as a template image (it takes the tint colour). Nil when there is none.
    static func image(for symbol: String, pointSize: CGFloat) -> UIImage? {
        // Either an SF Symbol name from the list, or one of the icons by its own name ("icon-…").
        guard let asset = names[symbol] ?? (symbol.hasPrefix("icon-") ? symbol : nil) else { return nil }
        let side = (pointSize * 1.3).rounded()
        let key = "\(asset)@\(side)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let vector = UIImage(named: asset) else { return nil }
        let size = CGSize(width: side, height: side)
        let drawn = UIGraphicsImageRenderer(size: size).image { _ in
            vector.draw(in: CGRect(origin: .zero, size: size))
        }.withRenderingMode(.alwaysTemplate)
        // Arrows and chevrons point the other way in right-to-left languages.
        let image = directional.contains(asset) ? drawn.imageFlippedForRightToLeftLayoutDirection() : drawn
        cache.setObject(image, forKey: key)
        return image
    }
}
