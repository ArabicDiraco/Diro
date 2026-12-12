import UIKit

/// The Diraco products shown as cards under Savings accounts on Home.
struct DiracoProduct {
    enum Action {
        /// Open Pay a link (the Diro checkout).
        case payLink
        /// Open the Diraco account site.
        case accountSettings
        /// Show a short note (products that are not in the app yet).
        case note(String)
    }

    let id: String
    let name: String
    let tagline: String
    /// Short text at the bottom of the card, next to the arrow.
    let footer: String
    /// Icon drawn on the cover (see `DiroIcons`).
    let icon: String
    /// Cover gradient, top-left to bottom-right.
    let colors: (UIColor, UIColor)
    let action: Action

    /// A picture for the cover, if the app has one: an image named "product-<id>" in the asset
    /// catalog. Without it the cover is drawn in code.
    var photo: UIImage? { UIImage(named: "product-\(id)") }

    static let all: [DiracoProduct] = [
        DiracoProduct(
            id: "diro", name: "Diro", tagline: "Pay Diraco Pay links and QR codes by card or crypto.",
            footer: "Pay a link", icon: "qrcode.viewfinder",
            colors: (UIColor(hex: 0x75A5DE), UIColor(hex: 0x1688D6)), action: .payLink),
        DiracoProduct(
            id: "invest", name: "Diraco Invest", tagline: "Investing with Diraco.",
            footer: "Coming soon", icon: "icon-invest",
            colors: (UIColor(hex: 0xFEC9B1), UIColor(hex: 0xC1B9D5)),
            action: .note("Diraco Invest is not in the app yet. It will appear here when Diraco offers it.")),
        DiracoProduct(
            id: "pay", name: "Diraco Pay", tagline: "Get paid with payment links and QR codes.",
            footer: "For businesses", icon: "icon-link",
            colors: (UIColor(hex: 0xC1B9D5), UIColor(hex: 0x2B57A0)),
            action: .note("Payment links are made in Diraco Pay, Diraco's payment service for businesses. Diro is where people pay them.")),
        DiracoProduct(
            id: "settings", name: "Settings", tagline: "Your Diraco account, security and sign-in.",
            footer: "Account settings", icon: "icon-settings",
            colors: (UIColor(hex: 0x5E86B8), UIColor(hex: 0x0E2A3F)), action: .accountSettings),
    ]
}

// MARK: - Cover

/// The cover of a product card: its picture if there is one, otherwise a gradient in the logo
/// colours with two soft circles and the product's icon.
final class ProductCoverView: UIView {
    private let gradient = CAGradientLayer()
    private let circles = CAShapeLayer()

    init(_ product: DiracoProduct, iconSize: CGFloat = 44) {
        super.init(frame: .zero)
        clipsToBounds = true
        gradient.colors = [product.colors.0.cgColor, product.colors.1.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(gradient)
        circles.fillColor = UIColor.white.withAlphaComponent(0.12).cgColor
        layer.addSublayer(circles)

        let icon = UIImageView(image: Bank.symbol(product.icon, iconSize))
        icon.tintColor = .white
        let photo = UIImageView(image: product.photo)
        photo.isHidden = product.photo == nil
        photo.contentMode = .scaleAspectFill
        photo.clipsToBounds = true
        for v in [icon, photo] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            photo.topAnchor.constraint(equalTo: topAnchor),
            photo.bottomAnchor.constraint(equalTo: bottomAnchor),
            photo.leadingAnchor.constraint(equalTo: leadingAnchor),
            photo.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        let w = bounds.width, h = bounds.height
        let path = UIBezierPath(ovalIn: CGRect(x: w * 0.62, y: -h * 0.35, width: h * 1.1, height: h * 1.1))
        path.append(UIBezierPath(ovalIn: CGRect(x: -h * 0.3, y: h * 0.55, width: h * 0.8, height: h * 0.8)))
        circles.frame = bounds
        circles.path = path.cgPath
        CATransaction.commit()
    }
}

// MARK: - Card on Home

/// A card in the carousel: cover on top, the product name and what it does, then a short footer
/// and an arrow.
final class ProductCardView: UIControl {
    let product: DiracoProduct

    init(_ product: DiracoProduct) {
        self.product = product
        super.init(frame: .zero)
        backgroundColor = .white
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = Bank.line.cgColor
        clipsToBounds = true

        let cover = ProductCoverView(product)
        let name = Bank.label(product.name, .bold, 17, color: Bank.text, style: .headline)
        let tagline = Bank.label(product.tagline, .regular, 14, color: Bank.muted, lines: 2)
        let footer = Bank.label(product.footer, .semibold, 14, color: Bank.blue)
        let chevron = UIImageView(image: Bank.symbol("icon-chevron-right", 13))
        chevron.tintColor = Bank.text
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let bottom = Bank.hstack([footer, UIView(), chevron], spacing: 8)

        let body = Bank.vstack([name, tagline, UIView(), bottom], spacing: 6)
        for v in [cover, body] as [UIView] {
            v.isUserInteractionEnabled = false
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 280),
            heightAnchor.constraint(equalToConstant: 300),
            cover.topAnchor.constraint(equalTo: topAnchor),
            cover.leadingAnchor.constraint(equalTo: leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: trailingAnchor),
            cover.heightAnchor.constraint(equalToConstant: 156),
            body.topAnchor.constraint(equalTo: cover.bottomAnchor, constant: 18),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            body.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(product.name). \(product.tagline) \(product.footer)."
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.7 : 1 } }
}
