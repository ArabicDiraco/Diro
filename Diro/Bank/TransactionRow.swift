import UIKit

/// One line of activity: icon, title, detail and time, and the amount (green when money comes in).
final class TransactionRow: UIView {
    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    /// - Parameter redOutgoing: show money going out in red.
    init(_ t: WalletStore.Transaction, store: WalletStore = .shared, redOutgoing: Bool = false) {
        super.init(frame: .zero)
        let incoming = t.amount >= 0
        let icon: String
        switch t.kind {
        case .topUp: icon = "arrow.down.left"
        case .payment: icon = "bag"
        case .withdrawal: icon = "arrow.up.right"
        case .transfer: icon = "paperplane"
        case .received: icon = "arrow.down.left"
        }
        let badge = UIView()
        badge.backgroundColor = incoming ? Bank.greenSoft : Bank.blueSoft
        badge.layer.cornerRadius = 20
        let iv = UIImageView(image: Bank.symbol(icon, 15))
        iv.tintColor = incoming ? Bank.green : Bank.ink
        iv.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(iv)

        let title = Bank.label(t.title, .bold, 15, color: Bank.text)
        let detail = Bank.label("\(t.detail) · \(Self.time.string(from: t.date))", .regular, 12,
                                color: Bank.muted, style: .caption1, lines: 2)
        let texts = Bank.vstack([title, detail], spacing: 2)
        let amount = Bank.label(store.signed(t.amount), .bold, 15, color: incoming ? Bank.green : (redOutgoing ? Bank.red : Bank.text))
        amount.setContentCompressionResistancePriority(.required, for: .horizontal)
        amount.setContentHuggingPriority(.required, for: .horizontal)

        let row = Bank.hstack([badge, texts, amount], spacing: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 40),
            badge.heightAnchor.constraint(equalToConstant: 40),
            iv.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "\(t.title), \(store.signed(t.amount)), \(detail.text ?? "")"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
