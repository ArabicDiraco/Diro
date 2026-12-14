import UIKit

/// Look of the bank screens: white pages, light grey panels, navy pill buttons (as on the
/// ArabicDiraco.auth sign-in page), Diraco blue for actions and links, Plus Jakarta Sans.
enum Bank {
    static let page = UIColor.white
    static let panel = UIColor(hex: 0xF4F5F7)
    static let line = UIColor(hex: 0xE5E7EB)
    static let ink = UIColor(hex: 0x0E2A3F)           // brand navy
    static let text = UIColor(hex: 0x1A1A1A)
    static let muted = UIColor(hex: 0x6B7280)
    static let blue = UIColor(hex: 0x2B57A0)          // brand Badge Blue
    static let blueSoft = UIColor(hex: 0xEAF0F9)
    static let green = UIColor(hex: 0x059669)
    static let greenSoft = UIColor(hex: 0xD1FAE5)
    static let red = UIColor(hex: 0xDC2626)
    static let amber = UIColor(hex: 0xFEF3C7)
    static let amberText = UIColor(hex: 0x92400E)

    static func font(_ weight: Weight, _ size: CGFloat, _ style: UIFont.TextStyle = .body) -> UIFont {
        let base: UIFont
        switch weight {
        case .regular: base = BrandFonts.regular(size)
        case .semibold: base = BrandFonts.semiBold(size)
        case .bold: base = BrandFonts.bold(size)
        case .heavy: base = BrandFonts.extraBold(size)
        }
        return BrandFonts.scaled(base, style)
    }

    enum Weight { case regular, semibold, bold, heavy }

    static func label(_ text: String = "", _ weight: Weight = .regular, _ size: CGFloat = 15,
                      color: UIColor = Bank.text, style: UIFont.TextStyle = .body, lines: Int = 1) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = font(weight, size, style)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = color
        l.numberOfLines = lines
        return l
    }

    /// Diro's own icon for this SF Symbol name (see `DiroIcons`), or the SF Symbol when there is none.
    static func symbol(_ name: String, _ size: CGFloat = 17, _ weight: UIImage.SymbolWeight = .semibold) -> UIImage? {
        DiroIcons.image(for: name, pointSize: size)
            ?? UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: weight))
    }

    /// Text on the trailing side: right in English, left in Arabic.
    static var trailing: NSTextAlignment {
        UIApplication.shared.userInterfaceLayoutDirection == .rightToLeft ? .left : .right
    }

    static func vstack(_ views: [UIView], spacing: CGFloat = 0, alignment: UIStackView.Alignment = .fill) -> UIStackView {
        let s = UIStackView(arrangedSubviews: views)
        s.axis = .vertical
        s.spacing = spacing
        s.alignment = alignment
        return s
    }

    static func hstack(_ views: [UIView], spacing: CGFloat = 0, alignment: UIStackView.Alignment = .center) -> UIStackView {
        let s = UIStackView(arrangedSubviews: views)
        s.axis = .horizontal
        s.spacing = spacing
        s.alignment = alignment
        return s
    }
}

/// Light grey rounded panel with padding.
final class PanelView: UIView {
    let content: UIView

    init(_ content: UIView, padding: CGFloat = 16, color: UIColor = Bank.panel, radius: CGFloat = 16) {
        self.content = content
        super.init(frame: .zero)
        backgroundColor = color
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: padding),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Small pill tag such as "Balance", "AED" or "Recommended".
final class TagLabel: UIView {
    enum Kind { case dark, outline, highlight, info }
    private let label = UILabel()

    var text: String? {
        get { label.text }
        set { label.text = newValue }
    }

    init(_ text: String, _ kind: Kind = .outline, icon: String? = nil) {
        super.init(frame: .zero)
        layer.cornerRadius = 6
        layer.cornerCurve = .continuous
        label.text = text
        label.font = Bank.font(.semibold, 11, .caption2)
        label.adjustsFontForContentSizeCategory = true
        let row = Bank.hstack([label], spacing: 4)
        if let icon, let image = Bank.symbol(icon, 10) {
            let iv = UIImageView(image: image)
            row.insertArrangedSubview(iv, at: 0)
            iv.tintColor = Bank.blue
        }
        switch kind {
        case .dark: backgroundColor = Bank.ink; label.textColor = .white
        case .outline: layer.borderWidth = 1; layer.borderColor = Bank.ink.withAlphaComponent(0.6).cgColor; label.textColor = Bank.ink
        case .highlight: backgroundColor = Bank.amber; label.textColor = Bank.amberText
        case .info: backgroundColor = Bank.blueSoft; label.textColor = Bank.blue
        }
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Pill buttons: filled navy, or white with a navy outline.
final class BankButton: UIButton {
    enum Style { case filled, outline }

    init(_ title: String, icon: String? = nil, style: Style = .filled, size: CGFloat = 15) {
        super.init(frame: .zero)
        var c: UIButton.Configuration = style == .filled ? .filled() : .plain()
        c.cornerStyle = .capsule
        c.baseBackgroundColor = Bank.ink
        c.baseForegroundColor = style == .filled ? .white : Bank.ink
        c.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Bank.font(.bold, size, .headline)]))
        if let icon { c.image = Bank.symbol(icon, 13, .bold); c.imagePadding = 6 }
        c.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        if style == .outline {
            c.background.strokeColor = Bank.ink
            c.background.strokeWidth = 1
            c.background.backgroundColor = .white
        }
        configuration = Bank.glass(c, prominent: style == .filled, tint: Bank.ink, button: self) ?? c
        configurationUpdateHandler = { b in b.alpha = b.isEnabled ? (b.isHighlighted && !Bank.usesGlass ? 0.85 : 1) : 0.4 }
        heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Round blue action with a caption under it ("Add money", "Card details", "Lock card").
final class QuickActionButton: UIControl {
    private let iconView = UIImageView()
    private let caption = Bank.label("", .semibold, 13, color: Bank.muted, style: .footnote)

    init(title: String, icon: String) {
        super.init(frame: .zero)
        // iOS 26: a tinted Liquid Glass circle that reacts to touch; before: a flat blue circle.
        let circle = Bank.glassCircle(tint: nil) ?? UIView()
        if !(circle is UIVisualEffectView) { circle.backgroundColor = Bank.blue }
        circle.layer.cornerRadius = 28
        circle.layer.cornerCurve = .continuous
        circle.clipsToBounds = true
        circle.isUserInteractionEnabled = false
        iconView.tintColor = circle is UIVisualEffectView ? Bank.blue : .white
        iconView.translatesAutoresizingMaskIntoConstraints = false
        ((circle as? UIVisualEffectView)?.contentView ?? circle).addSubview(iconView)
        caption.textAlignment = .center
        caption.numberOfLines = 2
        let stack = Bank.vstack([circle, caption], spacing: 8, alignment: .center)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            circle.widthAnchor.constraint(equalToConstant: 56),
            circle.heightAnchor.constraint(equalToConstant: 56),
            iconView.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        setTitle(title, icon: icon)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.7 : 1 } }

    func setTitle(_ title: String, icon: String) {
        caption.text = title
        iconView.image = Bank.symbol(icon, 20)
        accessibilityLabel = title
    }
}

// MARK: - Apple's design on iOS 26 (Liquid Glass)

extension UIButton {
    /// iOS 26: iOS draws this button itself as Apple's Liquid Glass button, keeping its title or icon.
    /// `prominent`: filled with `tint` (the main action on a screen); otherwise clear glass with `tint` for the
    /// text and icon. A button with the same width and height becomes a glass circle. Before iOS 26 nothing changes.
    func useSystemGlass(prominent: Bool = false, tint: UIColor = Bank.ink) {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            var g: UIButton.Configuration = prominent ? .prominentGlass() : .glass()
            g.titleLineBreakMode = .byTruncatingTail
            if let old = configuration {
                g.attributedTitle = old.attributedTitle
                g.image = old.image
                g.imagePadding = old.imagePadding
                g.imagePlacement = old.imagePlacement
                g.contentInsets = old.contentInsets
                g.preferredSymbolConfigurationForImage = old.preferredSymbolConfigurationForImage
            } else {
                g.image = image(for: .normal)
                if let t = attributedTitle(for: .normal), let a = try? AttributedString(t, including: \.uiKit) {
                    g.attributedTitle = a
                } else if let t = title(for: .normal) {
                    g.title = t
                }
            }
            g.baseForegroundColor = prominent ? .white : tint
            tintColor = tint
            backgroundColor = nil
            layer.cornerRadius = 0
            layer.borderWidth = 0
            configurationUpdateHandler = nil
            configuration = g
        }
        #endif
    }
}

extension Bank {
    /// True when the app is built with the iOS 26 SDK (Xcode 26) and runs on iOS 26 or later. Then buttons use
    /// Apple's glass styles; on iOS 15–18 they keep the flat house style.
    static var usesGlass: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    /// The same button as a glass one: prominent (filled with `tint`) for the main action, clear glass otherwise.
    /// Keeps the title, icon and padding of `base`. Nil before iOS 26.
    static func glass(_ base: UIButton.Configuration, prominent: Bool, tint: UIColor, button: UIButton) -> UIButton.Configuration? {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            var g: UIButton.Configuration = prominent ? .prominentGlass() : .glass()
            g.titleLineBreakMode = .byTruncatingTail
            g.attributedTitle = base.attributedTitle
            g.image = base.image
            g.imagePadding = base.imagePadding
            g.imagePlacement = base.imagePlacement
            g.contentInsets = base.contentInsets
            g.baseForegroundColor = prominent ? .white : tint
            button.tintColor = tint
            return g
        }
        #endif
        return nil
    }

    /// A round tinted glass background that reacts to touch. Nil before iOS 26.
    static func glassCircle(tint: UIColor?) -> UIView? {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect()
            effect.tintColor = tint
            effect.isInteractive = true
            return UIVisualEffectView(effect: effect)
        }
        #endif
        return nil
    }
}

/// Note shown on every money screen until a licensed partner is connected in Diraco Pay.
final class SandboxBanner: UIView {
    init() {
        super.init(frame: .zero)
        let icon = UIImageView(image: Bank.symbol("testtube.2", 13))
        icon.tintColor = Bank.amberText
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let text = Bank.label("Sandbox: sample balance and cards. No money moves.", .semibold, 12,
                              color: Bank.amberText, style: .caption1, lines: 0)
        let panel = PanelView(Bank.hstack([icon, text], spacing: 8), padding: 10, color: Bank.amber, radius: 10)
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
