import AVFoundation
import DiracoPay
import UIKit

/// "Pay a link": scan a Diraco Pay QR code or paste a payment link (or its code), then pay it in
/// the Diro checkout (DiracoDiro, `https://<diro>/l/{code}`) in an in-app Safari sheet.
///
/// Only the code is taken from what was scanned or pasted, and the checkout address is always
/// built from `DiracoServices.checkoutBaseURL`, so a QR code can't send people to another site.
/// Card details are typed into the Diro page, never into this app; the Diraco Pay service key
/// stays on the Diro server.
final class PayLinkViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate, UITextFieldDelegate {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "diro.paylink.camera")
    private var preview: AVCaptureVideoPreviewLayer?
    private var lastRejected: String?
    private var opened = false

    private let cameraBox = UIView()
    private let cameraMessage = Bank.label("", .semibold, 14, color: Bank.muted, lines: 0)
    private let settingsButton = UIButton(type: .system)
    private let field = AuthTextField(placeholder: "Payment link or code")
    private let errorLabel = Bank.label("", .regular, 13, color: Bank.red, style: .footnote, lines: 0)
    private let continueButton = BankButton("Pay this link", size: 16)

    static func inSheet() -> UIViewController {
        let vc = PayLinkViewController()
        if let sheet = vc.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 24
        }
        return vc
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page

        let title = Bank.label("Pay a link", .bold, 17, color: Bank.text, style: .headline)
        title.textAlignment = .center
        title.accessibilityTraits = .header
        let close = UIButton(type: .system)
        close.setImage(Bank.symbol("xmark", 15, .bold), for: .normal)
        close.tintColor = Bank.text
        close.accessibilityLabel = "Close"
        close.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        close.useSystemGlass(tint: Bank.text)

        let hint = Bank.label("Point your camera at a Diraco Pay QR code.", .regular, 14, color: Bank.muted, lines: 0)
        hint.textAlignment = .center

        cameraBox.backgroundColor = Bank.ink
        cameraBox.layer.cornerRadius = 20
        cameraBox.layer.cornerCurve = .continuous
        cameraBox.clipsToBounds = true
        cameraBox.isAccessibilityElement = true
        cameraBox.accessibilityLabel = "Camera, scanning for a QR code"
        let frame = ViewfinderView()
        cameraMessage.textColor = .white
        cameraMessage.textAlignment = .center
        cameraMessage.isHidden = true
        settingsButton.setAttributedTitle(NSAttributedString(string: "Open Settings", attributes: [
            .font: Bank.font(.semibold, 14), .foregroundColor: UIColor.white,
        ]), for: .normal)
        settingsButton.isHidden = true
        settingsButton.addAction(UIAction { _ in
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }, for: .touchUpInside)
        let messageStack = Bank.vstack([cameraMessage, settingsButton], spacing: 8, alignment: .center)
        for v in [frame, messageStack] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            cameraBox.addSubview(v)
        }

        let orLabel = Bank.label("Or paste a link or code", .semibold, 13, color: Bank.muted, style: .footnote)
        field.keyboardType = .URL
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .go
        field.textContentType = .URL
        field.delegate = self
        let paste = UIButton(type: .system)
        paste.setAttributedTitle(NSAttributedString(string: "Paste", attributes: [
            .font: Bank.font(.semibold, 14), .foregroundColor: Bank.blue,
        ]), for: .normal)
        paste.setContentHuggingPriority(.required, for: .horizontal)
        paste.addAction(UIAction { [weak self] _ in
            guard let self, let text = UIPasteboard.general.string else { return }
            self.field.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.errorLabel.isHidden = true
        }, for: .touchUpInside)
        errorLabel.isHidden = true
        continueButton.addTarget(self, action: #selector(continueTapped), for: .touchUpInside)

        let fieldRow = Bank.hstack([field, paste], spacing: 12)
        let content = Bank.vstack([hint, cameraBox, orLabel, fieldRow, errorLabel, SandboxNote()], spacing: 12)
        content.setCustomSpacing(24, after: cameraBox)
        content.setCustomSpacing(8, after: orLabel)
        content.setCustomSpacing(16, after: errorLabel)
        content.setCustomSpacing(16, after: fieldRow)

        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .interactive
        for v in [title, close, scroll, continueButton] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 28),
            title.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            close.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            close.widthAnchor.constraint(equalToConstant: 44),
            close.heightAnchor.constraint(equalToConstant: 44),

            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 16),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: continueButton.topAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -8),
            content.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),

            cameraBox.heightAnchor.constraint(equalTo: cameraBox.widthAnchor, multiplier: 0.85),
            frame.centerXAnchor.constraint(equalTo: cameraBox.centerXAnchor),
            frame.centerYAnchor.constraint(equalTo: cameraBox.centerYAnchor),
            frame.widthAnchor.constraint(equalTo: cameraBox.heightAnchor, multiplier: 0.7),
            frame.heightAnchor.constraint(equalTo: frame.widthAnchor),
            messageStack.centerYAnchor.constraint(equalTo: cameraBox.centerYAnchor),
            messageStack.leadingAnchor.constraint(equalTo: cameraBox.leadingAnchor, constant: 24),
            messageStack.trailingAnchor.constraint(equalTo: cameraBox.trailingAnchor, constant: -24),

            continueButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            continueButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            continueButton.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -16),
            continueButton.heightAnchor.constraint(equalToConstant: 52),
        ])

        startCamera()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = cameraBox.bounds
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        let session = self.session
        sessionQueue.async { if session.isRunning { session.stopRunning() } }
    }

    // MARK: Camera

    private func startCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { granted ? self.configureCamera() : self.showCameraMessage(denied: true) }
            }
        default:
            showCameraMessage(denied: true)
        }
    }

    private func configureCamera() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            showCameraMessage(denied: false)
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { showCameraMessage(denied: false); return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = cameraBox.bounds
        cameraBox.layer.insertSublayer(layer, at: 0)
        preview = layer
        let session = self.session
        sessionQueue.async { session.startRunning() }
    }

    private func showCameraMessage(denied: Bool) {
        cameraMessage.text = denied
            ? "Diro can't use the camera. Allow it in Settings, or paste the link below."
            : "No camera here. Paste the link below."
        cameraMessage.isHidden = false
        settingsButton.isHidden = !denied
        cameraBox.accessibilityLabel = cameraMessage.text
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !opened,
              let text = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue,
              text != lastRejected else { return }
        // From a QR code only a full link counts (…/l/{code}); a bare word is not a payment link.
        if text.contains("/l/"), let link = PaymentLink(text) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            open(link)
        } else {
            lastRejected = text
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showError("This QR code isn't a Diraco Pay payment link.")
        }
    }

    // MARK: Paste

    @objc private func continueTapped() {
        guard let link = PaymentLink(field.text ?? "") else {
            showError("Enter a Diraco Pay link, such as https://…/l/AB12CD, or its code.")
            return
        }
        open(link)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        continueTapped()
        return false
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        errorLabel.isHidden = true
        field.hasError = false
    }

    private func showError(_ message: String) {
        errorLabel.text = message
        errorLabel.isHidden = false
        field.hasError = !(field.text ?? "").isEmpty
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    // MARK: Checkout

    /// Closes this sheet and shows the Diro checkout for `link`.
    private func open(_ link: PaymentLink) {
        opened = true
        let session = self.session
        sessionQueue.async { if session.isRunning { session.stopRunning() } }
        print("[Pay]  opening checkout \(DiracoServices.pay.checkoutURL(for: link))")
        let presenter = presentingViewController
        dismiss(animated: true) {
            guard let presenter else { return }
            DiracoServices.pay.presentCheckout(for: link, from: presenter)
        }
    }
}

/// The corners of a square viewfinder.
private final class ViewfinderView: UIView {
    private let shape = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        shape.strokeColor = UIColor.white.cgColor
        shape.fillColor = UIColor.clear.cgColor
        shape.lineWidth = 4
        shape.lineCap = .round
        layer.addSublayer(shape)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let r = bounds.insetBy(dx: 2, dy: 2), l = r.width * 0.18
        let p = UIBezierPath()
        for (corner, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1.0, 1.0),
                                 (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0), (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0)] {
            p.move(to: CGPoint(x: corner.x + dx * l, y: corner.y))
            p.addLine(to: corner)
            p.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * l))
        }
        shape.path = p.cgPath
    }
}

/// Short note that the checkout is a sandbox until a licensed partner is connected.
private final class SandboxNote: UIView {
    init() {
        super.init(frame: .zero)
        let text = Bank.label("Diro checkout is in sandbox mode: no card is charged and no crypto moves.",
                              .regular, 12, color: Bank.muted, style: .caption1, lines: 0)
        text.textAlignment = .center
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(text)
        NSLayoutConstraint.activate([
            text.topAnchor.constraint(equalTo: topAnchor),
            text.bottomAnchor.constraint(equalTo: bottomAnchor),
            text.leadingAnchor.constraint(equalTo: leadingAnchor),
            text.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
