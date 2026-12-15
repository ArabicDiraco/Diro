import UIKit

/// Colours of the ArabicDiraco.auth sign-in pages (styles.scss, login.component.scss).
enum AuthColors {
    static let navy = UIColor(hex: 0x0E2A3F)        // --diraco-navy: button
    static let navyHover = UIColor(hex: 0x1B4061)   // --diraco-navy-hover: pressed button
    static let blue = UIColor(hex: 0x2B57A0)        // --diraco-blue: links, focus, checkbox
    static let text = UIColor(hex: 0x1A1A1A)
    static let muted = UIColor(hex: 0x374151)
    static let placeholder = UIColor(hex: 0x6B7280)
    static let inactive = UIColor(hex: 0x9CA3AF)
    static let border = UIColor(hex: 0xE5E7EB)
    static let inputBorder = UIColor(hex: 0xD1D5DB)
    static let chip = UIColor(hex: 0xFAFAFA)
    static let error = UIColor(hex: 0xDC2626)
    static let alertBackground = UIColor(hex: 0xFEF2F2)
    static let alertText = UIColor(hex: 0x991B1B)
    static let alertBorder = UIColor(hex: 0xFECACA)
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

// MARK: - Step track

/// Two labels with a line under each; the current and finished steps are dark with a navy line.
final class StepTrackView: UIStackView {
    private var labels: [UILabel] = []
    private var lines: [UIView] = []

    init(titles: [String]) {
        super.init(frame: .zero)
        axis = .horizontal
        spacing = 12
        distribution = .fillEqually
        for title in titles {
            let label = UILabel()
            label.text = title
            label.font = BrandFonts.scaled(BrandFonts.semiBold(12), .caption1)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            let line = UIView()
            line.translatesAutoresizingMaskIntoConstraints = false
            line.heightAnchor.constraint(equalToConstant: 2).isActive = true
            let item = UIStackView(arrangedSubviews: [label, line])
            item.axis = .vertical
            item.spacing = 8
            addArrangedSubview(item)
            labels.append(label)
            lines.append(line)
        }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setCurrent(_ current: Int) {
        for i in labels.indices {
            let reached = i <= current
            labels[i].textColor = reached ? AuthColors.text : AuthColors.inactive
            lines[i].backgroundColor = reached ? AuthColors.navy : AuthColors.border
            labels[i].accessibilityLabel = "\(labels[i].text ?? ""), step \(i + 1) of \(labels.count)"
            labels[i].accessibilityTraits = i == current ? [.staticText, .selected] : .staticText
        }
    }
}

// MARK: - Text field

/// 1 pt grey border, 4 pt corners; blue border and a soft blue ring while editing, red on error.
final class AuthTextField: UITextField {
    var hasError = false { didSet { updateBorder() } }
    private let ring = CALayer()

    init(placeholder: String) {
        super.init(frame: .zero)
        font = BrandFonts.scaled(BrandFonts.regular(15))
        adjustsFontForContentSizeCategory = true
        textColor = AuthColors.text
        backgroundColor = .white
        attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: AuthColors.placeholder,
            .font: BrandFonts.scaled(BrandFonts.regular(15)),
        ])
        layer.cornerRadius = 4
        layer.borderWidth = 1
        clipsToBounds = false
        ring.cornerRadius = 7
        ring.borderWidth = 3
        ring.borderColor = AuthColors.blue.withAlphaComponent(0.15).cgColor
        ring.isHidden = true
        layer.insertSublayer(ring, at: 0)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        addTarget(self, action: #selector(updateBorder), for: [.editingDidBegin, .editingDidEnd])
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        ring.frame = bounds.insetBy(dx: -3, dy: -3)
    }

    override func textRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: 16, dy: 12) }
    override func editingRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: 16, dy: 12) }
    override func placeholderRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: 16, dy: 12) }

    @objc private func updateBorder() {
        let editing = isFirstResponder
        layer.borderColor = (hasError ? AuthColors.error : editing ? AuthColors.blue : AuthColors.inputBorder).cgColor
        ring.isHidden = !editing || hasError
    }
}

// MARK: - Email chip

/// The email from step 1 on a light grey strip, with an Edit link.
final class EmailChipView: UIView {
    var email = "" { didSet { label.text = email; label.accessibilityLabel = "Email, \(email)" } }
    var onEdit: (() -> Void)?
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AuthColors.chip
        layer.cornerRadius = 4
        layer.borderWidth = 1
        layer.borderColor = AuthColors.border.cgColor

        label.font = BrandFonts.scaled(BrandFonts.regular(14), .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = AuthColors.text
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let edit = UIButton(type: .system)
        edit.setAttributedTitle(NSAttributedString(string: "Edit", attributes: [
            .font: BrandFonts.scaled(BrandFonts.semiBold(14), .subheadline),
            .foregroundColor: AuthColors.blue,
        ]), for: .normal)
        edit.accessibilityLabel = "Edit email"
        edit.setContentHuggingPriority(.required, for: .horizontal)
        edit.addTarget(self, action: #selector(editTapped), for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [label, edit])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func editTapped() { onEdit?() }
}

// MARK: - Agreement

/// A checkbox with its label; the whole row toggles.
final class AgreementView: UIControl {
    private(set) var isChecked = false
    var onChange: ((Bool) -> Void)?
    private let box = UIImageView()

    init(text: String) {
        super.init(frame: .zero)
        let label = UILabel()
        label.text = text
        label.font = BrandFonts.scaled(BrandFonts.regular(13), .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = AuthColors.muted
        label.numberOfLines = 0

        box.contentMode = .scaleAspectFit
        box.translatesAutoresizingMaskIntoConstraints = false
        box.isUserInteractionEnabled = false
        label.isUserInteractionEnabled = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(box)
        addSubview(label)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: leadingAnchor),
            box.topAnchor.constraint(equalTo: topAnchor, constant: 13),
            box.widthAnchor.constraint(equalToConstant: 18),
            box.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: box.trailingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])

        isAccessibilityElement = true
        accessibilityLabel = text
        addTarget(self, action: #selector(toggle), for: .touchUpInside)
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func toggle() {
        isChecked.toggle()
        update()
        onChange?(isChecked)
        sendActions(for: .valueChanged)
    }

    private func update() {
        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        box.image = UIImage(systemName: isChecked ? "checkmark.square.fill" : "square", withConfiguration: config)
        box.tintColor = isChecked ? AuthColors.blue : AuthColors.inputBorder
        accessibilityTraits = isChecked ? [.button, .selected] : .button
        accessibilityValue = isChecked ? "Checked" : "Not checked"
    }
}

// MARK: - Alert

/// Light red box for errors, like `.alert-error`.
final class AlertView: UIView {
    var message: String? { didSet { label.text = message } }
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AuthColors.alertBackground
        layer.cornerRadius = 6
        layer.borderWidth = 1
        layer.borderColor = AuthColors.alertBorder.cgColor
        label.font = BrandFonts.scaled(BrandFonts.regular(14), .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = AuthColors.alertText
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

// MARK: - Button

/// Full-width navy pill, bold white text; shows a spinner while loading.
final class PillButton: UIButton {

    override init(frame: CGRect) {
        super.init(frame: frame)
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = AuthColors.navy
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 24, bottom: 14, trailing: 24)
        config.imagePadding = 8
        configuration = config
        configurationUpdateHandler = { button in
            var c = button.configuration
            c?.baseBackgroundColor = button.isHighlighted ? AuthColors.navyHover : AuthColors.navy
            button.configuration = c
            button.alpha = button.isEnabled ? 1 : 0.7
        }
        // iOS 26: Apple's filled glass button in navy.
        useSystemGlass(prominent: true, tint: AuthColors.navy)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// - Parameter loading: text to show with a spinner, or nil for the normal title.
    func setTitle(_ title: String, loading: String?) {
        var c = configuration
        c?.attributedTitle = AttributedString(loading ?? title, attributes: AttributeContainer([
            .font: BrandFonts.scaled(BrandFonts.bold(16), .headline),
        ]))
        c?.showsActivityIndicator = loading != nil
        configuration = c
        isEnabled = loading == nil
    }
}

/// "Log in with AUTHENTIC": a white pill with a grey border and navy text, next to the navy Sign in pill.
final class AuthenticButton: UIButton {

    private let title = "Log in with AUTHENTIC"

    override init(frame: CGRect) {
        super.init(frame: frame)
        var config = UIButton.Configuration.plain()
        config.cornerStyle = .capsule
        config.baseForegroundColor = AuthColors.navy
        config.background.backgroundColor = .white
        config.background.strokeColor = AuthColors.inputBorder
        config.background.strokeWidth = 1
        config.image = UIImage(systemName: "faceid")
        config.imagePadding = 8
        config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 24, bottom: 14, trailing: 24)
        configuration = config
        configurationUpdateHandler = { button in
            var c = button.configuration
            c?.background.backgroundColor = button.isHighlighted ? AuthColors.chip : .white
            button.configuration = c
            button.alpha = button.isEnabled ? 1 : 0.7
        }
        accessibilityLabel = title
        setWorking(nil)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// - Parameter working: text to show with a spinner, or nil for "Log in with AUTHENTIC".
    func setWorking(_ working: String?) {
        var c = configuration
        c?.attributedTitle = AttributedString(working ?? title, attributes: AttributeContainer([
            .font: BrandFonts.scaled(BrandFonts.bold(16), .headline),
        ]))
        c?.showsActivityIndicator = working != nil
        configuration = c
        isEnabled = working == nil
    }
}
