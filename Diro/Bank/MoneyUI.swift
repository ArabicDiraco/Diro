import UIKit

/// Small pieces shared by the money screens (accounts, exchange, abroad, scheduled, requests, spending, virtual cards).
enum MoneyUI {
    /// A text field on a soft grey panel.
    static func field(_ placeholder: String, keyboard: UIKeyboardType = .default, label: String? = nil) -> (UITextField, UIView) {
        let t = UITextField()
        t.placeholder = placeholder
        t.font = Bank.font(.regular, 16)
        t.keyboardType = keyboard
        t.accessibilityLabel = label ?? placeholder
        t.autocorrectionType = .no
        return (t, PanelView(t, padding: 14, color: Bank.panel, radius: 12))
    }

    /// "12,50" or "12.50" → 12.5; nil when it isn't a positive amount.
    static func amount(_ text: String?) -> Decimal? {
        let clean = (text ?? "").replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let v = Decimal(string: clean, locale: Locale(identifier: "en_US_POSIX")), v > 0 else { return nil }
        return v
    }

    /// "€ 320.00"
    static func money(_ v: Decimal, _ c: MoneyStore.Currency) -> String {
        "\(c.rawValue) \(WalletStore.shared.amount(v))"
    }

    /// A small coloured label: "Checked", "Waiting", "Paused".
    static func pill(_ text: String, _ fg: UIColor, _ bg: UIColor) -> UIView {
        PanelView(Bank.label(text, .semibold, 12, color: fg, style: .caption1), padding: 6, color: bg, radius: 10)
    }

    /// A row-wide button that shows the current choice and opens a menu of the others.
    static func picker(_ title: String, current: String, options: [String], onPick: @escaping (String) -> Void) -> UIView {
        var c = UIButton.Configuration.plain()
        c.baseForegroundColor = Bank.text
        c.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
        c.attributedTitle = AttributedString(current, attributes: AttributeContainer([.font: Bank.font(.bold, 16)]))
        c.image = Bank.symbol("chevron.up.chevron.down", 12)
        c.imagePlacement = .trailing
        c.imagePadding = 8
        let b = UIButton(configuration: c)
        b.contentHorizontalAlignment = .leading
        b.showsMenuAsPrimaryAction = true
        b.menu = UIMenu(children: options.map { o in
            UIAction(title: o, state: o == current ? .on : .off) { _ in onPick(o) }
        })
        b.accessibilityLabel = "\(title): \(current)"
        b.backgroundColor = Bank.panel
        b.layer.cornerRadius = 12
        return b
    }

    /// The grey line under a confirm button: sandbox, or what the backend does.
    static func footnote(_ text: String) -> UILabel {
        Bank.label(text, .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
    }

    /// "Sandbox: … No money moves." when Diraco Pay banking isn't connected.
    static var sandboxNote: String {
        BankingAPI.isConnected ? "Sent to Diraco Pay, which checks and books it." : "Sandbox: sample data. No money moves."
    }

    static func errorAlert(_ error: Error, on vc: UIViewController) {
        let a = UIAlertController(title: "Not done", message: error.localizedDescription, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        vc.present(a, animated: true)
    }

    /// Asks for Face ID (when that's on) before money goes out.
    static func confirm(_ reason: String, then work: @escaping () -> Void) {
        AppLock.confirm(reason, then: work)
    }

    /// Money going out: Face ID (when on), then a code from the authenticator app (when two-factor is on).
    static func confirm(_ reason: String, on vc: UIViewController, then work: @escaping () -> Void) {
        TwoFactor.confirm(reason, on: vc, then: work)
    }
}
