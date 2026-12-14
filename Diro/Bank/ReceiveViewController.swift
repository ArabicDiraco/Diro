import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Receive money: your personal pay link on the Diro site (`https://<diro>/t/{token}`) as a QR code and an address
/// to copy or share, a way to ask for a set amount, and the payments that came in. Whoever has the link pays on
/// the Diro site without an account; the payment lands in your balance and Activity (see `DiroAccountService`).
final class ReceiveViewController: AccountScreen, UITextFieldDelegate {
    private let service = DiroAccountService.shared
    private let amountField = UITextField()

    init() {
        super.init(title: "Receive money")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        amountField.placeholder = "0.00"
        amountField.font = Bank.font(.heavy, 32, .title1)
        amountField.adjustsFontForContentSizeCategory = true
        amountField.textColor = Bank.text
        amountField.keyboardType = .decimalPad
        amountField.delegate = self
        amountField.accessibilityLabel = "Amount to ask for, in \(WalletStore.shared.currency)"
        super.viewDidLoad()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { await service.refresh() }
    }

    override func render() {
        let url = service.payURL()
        let linkText = url.absoluteString.replacingOccurrences(of: "https://", with: "")

        // Your pay link: QR code, address, Copy and Share.
        let qr = UIImageView(image: Self.qrCode(for: url.absoluteString, side: 600))
        qr.contentMode = .scaleAspectFit
        qr.layer.magnificationFilter = .nearest
        qr.accessibilityLabel = "QR code of your pay link"
        qr.isAccessibilityElement = true
        let qrCard = PanelView(qr, padding: 14, color: .white, radius: 20)
        qrCard.widthAnchor.constraint(equalToConstant: 220).isActive = true
        qrCard.heightAnchor.constraint(equalToConstant: 220).isActive = true

        let title = Bank.label("Your pay link", .semibold, 13, color: Bank.blue, style: .footnote)
        let link = Bank.label(linkText, .bold, 15, color: Bank.text)
        link.lineBreakMode = .byTruncatingMiddle
        link.textAlignment = .center
        let copy = SmallButton("Copy link") { [weak self] b in self?.copy(url.absoluteString, button: b) }
        let shareButton = SmallButton("Share") { [weak self] b in
            self?.share([L("Pay me with Diro: \(url.absoluteString)"), url], from: b)
        }
        let hero = PanelView(Bank.vstack([
            title, qrCard, link, Bank.hstack([copy, shareButton], spacing: 8),
        ], spacing: 14, alignment: .center), padding: 20, color: Bank.blueSoft, radius: 20)

        // Ask for an amount: the same link with ?amount=…
        let currency = Bank.label(store.currency, .semibold, 15, color: Bank.muted)
        currency.setContentHuggingPriority(.required, for: .horizontal)
        let askButton = BankButton("Share request", icon: "arrow.up.right", size: 15)
        askButton.addAction(UIAction { [weak self] _ in self?.shareRequest(from: askButton) }, for: .touchUpInside)
        let ask = PanelView(Bank.vstack([
            Bank.hstack([amountField, currency], spacing: 8),
            Bank.label("They see this amount filled in on the Diro page.", .regular, 13, color: Bank.muted, style: .footnote, lines: 0),
            askButton,
        ], spacing: 12), padding: 16, color: Bank.panel, radius: 16)

        // What came in.
        let received = Array(store.receivedPayments.prefix(10))
        let list: UIView
        if received.isEmpty {
            list = PanelView(Bank.label("When someone pays your link, it shows up here, in Activity and in your balance.",
                                        .regular, 14, color: Bank.muted, lines: 0), padding: 16, color: Bank.panel, radius: 16)
        } else {
            list = PanelView(Bank.vstack(received.map { TransactionRow($0) }, spacing: 0), padding: 12, color: Bank.panel, radius: 16)
        }

        let howTitle = Bank.label("How it works", .bold, 15, color: Bank.text, style: .headline)
        let how = Bank.label("""
            Anyone with your link pays on the Diro site by card, Wero or bank, without an account. \
            Their payment is made on your Diraco Pay account and comes into your balance.
            """, .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
        let renew = UIButton(type: .system)
        renew.setAttributedTitle(NSAttributedString(string: "Make a new address", attributes: [
            .font: Bank.font(.semibold, 14), .foregroundColor: Bank.blue,
        ]), for: .normal)
        renew.contentHorizontalAlignment = .leading
        renew.addAction(UIAction { [weak self] _ in self?.confirmNewLink() }, for: .touchUpInside)

        add(hero, 16)
        add(SandboxBanner(), 28)
        add(caption("ASK FOR AN AMOUNT"), 8)
        add(ask, 28)
        add(caption("RECEIVED"), 8)
        add(list, 12)
        if !service.isLive {
            let simulate = BankButton("Simulate a payment", icon: "arrow.down.left", style: .outline, size: 15)
            simulate.addAction(UIAction { [weak self] _ in self?.service.simulatePayment() }, for: .touchUpInside)
            add(simulate, 28)
        } else {
            content.setCustomSpacing(28, after: list)
        }
        add(howTitle, 6)
        add(how, 8)
        add(renew, 0)
    }

    // MARK: Actions

    private func shareRequest(from source: UIView) {
        let amount = Decimal(string: (amountField.text ?? "").replacingOccurrences(of: ",", with: ".")) ?? 0
        guard amount > 0 else {
            amountField.becomeFirstResponder()
            return
        }
        view.endEditing(true)
        let url = service.payURL(amount: amount)
        share([L("Please pay me \(store.currency) \(store.amount(amount)) with Diro: \(url.absoluteString)"), url], from: source)
    }

    private func confirmNewLink() {
        let alert = UIAlertController(title: "Make a new address?",
                                      message: "Your current link and QR code stop working. People who have it will need the new one.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Make new address", style: .destructive) { [weak self] _ in
            Task { @MainActor in
                do { try await self?.service.newPayLink() } catch {
                    self?.notice("New address", error.localizedDescription)
                }
            }
        })
        present(alert, animated: true)
    }

    private func copy(_ text: String, button: UIButton) {
        UIPasteboard.general.string = text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let old = button.configuration?.attributedTitle
        button.configuration?.attributedTitle = AttributedString("Copied", attributes: AttributeContainer([.font: Bank.font(.semibold, 13, .footnote)]))
        UIAccessibility.post(notification: .announcement, argument: "Link copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { button.configuration?.attributedTitle = old }
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let next = ((textField.text ?? "") as NSString).replacingCharacters(in: range, with: string).replacingOccurrences(of: ",", with: ".")
        return next.range(of: #"^\d{0,6}(\.\d{0,2})?$"#, options: .regularExpression) != nil
    }

    // MARK: QR code

    /// A crisp QR code for `text`, drawn on this phone (no web service).
    static func qrCode(for text: String, side: CGFloat) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, floor(side / output.extent.width))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// "AED 40.00 received from Omar": a short banner at the top of the screen when money comes in.
enum ReceivedBanner {
    static func show(_ t: WalletStore.Transaction, in host: UIView) {
        let store = WalletStore.shared
        let who = t.title.hasPrefix("From ") ? String(t.title.dropFirst(5)) : t.title
        let icon = UIImageView(image: Bank.symbol("arrow.down.left", 15))
        icon.tintColor = Bank.green
        let text = Bank.label("\(store.currency) \(store.amount(t.amount)) received from \(who)", .bold, 14, color: Bank.text, lines: 2)
        let banner = PanelView(Bank.hstack([icon, text], spacing: 10), padding: 14, color: Bank.greenSoft, radius: 16)
        banner.translatesAutoresizingMaskIntoConstraints = false
        banner.alpha = 0
        host.addSubview(banner)
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor, constant: 8),
            banner.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16),
            banner.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),
        ])
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIAccessibility.post(notification: .announcement, argument: text.text)
        UIView.animate(withDuration: 0.25) { banner.alpha = 1 }
        UIView.animate(withDuration: 0.3, delay: 3.5, options: []) { banner.alpha = 0 } completion: { _ in banner.removeFromSuperview() }
    }
}
