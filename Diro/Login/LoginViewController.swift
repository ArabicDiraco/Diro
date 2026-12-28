import DiracoAuth
import DiracoPay
import SafariServices
import UIKit

/// Sign-in screen in the design of the ArabicDiraco.auth sign-in page
/// (frontend/src/app/features/login): white header with the logo, a two-step track,
/// grey-bordered fields, a navy pill button and blue links.
///
/// Step 1 asks for the email. Step 2 shows it with Edit and asks to accept the Technology
/// Agreement; Sign in then opens auth.diraco.com in a secure browser sheet (DiracoAuth), where
/// the password, passkey or code is entered. Passwords are never typed into this app.
///
/// "Log in with AUTHENTIC" below it signs in on this iPhone with the AUTHENTIC app (Face ID), through
/// Diraco Pay: Diraco Pay starts the request and verifies the signed approval, then gives the app its session.
final class LoginViewController: UIViewController, UITextFieldDelegate {

    /// Called after a successful sign-in. In Debug builds without a sign-in broker, called with
    /// nil so the sandbox bank screens can be tried.
    var onSignedIn: ((DiracoUser?) -> Void)?

    private var step = 1
    private var isLoading = false { didSet { updateButton() } }

    // Header
    private let header = UIView()
    private let logo = UIImageView(image: UIImage(named: "DiracoLogo"))

    // Body
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let kicker = UILabel()
    private let track = StepTrackView(titles: ["Your email", "Confirm & sign in"])
    private let subtitle = UILabel()
    private let alertBox = AlertView()
    private let emailField = AuthTextField(placeholder: "Email address*")
    private let emailError = UILabel()
    private let emailChip = EmailChipView()
    private let agreement = AgreementView(
        text: "I agree to the Technology Agreement and confirm I've been given enough time to read it.")
    private let agreementError = UILabel()
    private let continueButton = PillButton()
    private let forgotLink = UIButton(type: .system)
    private let signUpRow = UIStackView()
    private let orRow = UIStackView()
    private let authenticButton = AuthenticButton()
    private let authenticHint = UILabel()
    private var authenticTask: Task<Void, Never>?
    private var authenticWake = false
    private var returnObserver: NSObjectProtocol?
    private let emailGroup = UIStackView()     // step 1: field and its error
    private let confirmGroup = UIStackView()   // step 2: email chip, agreement and its error

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        BrandFonts.register()
        view.backgroundColor = .white
        buildHeader()
        buildBody()
        render(animated: false)

        if let email = DiracoServices.auth.user?.email {
            emailField.text = email
        }
    }

    // MARK: Layout

    private func buildHeader() {
        header.backgroundColor = .white
        header.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)

        logo.contentMode = .scaleAspectFit
        logo.isAccessibilityElement = true
        logo.accessibilityLabel = "Arabic Diraco"
        logo.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(logo)

        let rule = UIView()
        rule.backgroundColor = AuthColors.border
        rule.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(rule)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            logo.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            logo.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -20),
            logo.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            logo.widthAnchor.constraint(equalToConstant: 181),
            logo.heightAnchor.constraint(equalTo: logo.widthAnchor, multiplier: 320.0 / 1218.0),

            rule.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            rule.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    private func buildBody() {
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(scroll, belowSubview: header)

        content.axis = .vertical
        content.alignment = .fill
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),

            // 28rem wide at most, centred; 16 pt sides on a phone.
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -32),
            content.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 448),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.trailingAnchor, constant: -16),
        ])
        let fill = content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        fill.priority = .defaultHigh
        fill.isActive = true

        kicker.font = BrandFonts.scaled(BrandFonts.bold(13), .footnote)
        kicker.adjustsFontForContentSizeCategory = true
        kicker.textColor = AuthColors.text
        kicker.numberOfLines = 0

        subtitle.font = BrandFonts.scaled(BrandFonts.regular(15))
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = AuthColors.text
        subtitle.numberOfLines = 0

        emailField.keyboardType = .emailAddress
        emailField.textContentType = .username
        emailField.autocapitalizationType = .none
        emailField.autocorrectionType = .no
        emailField.returnKeyType = .continue
        emailField.accessibilityLabel = "Email address"
        emailField.delegate = self

        for (label, message) in [(emailError, "Please enter a valid email address."),
                                 (agreementError, "You must accept the Technology Agreement to continue.")] {
            label.text = message
            label.font = BrandFonts.scaled(BrandFonts.regular(13), .footnote)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = AuthColors.error
            label.numberOfLines = 0
            label.isHidden = true
        }

        emailChip.onEdit = { [weak self] in self?.editEmail() }
        agreement.onChange = { [weak self] checked in
            if checked { self?.agreementError.isHidden = true }
        }

        continueButton.addTarget(self, action: #selector(submit), for: .touchUpInside)

        authenticButton.addTarget(self, action: #selector(startAuthentic), for: .touchUpInside)
        authenticHint.font = BrandFonts.scaled(BrandFonts.regular(13), .footnote)
        authenticHint.adjustsFontForContentSizeCategory = true
        authenticHint.textColor = AuthColors.muted
        authenticHint.textAlignment = .center
        authenticHint.numberOfLines = 0
        authenticHint.isHidden = true
        let ruleLeft = UIView(), ruleRight = UIView()
        for rule in [ruleLeft, ruleRight] {
            rule.backgroundColor = AuthColors.border
            rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
        }
        let or = UILabel()
        or.text = "or"
        or.font = BrandFonts.scaled(BrandFonts.regular(13), .footnote)
        or.adjustsFontForContentSizeCategory = true
        or.textColor = AuthColors.placeholder
        or.setContentHuggingPriority(.required, for: .horizontal)
        [ruleLeft, or, ruleRight].forEach(orRow.addArrangedSubview)
        orRow.spacing = 12
        orRow.alignment = .center
        ruleLeft.widthAnchor.constraint(equalTo: ruleRight.widthAnchor).isActive = true
        returnObserver = NotificationCenter.default.addObserver(
            forName: DiracoServices.authenticReturned, object: nil, queue: .main) { [weak self] _ in
            self?.authenticWake = true
        }

        forgotLink.setAttributedTitle(Self.link("Forgot password?"), for: .normal)
        forgotLink.addTarget(self, action: #selector(openForgotPassword), for: .touchUpInside)

        let noAccount = UILabel()
        noAccount.text = "Don't have an account?"
        noAccount.font = BrandFonts.scaled(BrandFonts.regular(15))
        noAccount.adjustsFontForContentSizeCategory = true
        noAccount.textColor = AuthColors.muted
        let signUp = UIButton(type: .system)
        signUp.setAttributedTitle(Self.link("Sign up"), for: .normal)
        signUp.addTarget(self, action: #selector(openSignUp), for: .touchUpInside)
        signUpRow.addArrangedSubview(noAccount)
        signUpRow.addArrangedSubview(signUp)
        signUpRow.spacing = 4
        signUpRow.alignment = .firstBaseline

        let links = UIStackView(arrangedSubviews: [forgotLink, signUpRow])
        links.axis = .vertical
        links.alignment = .center
        links.spacing = 12

        for (group, views) in [(emailGroup, [emailField, emailError] as [UIView]),
                               (confirmGroup, [emailChip, agreement, agreementError])] {
            group.axis = .vertical
            group.spacing = 4
            views.forEach(group.addArrangedSubview)
        }

        // Spacing as on the web page. A hidden view takes its spacing with it, so each
        // field and its error message sit in one group.
        let items: [(UIView, CGFloat)] = [
            (kicker, 12), (track, 24), (subtitle, 28), (alertBox, 16),
            (emailGroup, 20), (confirmGroup, 24),
            (continueButton, 20), (orRow, 20), (authenticButton, 8), (authenticHint, 28), (links, 0),
        ]
        for (item, after) in items {
            content.addArrangedSubview(item)
            content.setCustomSpacing(after, after: item)
        }
        alertBox.isHidden = true
    }

    private static func link(_ title: String) -> NSAttributedString {
        NSAttributedString(string: title, attributes: [
            .font: BrandFonts.scaled(BrandFonts.semiBold(15)),
            .foregroundColor: AuthColors.blue,
        ])
    }

    // MARK: State

    private func render(animated: Bool) {
        let first = step == 1
        kicker.text = first ? "Step 1 of 2 — Your email" : "Step 2 of 2 — Confirm & sign in"
        subtitle.text = first
            ? "Enter the email you use with DIRACO. You will finish signing in on the secure DIRACO page."
            : "Confirm your email and accept the Technology Agreement to continue."
        track.setCurrent(step - 1)

        let changes = {
            self.emailGroup.isHidden = !first
            self.emailError.isHidden = true
            self.confirmGroup.isHidden = first
            self.agreementError.isHidden = true
            self.content.layoutIfNeeded()
        }
        animated ? UIView.animate(withDuration: 0.2, animations: changes) : changes()
        emailChip.email = emailField.text ?? ""
        updateButton()
        UIAccessibility.post(notification: .screenChanged, argument: kicker)
    }

    private func updateButton() {
        continueButton.setTitle(step == 1 ? "Continue" : "Sign in",
                                loading: isLoading ? "Opening sign in..." : nil)
        view.isUserInteractionEnabled = !isLoading
    }

    private func showError(_ message: String?) {
        alertBox.message = message
        alertBox.isHidden = message == nil
        if let message { UIAccessibility.post(notification: .announcement, argument: message) }
    }

    // MARK: Actions

    @objc private func submit() {
        if step == 1 {
            let email = (emailField.text ?? "").trimmingCharacters(in: .whitespaces)
            emailField.text = email
            guard Self.isValidEmail(email) else {
                emailField.hasError = true
                emailError.isHidden = false
                return
            }
            emailField.hasError = false
            emailField.resignFirstResponder()
            showError(nil)
            step = 2
            render(animated: true)
            return
        }

        guard agreement.isChecked else {
            agreementError.isHidden = false
            return
        }
        showError(nil)
        isLoading = true
        Task { @MainActor in
            defer { isLoading = false }
            do {
                onSignedIn?(try await DiracoServices.signIn())
            } catch let error as DiracoAuthError where error.code == .cancelled {
                // The person closed the sheet: stay on step 2.
            } catch let error as DiracoAuthError where error.code == .accessDenied {
                showError("You declined access for Diro. Sign in again to continue.")
            } catch {
                #if DEBUG
                print("[Auth] sign-in failed (\(error)); Debug build: opening the sandbox")
                onSignedIn?(nil)   // as before: Debug builds still reach the sample screens
                #else
                showError("Unable to sign in right now. Please try again.")
                #endif
            }
        }
    }

    // MARK: Log in with AUTHENTIC

    /// Diraco Pay starts the request, the AUTHENTIC app opens for Face ID, and AUTHENTIC sends the person back to
    /// `diro://authentic/return`. The app then asks Diraco Pay, which checks the signed approval and hands out the session.
    @objc private func startAuthentic() {
        showError(nil)
        authenticTask?.cancel()
        authenticWake = false
        authenticButton.setWorking("Starting...")
        authenticTask = Task { @MainActor in
            defer {
                authenticButton.setWorking(nil)
                authenticHint.isHidden = true
            }
            do {
                let started = try await DiracoServices.authentic.start()
                authenticHint.text = "Check that AUTHENTIC shows \(started.displayCode)"
                authenticHint.isHidden = false
                guard await UIApplication.shared.open(started.appLink) else {
                    showError("Install AUTHENTIC from the App Store to log in.")
                    return
                }
                authenticButton.setWorking("Waiting for AUTHENTIC...")
                try await waitForAuthentic(started)
            } catch is CancellationError {
                // A new attempt replaced this one, or the screen went away.
            } catch let error as DiracoPayAuthentic.Failure {
                showError(error.errorDescription)
            } catch {
                showError("Unable to sign in right now. Please try again.")
            }
        }
    }

    /// Asks Diraco Pay every 2 seconds while Diro is on screen, or at once when AUTHENTIC sends the person back,
    /// until the sign-in ends. Losing the connection while AUTHENTIC is in front doesn't end it.
    private func waitForAuthentic(_ started: DiracoPayAuthentic.Started) async throws {
        let outcome = try await DiracoServices.authentic.waitForOutcome(
            of: started,
            mayAsk: { @MainActor in
                guard UIApplication.shared.applicationState == .active else { return false }
                self.authenticWake = false
                return true
            },
            pause: { @MainActor in
                for _ in 0..<8 where !self.authenticWake {
                    try await Task.sleep(nanoseconds: 250_000_000)
                }
                // AUTHENTIC's return can arrive just before Diro is active: don't spin until it is.
                if self.authenticWake { try await Task.sleep(nanoseconds: 100_000_000) }
            })
        switch outcome {
        case .approved(let session):
            DiracoServices.paySessionStore.save(session)
            // Find this person's Diraco Pay customer, so the bank screens use the real backend.
            await BankConnection.refresh()
            let user = await DiracoServices.authenticUser(for: session)
            onSignedIn?(user)
        case .rejected:
            showError("The sign-in was declined in AUTHENTIC.")
        case .expired, .waiting:
            showError("The sign-in expired. Please try again.")
        }
    }

    deinit {
        authenticTask?.cancel()
        if let returnObserver { NotificationCenter.default.removeObserver(returnObserver) }
    }

    private func editEmail() {
        step = 1
        showError(nil)
        render(animated: true)
        emailField.becomeFirstResponder()
    }

    @objc private func openForgotPassword() { openAuthPage("forgot-password") }
    @objc private func openSignUp() { openAuthPage("signup") }

    /// Opens a page of the auth platform with the email filled in, as the web links do.
    private func openAuthPage(_ path: String) {
        var components = URLComponents(url: DiracoServices.authSiteURL.appendingPathComponent(path),
                                       resolvingAgainstBaseURL: false)!
        if let email = emailField.text, !email.isEmpty {
            components.queryItems = [URLQueryItem(name: "email", value: email)]
        }
        guard let url = components.url else { return }
        let safari = SFSafariViewController(url: url)
        safari.dismissButtonStyle = .close
        present(safari, animated: true)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        submit()
        return false
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        emailError.isHidden = true
        emailField.hasError = false
    }

    /// The same rule as Angular's `Validators.email`, simplified: one @, text on both sides,
    /// no spaces, a dot in the domain.
    static func isValidEmail(_ s: String) -> Bool {
        let parts = s.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              !parts[1].hasPrefix("."), !parts[1].hasSuffix("."),
              s.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, s.count <= 254 else { return false }
        return true
    }
}
