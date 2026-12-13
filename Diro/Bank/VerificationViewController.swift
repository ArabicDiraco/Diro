import UIKit

/// Identity verification (KYC): Emirates ID, passport, a selfie with a liveness check, and the home address,
/// with the status of each step and of the whole account.
///
/// In the sandbox the photos are taken with the camera and thrown away at once: nothing is stored on the phone or
/// sent anywhere. For real, the camera flow is handed to Diraco Pay's verification partner and the pictures go
/// straight to them, never through Diro.
final class VerificationViewController: AccountScreen {
    private let profile = ProfileStore.shared

    init() { super.init(title: "Identity verification") }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func render() {
        let s = profile.verificationSummary
        let status = Bank.label(s.title, .heavy, 26, color: Bank.text, style: .title1)
        let count = Bank.label("\(s.done) of \(s.total) steps sent", .regular, 14, color: Bank.muted, style: .subheadline)
        let bar = UIProgressView(progressViewStyle: .bar)
        bar.progress = Float(s.done) / Float(max(s.total, 1))
        bar.progressTintColor = s.title == "Verified" ? Bank.green : Bank.blue
        bar.trackTintColor = .white
        bar.layer.cornerRadius = 3
        bar.clipsToBounds = true
        bar.heightAnchor.constraint(equalToConstant: 6).isActive = true
        let why = Bank.label("UAE rules ask every bank to know who its customers are. Until you're verified, "
                             + "sending and receiving is limited to \(store.currency) 3,500 a month.",
                             .regular, 13, color: Bank.muted, style: .footnote, lines: 0)
        add(PanelView(Bank.vstack([status, count, bar, why], spacing: 8), padding: 18, color: Bank.blueSoft, radius: 20), 24)

        add(caption("STEPS"), 8)
        add(SoftGroup(profile.verification.map { step -> UIView in
            AccountRow(icon: step.icon, title: step.title, detail: step.detail, trailing: chip(step.state),
                       chevron: step.state == .todo) { [weak self] in self?.open(step) }
        }), 20)

        add(PanelView(Bank.hstack([
            UIImageView(image: Bank.symbol("lock", 15)),
            Bank.label("Sandbox: photos are not stored or sent. Each step shows “In review”, then “Verified”.",
                       .regular, 13, color: Bank.muted, style: .footnote, lines: 0),
        ], spacing: 10, alignment: .top), padding: 14, color: Bank.panel, radius: 14), 0)
    }

    private func chip(_ state: ProfileStore.StepState) -> UIView {
        let (text, fg, bg): (String, UIColor, UIColor) = {
            switch state {
            case .todo: return ("To do", Bank.text, .white)
            case .inReview: return ("In review", Bank.amberText, Bank.amber)
            case .verified: return ("Verified", Bank.green, Bank.greenSoft)
            }
        }()
        let l = Bank.label(text, .semibold, 12, color: fg, style: .caption1)
        return PanelView(l, padding: 6, color: bg, radius: 10)
    }

    private func open(_ step: ProfileStore.VerificationStep) {
        guard step.state == .todo else { return }
        navigationController?.pushViewController(VerificationStepViewController(step.kind), animated: true)
    }
}

/// One step: what's needed, tips, then the camera (or the address form).
final class VerificationStepViewController: AccountScreen, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private let kind: ProfileStore.VerificationStep.Kind
    /// Emirates ID needs two photos: front, then back.
    private var photosLeft: Int

    init(_ kind: ProfileStore.VerificationStep.Kind) {
        self.kind = kind
        photosLeft = kind == .emiratesID ? 2 : 1
        super.init(title: ProfileStore.VerificationStep(kind: kind, state: .todo).title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var tips: [String] {
        switch kind {
        case .emiratesID:
            return ["Use your original Emirates ID, not a copy.", "Front first, then the back.",
                    "Lay it flat in good light, with all four corners in view."]
        case .passport:
            return ["Open the page with your photo.", "Make sure the two lines of letters at the bottom are sharp.",
                    "No glare, no fingers over the text."]
        case .selfie:
            return ["Use the front camera, face the phone straight on.", "Take off sunglasses and hats.",
                    "Blink once and turn your head slightly when asked: that shows it's a live person, not a photo."]
        case .address:
            return ["Your home address in the UAE.", "A utility bill, Ejari or tenancy contract from the last 3 months."]
        }
    }

    override func render() {
        let icon = UIImageView(image: Bank.symbol(ProfileStore.VerificationStep(kind: kind, state: .todo).icon, 30))
        icon.tintColor = Bank.blue
        icon.contentMode = .left
        add(icon, 14)
        add(Bank.label(ProfileStore.VerificationStep(kind: kind, state: .todo).detail, .bold, 20, color: Bank.text,
                       style: .title3, lines: 0), 18)
        add(SoftGroup(tips.map { tip -> UIView in
            AccountRow(icon: "checkmark.circle.fill", title: tip, chevron: false)
        }), 24)

        let start: BankButton
        switch kind {
        case .address: start = BankButton("Enter my address", size: 16)
        case .selfie: start = BankButton("Start the selfie check", icon: "person", size: 16)
        case .emiratesID: start = BankButton(photosLeft == 2 ? "Photograph the front" : "Photograph the back", icon: "icon-card", size: 16)
        case .passport: start = BankButton("Photograph my passport", icon: "icon-doc", size: 16)
        }
        start.addAction(UIAction { [weak self] _ in self?.start() }, for: .touchUpInside)
        add(start, 12)
        add(Bank.label("The photo is checked and then thrown away. Diro never keeps pictures of your documents or face.",
                       .regular, 13, color: Bank.muted, style: .footnote, lines: 0), 0)
    }

    private func start() {
        if kind == .address {
            let form = FormViewController(
                title: "Home address",
                intro: "Where you live now. We send nothing by post.",
                choices: ["Utility bill", "Ejari / tenancy contract", "Bank statement"],
                fields: [.init(label: "Building and flat", multiline: false, required: true),
                         .init(label: "Street and area", multiline: false, required: true),
                         .init(label: "Emirate", multiline: false, required: true),
                         .init(label: "P.O. box (optional)", multiline: false, required: false, keyboard: .numberPad)],
                submit: "Send for review") { [weak self] _, _ in
                    ProfileStore.shared.submit(.address)
                    // Done on the form then goes straight back to the list of steps.
                    if let nav = self?.navigationController { nav.viewControllers.removeAll { $0 === self } }
                }
            navigationController?.pushViewController(form, animated: true)
            return
        }
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            // Simulator: no camera. Pretend the photo was taken.
            took()
            return
        }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraDevice = kind == .selfie ? .front : .rear
        picker.allowsEditing = false
        picker.delegate = self
        present(picker, animated: true)
    }

    func imagePickerController(_ picker: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        // The image in `info` is not read, kept or sent: it goes away with the picker.
        picker.dismiss(animated: true) { [weak self] in self?.took() }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }

    private func took() {
        photosLeft -= 1
        if photosLeft > 0 {
            content.arrangedSubviews.forEach { $0.removeFromSuperview() }
            render()
            return
        }
        ProfileStore.shared.submit(kind)
        let done = UIAlertController(title: "Sent for review",
                                     message: "We'll let you know when it's checked. In the sandbox that takes a few seconds.",
                                     preferredStyle: .alert)
        done.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        })
        present(done, animated: true)
    }
}
