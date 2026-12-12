import UIKit

/// First screen of the app: a dark landing page with a blue glow, the Arabic Diraco logo,
/// three short pages and a round button that goes to the next page.
final class OnboardingViewController: UIViewController {

    struct Page {
        let lead: String
        let emphasis: String
        let body: String
    }

    static let pages = [
        Page(lead: "Quick and safe", emphasis: "link payments.",
             body: "Pay Diraco Pay links and QR codes by card or crypto, in a few taps."),
        Page(lead: "No account", emphasis: "needed to pay.",
             body: "Type your name, and an email if you want the receipt sent to you."),
        Page(lead: "A receipt", emphasis: "every time.",
             body: "Keep your receipts in one place and see them again any time."),
    ]

    /// Called when the person taps the button on the last page.
    var onFinish: (() -> Void)?

    private var index = 0
    private let background = GlowBackgroundView()
    private let logo = UIImageView(image: UIImage(named: "DiracoLogoNegative"))
    private let headline = UILabel()
    private let body = UILabel()
    private let indicator = PageIndicatorView(count: OnboardingViewController.pages.count)
    private let nextButton = UIButton(type: .system)
    private let text = UIStackView()

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }   // the top of the screen is light

    override func viewDidLoad() {
        super.viewDidLoad()
        BrandFonts.register()
        view.backgroundColor = Palette.ink

        background.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(background)

        logo.contentMode = .scaleAspectFit
        logo.accessibilityLabel = "Arabic Diraco"
        logo.isAccessibilityElement = true

        headline.numberOfLines = 0
        headline.adjustsFontForContentSizeCategory = true
        headline.accessibilityTraits = .header

        body.numberOfLines = 0
        body.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: BrandFonts.semiBold(15))
        body.adjustsFontForContentSizeCategory = true
        body.textColor = UIColor.white.withAlphaComponent(0.72)

        var config = UIButton.Configuration.filled()
        config.image = UIImage(systemName: "arrow.right",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        config.baseBackgroundColor = .white
        config.baseForegroundColor = Palette.ink
        config.cornerStyle = .capsule
        nextButton.configuration = config
        nextButton.addTarget(self, action: #selector(nextTapped), for: .touchUpInside)

        text.addArrangedSubview(headline)
        text.addArrangedSubview(body)
        text.axis = .vertical
        text.spacing = 16

        for v in [logo, text, indicator, nextButton] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: view.topAnchor),
            background.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            nextButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
            nextButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -24),
            nextButton.widthAnchor.constraint(equalToConstant: 60),
            nextButton.heightAnchor.constraint(equalToConstant: 60),

            indicator.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            indicator.centerYAnchor.constraint(equalTo: nextButton.centerYAnchor),

            text.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            text.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
            text.bottomAnchor.constraint(equalTo: nextButton.topAnchor, constant: -40),

            logo.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            logo.bottomAnchor.constraint(equalTo: text.topAnchor, constant: -56),
            logo.widthAnchor.constraint(equalToConstant: 180),
            logo.heightAnchor.constraint(equalTo: logo.widthAnchor, multiplier: 320.0 / 1206.0),
        ])

        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            view.addGestureRecognizer(swipe)
        }

        show(page: 0, animated: false)
    }

    // MARK: Pages

    private func show(page: Int, animated: Bool) {
        index = page
        let p = Self.pages[page]
        let isLast = page == Self.pages.count - 1

        let update = {
            self.headline.attributedText = Self.headlineText(p)
            self.body.text = p.body
        }
        if animated {
            UIView.transition(with: text, duration: 0.25, options: .transitionCrossDissolve, animations: update)
        } else {
            update()
        }
        indicator.setCurrent(page, animated: animated)
        nextButton.accessibilityLabel = isLast ? "Get started" : "Next"
        UIAccessibility.post(notification: .layoutChanged, argument: headline)
    }

    private static func headlineText(_ p: Page) -> NSAttributedString {
        let metrics = UIFontMetrics(forTextStyle: .largeTitle)
        let s = NSMutableAttributedString(string: p.lead + "\n", attributes: [
            .font: metrics.scaledFont(for: BrandFonts.semiBold(34)),
            .foregroundColor: UIColor.white.withAlphaComponent(0.92),
        ])
        s.append(NSAttributedString(string: p.emphasis, attributes: [
            .font: metrics.scaledFont(for: BrandFonts.extraBold(34)),
            .foregroundColor: UIColor.white,
        ]))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.05
        s.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: s.length))
        return s
    }

    @objc private func nextTapped() {
        if index < Self.pages.count - 1 {
            show(page: index + 1, animated: true)
        } else {
            onFinish?()
        }
    }

    @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
        if gesture.direction == .left, index < Self.pages.count - 1 {
            show(page: index + 1, animated: true)
        } else if gesture.direction == .right, index > 0 {
            show(page: index - 1, animated: true)
        }
    }
}

// MARK: - Colours

enum Palette {
    /// Near-black with a hint of navy.
    static let ink = UIColor(red: 0.024, green: 0.039, blue: 0.075, alpha: 1)       // #060A13
    /// Deep blue of the glow.
    static let glow = UIColor(red: 0.106, green: 0.231, blue: 0.659, alpha: 1)      // #1B3BA8
    /// Brand Badge Blue (#2B57A0), for the edge of the glow.
    static let badgeBlue = UIColor(red: 0.169, green: 0.341, blue: 0.627, alpha: 1)
}

// MARK: - Background

/// Soft light at the top fading into a deep-blue glow, then into near-black.
final class GlowBackgroundView: UIView {
    private let topLight = CAGradientLayer()
    private let glow = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = Palette.ink

        glow.type = .radial
        glow.colors = [Palette.glow.cgColor, Palette.glow.withAlphaComponent(0.55).cgColor, Palette.ink.withAlphaComponent(0).cgColor]
        glow.locations = [0, 0.5, 1]
        layer.addSublayer(glow)

        topLight.colors = [
            UIColor(white: 0.88, alpha: 0.95).cgColor,
            UIColor(white: 0.80, alpha: 0.55).cgColor,
            Palette.badgeBlue.withAlphaComponent(0.30).cgColor,
            Palette.glow.withAlphaComponent(0).cgColor,
        ]
        topLight.locations = [0, 0.2, 0.55, 1]
        layer.addSublayer(topLight)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        // Radial glow centred a third of the way down, wider than the screen.
        let size = max(w, h) * 1.1
        glow.frame = CGRect(x: w / 2 - size / 2, y: h * 0.32 - size / 2, width: size, height: size)
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        topLight.frame = CGRect(x: 0, y: 0, width: w, height: h * 0.42)
    }
}

// MARK: - Page indicator

/// A long pill for the current page and small dots for the others.
final class PageIndicatorView: UIView {
    private var bars: [UIView] = []
    private var widths: [NSLayoutConstraint] = []

    init(count: Int) {
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .updatesFrequently
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        for _ in 0..<count {
            let bar = UIView()
            bar.layer.cornerRadius = 3
            bar.translatesAutoresizingMaskIntoConstraints = false
            let width = bar.widthAnchor.constraint(equalToConstant: 6)
            NSLayoutConstraint.activate([width, bar.heightAnchor.constraint(equalToConstant: 6)])
            stack.addArrangedSubview(bar)
            bars.append(bar)
            widths.append(width)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setCurrent(_ current: Int, animated: Bool) {
        accessibilityValue = "Page \(current + 1) of \(bars.count)"
        let apply = {
            for (i, bar) in self.bars.enumerated() {
                self.widths[i].constant = i == current ? 40 : 6
                bar.backgroundColor = i == current ? .white : UIColor.white.withAlphaComponent(0.3)
            }
            self.layoutIfNeeded()
        }
        animated ? UIView.animate(withDuration: 0.3, animations: apply) : apply()
    }
}
