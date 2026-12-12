import UIKit

/// A Diraco card: navy-to-blue gradient, thin curved lines, the globe mark from the brand kit,
/// a contactless symbol, the card type and the last four digits.
final class PaymentCardView: UIView {
    private let gradient = CAGradientLayer()
    private let lines = CAShapeLayer()
    private let kindLabel = Bank.label("", .semibold, 12, color: UIColor.white.withAlphaComponent(0.8), style: .caption1)
    private let numberLabel = Bank.label("", .bold, 16, color: .white, style: .headline)
    private let lockBadge = UIImageView(image: Bank.symbol("lock.fill", 14))

    init(card: WalletStore.Card) {
        super.init(frame: .zero)
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        clipsToBounds = true

        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(gradient)
        lines.strokeColor = UIColor.white.withAlphaComponent(0.10).cgColor
        lines.fillColor = UIColor.clear.cgColor
        lines.lineWidth = 1
        layer.addSublayer(lines)

        let globe = UIImageView(image: UIImage(named: "DiracoGlobe"))
        globe.contentMode = .scaleAspectFit
        let contactless = UIImageView(image: Bank.symbol("wave.3.right", 18))
        contactless.tintColor = .white
        lockBadge.tintColor = .white

        let spacer = UIView()
        let top = Bank.hstack([globe, spacer, lockBadge, contactless], spacing: 10)
        let bottom = Bank.vstack([kindLabel, numberLabel], spacing: 2)
        let column = Bank.vstack([top, UIView(), bottom])
        column.distribution = .equalSpacing
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            globe.widthAnchor.constraint(equalToConstant: 36),
            globe.heightAnchor.constraint(equalToConstant: 36),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
        ])
        isAccessibilityElement = true
        update(card)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(_ card: WalletStore.Card) {
        let physical = card.kind == .physical
        gradient.colors = physical
            ? [UIColor(hex: 0x0E2A3F).cgColor, UIColor(hex: 0x1B4061).cgColor]
            : [UIColor(hex: 0x1E3F7A).cgColor, Bank.blue.cgColor, UIColor(hex: 0x4D74A4).cgColor]
        kindLabel.text = card.kind.rawValue.uppercased() + " CARD"
        numberLabel.text = "•••• •••• •••• \(card.last4)"
        lockBadge.isHidden = !card.isLocked
        alpha = card.isLocked ? 0.75 : 1
        accessibilityLabel = "\(card.name) ending \(card.last4)\(card.isLocked ? ", locked" : "")"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
        let path = UIBezierPath()
        let w = bounds.width, h = bounds.height
        for i in 0..<9 {
            let o = CGFloat(i) * 14
            path.move(to: CGPoint(x: w * 0.35 + o, y: h))
            path.addQuadCurve(to: CGPoint(x: w + 20, y: h * 0.1 + o * 0.6), controlPoint: CGPoint(x: w * 0.75 + o, y: h * 0.6))
        }
        lines.frame = bounds
        lines.path = path.cgPath
    }
}
