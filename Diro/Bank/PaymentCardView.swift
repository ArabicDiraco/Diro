import UIKit

/// A Diraco card: the Arabic Diraco wordmark at the top left, the card type at the top right, the
/// last four digits at the bottom left, and three rising folded ribbons in the logo's colours
/// (peach, lavender, sky blue) at the bottom right. Physical cards are light, digital cards navy.
final class PaymentCardView: UIView {
    private let wordmark = UIImageView()
    private let kindLabel = Bank.label("", .heavy, 12, style: .caption1)
    private let numberLabel = UILabel()
    private let lockBadge = UIImageView(image: Bank.symbol("lock.fill", 13))
    private var ribbonLayers: [(face: CAGradientLayer, faceMask: CAShapeLayer, fold: CAGradientLayer, foldMask: CAShapeLayer)] = []

    /// Start and end colours of each ribbon, from the logo mark's gradient.
    private static let ribbonColors: [(UIColor, UIColor)] = [
        (UIColor(hex: 0xFEC9B1), UIColor(hex: 0xE6C2C2)),
        (UIColor(hex: 0xC1B9D5), UIColor(hex: 0x75A5DE)),
        (UIColor(hex: 0x75A5DE), UIColor(hex: 0x1688D6)),
    ]

    init(card: WalletStore.Card) {
        super.init(frame: .zero)
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        clipsToBounds = true

        let navy = UIColor(hex: 0x0E2A3F)
        for (start, end) in Self.ribbonColors {
            let fold = CAGradientLayer(), foldMask = CAShapeLayer()
            let face = CAGradientLayer(), faceMask = CAShapeLayer()
            // The fold is the same colours a little darker, so each ribbon looks bent.
            fold.colors = [start.mixed(with: navy, 0.18).cgColor, end.mixed(with: navy, 0.18).cgColor]
            face.colors = [start.cgColor, end.cgColor]
            for g in [fold, face] {
                g.startPoint = CGPoint(x: 0, y: 1)
                g.endPoint = CGPoint(x: 1, y: 0)
            }
            fold.mask = foldMask
            face.mask = faceMask
            layer.addSublayer(fold)
            layer.addSublayer(face)
            ribbonLayers.append((face, faceMask, fold, foldMask))
        }

        wordmark.contentMode = .scaleAspectFit
        kindLabel.textAlignment = Bank.trailing
        numberLabel.adjustsFontForContentSizeCategory = false
        let number = Bank.hstack([numberLabel, lockBadge], spacing: 8)

        for v in [wordmark, kindLabel, number] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            wordmark.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            wordmark.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            wordmark.widthAnchor.constraint(equalToConstant: 96),
            wordmark.heightAnchor.constraint(equalTo: wordmark.widthAnchor, multiplier: 48.0 / 181.0),
            kindLabel.centerYAnchor.constraint(equalTo: wordmark.centerYAnchor),
            kindLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            kindLabel.leadingAnchor.constraint(greaterThanOrEqualTo: wordmark.trailingAnchor, constant: 12),
            number.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            number.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
        ])
        isAccessibilityElement = true
        update(card)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(_ card: WalletStore.Card) {
        let physical = card.kind == .physical
        // Physical light, digital navy, virtual Diraco blue.
        backgroundColor = physical ? UIColor(hex: 0xEEF1F5) : card.isVirtual ? Bank.blue : UIColor(hex: 0x0E2A3F)
        let ink: UIColor = physical ? Bank.text : .white
        wordmark.image = UIImage(named: physical ? "DiracoLogo" : "DiracoLogoNegative")
        lockBadge.tintColor = ink
        lockBadge.isHidden = !card.isLocked

        let kind = card.kind == .physical ? "PHYSICAL" : card.singleUse ? "SINGLE USE" : card.isVirtual ? "VIRTUAL" : "DIGITAL"
        kindLabel.attributedText = NSAttributedString(string: kind, attributes: [
            .font: Bank.font(.heavy, 12), .foregroundColor: ink.withAlphaComponent(0.55), .kern: 1.0,
        ])
        // Small dots, then the last four digits.
        let number = NSMutableAttributedString(string: "•••• ", attributes: [
            .font: Bank.font(.bold, 12), .foregroundColor: ink, .kern: 2.0, .baselineOffset: 2.0,
        ])
        number.append(NSAttributedString(string: card.last4, attributes: [
            .font: Bank.font(.semibold, 17), .foregroundColor: ink, .kern: 0.4,
        ]))
        numberLabel.attributedText = number

        alpha = card.isLocked ? 0.75 : 1
        accessibilityLabel = "\(card.name) ending \(card.last4)\(card.isLocked ? ", locked" : "")"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layers, shape) in zip(ribbonLayers, Self.ribbons(in: bounds.size)) {
            place(layers.face, layers.faceMask, shape.face)
            place(layers.fold, layers.foldMask, shape.fold)
        }
        CATransaction.commit()
    }

    /// Sizes a ribbon part's gradient to the part's own bounds and cuts it to the polygon.
    private func place(_ gradient: CAGradientLayer, _ mask: CAShapeLayer, _ points: [CGPoint]) {
        let path = UIBezierPath()
        path.move(to: points[0])
        points.dropFirst().forEach { path.addLine(to: $0) }
        path.close()
        let box = path.bounds
        gradient.frame = box
        path.apply(CGAffineTransform(translationX: -box.minX, y: -box.minY))
        mask.frame = gradient.bounds
        mask.path = path.cgPath
    }

    /// Three ribbons rising to the right. Each has a front face and a darker fold that runs from
    /// its peak down to the bottom edge. Points are fractions of the card, so the art scales.
    static func ribbons(in size: CGSize) -> [(face: [CGPoint], fold: [CGPoint])] {
        (0..<3).map { i -> (face: [CGPoint], fold: [CGPoint]) in
            let x0 = 0.36 + CGFloat(i) * 0.235, top = 0.86 - CGFloat(i) * 0.2
            let rise: CGFloat = 0.075, peak = x0 + 0.13
            let a = CGPoint(x: x0, y: top + rise)
            let b = CGPoint(x: peak, y: top)
            let c = CGPoint(x: peak + (1 - top) * 0.38, y: 1)
            let d = CGPoint(x: x0 + 0.02, y: 1)
            let f = CGPoint(x: peak + (1 - top), y: 1)
            let scale = { (p: CGPoint) in CGPoint(x: p.x * size.width, y: p.y * size.height) }
            return ([a, b, c, d].map(scale), [b, f, c].map(scale))
        }
    }
}

private extension UIColor {
    /// This colour moved `amount` (0…1) of the way towards `other`.
    func mixed(with other: UIColor, _ amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * amount, green: g1 + (g2 - g1) * amount,
                       blue: b1 + (b2 - b1) * amount, alpha: a1 + (a2 - a1) * amount)
    }
}
