import UIKit

/// Look ahead: payments that are scheduled or expected in the coming weeks, filtered by
/// Scheduled, Projected or All. The sample wallet has none yet, so the screen shows how far ahead
/// you can look and that nothing is planned until then.
final class LookAheadViewController: UIViewController {
    /// How far ahead the screen looks.
    static let days = 30

    private let filter = UISegmentedControl(items: ["Scheduled", "Projected", "All"])
    private let message = Bank.label("", .regular, 16, color: Bank.text, style: .body, lines: 0)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page

        let close = Self.roundButton("xmark", label: "Close") { [weak self] in self?.dismiss(animated: true) }
        let info = Self.roundButton("icon-info", label: "About Look ahead") { [weak self] in self?.showInfo() }
        let title = Bank.label("Look ahead", .bold, 18, color: Bank.text, style: .headline)
        title.textAlignment = .center
        title.accessibilityTraits = .header
        let bar = Bank.hstack([close, title, info], spacing: 8)
        bar.distribution = .equalCentering

        filter.selectedSegmentIndex = 2
        filter.selectedSegmentTintColor = .white
        filter.backgroundColor = Bank.panel
        filter.setTitleTextAttributes([.font: Bank.font(.semibold, 14), .foregroundColor: Bank.muted], for: .normal)
        filter.setTitleTextAttributes([.font: Bank.font(.bold, 14), .foregroundColor: Bank.text], for: .selected)
        filter.addTarget(self, action: #selector(update), for: .valueChanged)

        let art = LookAheadArt()
        message.textAlignment = .center

        for v in [bar, filter, art, message] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            filter.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 20),
            filter.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            filter.widthAnchor.constraint(equalToConstant: 300),
            filter.heightAnchor.constraint(equalToConstant: 36),
            art.topAnchor.constraint(equalTo: filter.bottomAnchor, constant: 20),
            art.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            art.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            art.heightAnchor.constraint(equalTo: art.widthAnchor, multiplier: 0.74),
            message.topAnchor.constraint(equalTo: art.bottomAnchor, constant: 28),
            message.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            message.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
        ])
        update()
    }

    /// The text under the picture, for the chosen filter.
    @objc private func update() {
        let until = Calendar.current.date(byAdding: .day, value: Self.days, to: Date()) ?? Date()
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("d MMMM")
        let what: String
        switch filter.selectedSegmentIndex {
        case 0: what = "scheduled payments"
        case 1: what = "projected payments"
        default: what = "projected or scheduled payments"
        }
        message.text = "You can look ahead up to \(f.string(from: until)).\nUntil that date you have no \(what)."
    }

    private func showInfo() {
        let a = UIAlertController(
            title: "Look ahead",
            message: "Scheduled: payments you have set for a date, such as a transfer next week.\n\nProjected: payments Diro expects because they come back regularly, such as a monthly subscription.\n\nSandbox: no payments are planned yet. They appear here once Diraco Pay offers scheduled payments.",
            preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }

    private static func roundButton(_ icon: String, label: String, action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system, primaryAction: UIAction { _ in action() })
        b.setImage(Bank.symbol(icon, 16), for: .normal)
        b.tintColor = Bank.text
        b.backgroundColor = Bank.panel
        b.layer.cornerRadius = 22
        b.accessibilityLabel = label
        b.widthAnchor.constraint(equalToConstant: 44).isActive = true
        b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        b.useSystemGlass(tint: Bank.text)
        return b
    }
}

// MARK: - Picture

/// A calm landscape drawn in code: sky, a peach sun, soft clouds, two rows of hills with trees,
/// and a road that runs towards the horizon.
final class LookAheadArt: UIView {
    private let sky = CAGradientLayer()
    private let sun = CAShapeLayer()
    private let clouds = CAShapeLayer()
    private let backHill = CAShapeLayer()
    private let frontHill = CAShapeLayer()
    private let road = CAShapeLayer()
    private let trunks = CAShapeLayer()
    private let crowns = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = false
        clipsToBounds = true
        sky.colors = [UIColor(hex: 0xD6E7F6).cgColor, UIColor(hex: 0xA9CBEA).cgColor]
        sun.fillColor = UIColor(hex: 0xFEC9B1).cgColor
        clouds.fillColor = UIColor.white.withAlphaComponent(0.65).cgColor
        backHill.fillColor = UIColor(hex: 0x86B5E0).cgColor
        frontHill.fillColor = UIColor(hex: 0x5E97CF).cgColor
        road.fillColor = UIColor(hex: 0xEAF0F9).cgColor
        trunks.strokeColor = UIColor(hex: 0x2F6AA6).cgColor
        trunks.lineWidth = 2
        trunks.lineCap = .round
        crowns.fillColor = UIColor(hex: 0x3E7DBE).cgColor
        for l in [sky, sun, clouds, backHill, trunks, crowns, frontHill, road] { layer.addSublayer(l) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        let p = { (x: CGFloat, y: CGFloat) in CGPoint(x: x * w, y: y * h) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [sky, sun, clouds, backHill, frontHill, road, trunks, crowns] { l.frame = bounds }

        sun.path = UIBezierPath(ovalIn: CGRect(x: 0.74 * w, y: 0.14 * h, width: 0.1 * w, height: 0.1 * w)).cgPath

        let cloudPath = UIBezierPath()
        for (x, y, cw, ch) in [(0.14, 0.16, 0.22, 0.09), (0.46, 0.08, 0.18, 0.08), (0.62, 0.3, 0.13, 0.065)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            let r = CGRect(x: x * w, y: y * h, width: cw * w, height: ch * h)
            cloudPath.append(UIBezierPath(roundedRect: r, cornerRadius: r.height / 2))
            let puff = CGRect(x: r.minX + r.width * 0.2, y: r.minY - r.height * 0.45, width: r.height * 1.2, height: r.height * 1.2)
            cloudPath.append(UIBezierPath(ovalIn: puff))
        }
        clouds.path = cloudPath.cgPath

        let back = UIBezierPath()
        back.move(to: p(0, 0.7))
        back.addQuadCurve(to: p(0.38, 0.62), controlPoint: p(0.2, 0.58))
        back.addQuadCurve(to: p(0.72, 0.68), controlPoint: p(0.55, 0.66))
        back.addQuadCurve(to: p(1, 0.6), controlPoint: p(0.88, 0.58))
        back.addLine(to: p(1, 1)); back.addLine(to: p(0, 1)); back.close()
        backHill.path = back.cgPath

        let front = UIBezierPath()
        front.move(to: p(0, 0.84))
        front.addQuadCurve(to: p(0.5, 0.76), controlPoint: p(0.25, 0.72))
        front.addQuadCurve(to: p(1, 0.82), controlPoint: p(0.78, 0.8))
        front.addLine(to: p(1, 1)); front.addLine(to: p(0, 1)); front.close()
        frontHill.path = front.cgPath

        let r = UIBezierPath()
        r.move(to: p(0.38, 1))
        r.addQuadCurve(to: p(0.49, 0.75), controlPoint: p(0.56, 0.86))
        r.addLine(to: p(0.515, 0.75))
        r.addQuadCurve(to: p(0.64, 1), controlPoint: p(0.64, 0.86))
        r.close()
        road.path = r.cgPath

        let t = UIBezierPath(), c = UIBezierPath()
        for (x, y, size) in [(0.12, 0.66, 0.05), (0.2, 0.7, 0.032), (0.82, 0.62, 0.05), (0.9, 0.66, 0.03)] as [(CGFloat, CGFloat, CGFloat)] {
            let base = p(x, y + size * 2.2)
            t.move(to: base)
            t.addLine(to: p(x, y))
            c.append(UIBezierPath(ovalIn: CGRect(x: x * w - size * w, y: y * h - size * w * 1.2, width: size * 2 * w, height: size * 2 * w)))
        }
        trunks.path = t.cgPath
        crowns.path = c.cgPath
        sky.frame = bounds
        CATransaction.commit()
    }
}
