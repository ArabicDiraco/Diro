import AuthenticationServices
import CoreImage.CIFilterBuiltins
import DiroBanking
import Security
import UIKit

// Sign-in security: two-factor codes from an authenticator app, passkeys, signing out every other device, and
// how soon Diro locks after you leave it.
//
// auth.diraco.com and the Diraco Pay auth API don't offer user two-factor or passkeys yet. Until they do:
// - Two-factor is set up and checked on this phone (sandbox): the secret is made here, kept in the Keychain (this
//   device only, never in a backup) and used to confirm sensitive steps. The server contract to move it to sign-in
//   is in docs/BACKEND-AND-COMPLIANCE.md.
// - Passkeys are ready in code (`PasskeyService`) and switched off until `DiracoServices.passkeyRelyingParty` is set.

// MARK: - Keychain

/// Small secrets that never leave this phone: readable only while it's unlocked, not synced, not in backups.
enum SecretStore {
    private static let service = "com.diraco.diro.secrets"

    static func save(_ data: Data, for account: String) -> Bool {
        delete(account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data,
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func load(_ account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    @discardableResult
    static func delete(_ account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        return SecItemDelete(query as CFDictionary) == errSecSuccess
    }
}

// MARK: - Two-factor

enum TwoFactor {
    private static let account = "totp"

    static var isOn: Bool { SecretStore.load(account) != nil }

    /// Turns it on, but only with a code that matches the new secret: proof the authenticator app has it.
    static func enable(secret: Data, code: String) -> Bool {
        guard TOTP.verify(code, secret: secret) else { return false }
        guard SecretStore.save(secret, for: account) else { return false }
        ProfileStore.shared.add(.security, "Two-factor authentication is on", "Diro asks for a code from your authenticator app for sensitive steps.")
        return true
    }

    static func check(_ code: String) -> Bool {
        guard let secret = SecretStore.load(account) else { return false }
        return TOTP.verify(code, secret: secret)
    }

    static func disable() {
        SecretStore.delete(account)
        ProfileStore.shared.add(.security, "Two-factor authentication is off", "If you didn't turn it off, change your password now.")
    }

    /// Before sensitive steps: Face ID (when on), then a code (when two-factor is on).
    static func confirm(_ reason: String, on vc: UIViewController, then action: @escaping () -> Void) {
        AppLock.confirm(reason) {
            guard isOn else { action(); return }
            let a = UIAlertController(title: "Enter your code", message: "The 6-digit code from your authenticator app.", preferredStyle: .alert)
            a.addTextField { t in
                t.keyboardType = .numberPad
                t.textContentType = .oneTimeCode
                t.placeholder = "123 456"
            }
            a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            a.addAction(UIAlertAction(title: "Confirm", style: .default) { [weak a, weak vc] _ in
                if check(a?.textFields?.first?.text ?? "") {
                    action()
                } else if let vc = vc {
                    MoneyUI.errorAlert(CodeError(), on: vc)
                }
            })
            vc.present(a, animated: true)
        }
    }

    struct CodeError: LocalizedError {
        var errorDescription: String? { "That code isn't right. Codes change every 30 seconds; use the one showing now." }
    }
}

/// Set up two-factor: scan the QR code (or copy the key) into an authenticator app, then type the code it shows.
final class TwoFactorViewController: AccountScreen {
    private var secret = TOTP.newSecret()
    private let code = MoneyUI.field("6-digit code", keyboard: .numberPad, label: "Code from your authenticator app")
    private let error = Bank.label("", .regular, 13, color: Bank.red, style: .footnote, lines: 0)

    init() {
        super.init(title: "Two-factor")
        code.0.textContentType = .oneTimeCode
        code.0.font = Bank.font(.heavy, 24)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var accountName: String {
        DiracoServices.auth?.currentSession?.user.email ?? "Diro account"
    }

    override func render() {
        if TwoFactor.isOn {
            renderOn()
            return
        }
        add(Bank.label("A code from an authenticator app, as well as Face ID, before sensitive steps such as large transfers and new beneficiaries.",
                       .regular, 15, color: Bank.text, lines: 0), 20)
        add(caption("1 · ADD DIRO TO YOUR AUTHENTICATOR APP"), 8)
        let uri = TOTP.provisioningURI(secret: secret, account: accountName, issuer: "Diro")
        let qr = UIImageView(image: uri.flatMap { Self.qr($0.absoluteString) })
        qr.contentMode = .scaleAspectFit
        qr.layer.magnificationFilter = .nearest
        qr.heightAnchor.constraint(equalToConstant: 180).isActive = true
        qr.isAccessibilityElement = true
        qr.accessibilityLabel = "QR code to scan with your authenticator app"
        let key = TOTP.base32(secret)
        let grouped = stride(from: 0, to: key.count, by: 4).map { i -> String in
            let start = key.index(key.startIndex, offsetBy: i)
            return String(key[start..<(key.index(start, offsetBy: 4, limitedBy: key.endIndex) ?? key.endIndex)])
        }.joined(separator: " ")
        let copy = SmallButton("Copy key") { b in
            UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: key]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
            b.configuration?.title = "Copied for 2 minutes"
        }
        var parts: [UIView] = [qr, Bank.label("Or type this key:", .semibold, 13, color: Bank.muted, style: .footnote),
                               Bank.label(grouped, .bold, 15, color: Bank.text, lines: 0), Bank.hstack([copy, UIView()])]
        if let uri = uri {
            parts.append(SmallButton("Open in authenticator app") { _ in UIApplication.shared.open(uri) })
        }
        add(PanelView(Bank.vstack(parts, spacing: 10), padding: 16, color: Bank.panel, radius: 16), 20)
        add(caption("2 · TYPE THE CODE IT SHOWS"), 8)
        add(code.1, 8)
        add(error, 12)
        let turnOn = BankButton("Turn on two-factor", size: 16)
        turnOn.addAction(UIAction { [weak self] _ in self?.enable() }, for: .touchUpInside)
        add(turnOn, 12)
        add(MoneyUI.footnote("Sandbox: the code is checked on this phone and the key is kept in its Keychain. When auth.diraco.com supports two-factor, it will also be asked at sign-in."), 0)
    }

    private func renderOn() {
        add(PanelView(Bank.label("Two-factor authentication is on.", .bold, 15, color: Bank.green), padding: 16, color: Bank.greenSoft, radius: 16), 20)
        add(Bank.label("Diro asks for a code from your authenticator app before sensitive steps. Lost your phone or the app? Contact support from Help.",
                       .regular, 14, color: Bank.muted, lines: 0), 20)
        add(caption("TURN OFF"), 8)
        add(code.1, 8)
        add(error, 12)
        let off = BankButton("Turn off two-factor", style: .outline, size: 15)
        off.configuration?.baseForegroundColor = Bank.red
        off.addAction(UIAction { [weak self] _ in self?.disable() }, for: .touchUpInside)
        add(off, 0)
    }

    private func enable() {
        let text = code.0.text ?? ""
        AppLock.confirm("Turn on two-factor") { [weak self] in
            guard let self = self else { return }
            if TwoFactor.enable(secret: self.secret, code: text) {
                self.code.0.text = nil
                self.error.text = nil
                self.redraw()
            } else {
                self.error.text = "That code doesn't match. Check that the app shows Diro and type the code showing now."
            }
        }
    }

    private func disable() {
        let text = code.0.text ?? ""
        guard TwoFactor.check(text) else {
            error.text = "Type the code showing in your authenticator app to turn it off."
            return
        }
        AppLock.confirm("Turn off two-factor") { [weak self] in
            TwoFactor.disable()
            self?.secret = TOTP.newSecret()
            self?.code.0.text = nil
            self?.redraw()
        }
    }

    private func redraw() {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    /// A crisp QR code for the otpauth:// link.
    static func qr(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Passkeys

/// Sign in with Face ID instead of a password (WebAuthn). The server makes a challenge, the phone signs it with a key
/// that never leaves the Secure Enclave / iCloud Keychain, and the server checks the signature.
///
/// Contract (to build at the auth API; see docs/BACKEND-AND-COMPLIANCE.md):
///   POST /api/v1/auth/passkeys/register/options → { challenge, userId } (base64url), signed in
///   POST /api/v1/auth/passkeys/register        ← { id, clientDataJSON, attestationObject } (base64url)
///   POST /api/v1/auth/passkeys/login/options    → { challenge }
///   POST /api/v1/auth/passkeys/login            ← { id, clientDataJSON, authenticatorData, signature, userHandle } → tokens
final class PasskeyService: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    enum PasskeyError: LocalizedError {
        case notAvailable, cancelled, server(String)
        var errorDescription: String? {
            switch self {
            case .notAvailable: return "auth.diraco.com doesn't support passkeys yet."
            case .cancelled: return "Cancelled."
            case .server(let m): return m
            }
        }
    }

    static var isAvailable: Bool { DiracoServices.passkeyRelyingParty != nil && DiracoServices.authAPIBaseURL != nil }

    private var continuation: CheckedContinuation<ASAuthorization, Error>?
    private weak var anchor: UIWindow?

    init(anchor: UIWindow?) {
        self.anchor = anchor
    }

    /// Makes a passkey for the signed-in account.
    func register() async throws {
        guard let rp = DiracoServices.passkeyRelyingParty else { throw PasskeyError.notAvailable }
        struct Options: Decodable { let challenge: String; let userId: String; let userName: String? }
        let o: Options = try await post("register/options", [:])
        guard let challenge = Self.base64url(o.challenge), let user = Self.base64url(o.userId) else { throw PasskeyError.server("Bad challenge.") }
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: rp)
        let request = provider.createCredentialRegistrationRequest(challenge: challenge, name: o.userName ?? "Diro", userID: user)
        guard let reg = try await perform(request).credential as? ASAuthorizationPlatformPublicKeyCredentialRegistration,
              let attestation = reg.rawAttestationObject else { throw PasskeyError.cancelled }
        struct Done: Decodable {}
        let _: Done = try await post("register", ["id": Self.encode(reg.credentialID), "clientDataJSON": Self.encode(reg.rawClientDataJSON),
                                                 "attestationObject": Self.encode(attestation)])
        await MainActor.run { ProfileStore.shared.add(.security, "Passkey added", "You can sign in with \(AppLock.methodName).") }
    }

    private func perform(_ request: ASAuthorizationRequest) async throws -> ASAuthorization {
        try await withCheckedThrowingContinuation { c in
            DispatchQueue.main.async {
                self.continuation = c
                let controller = ASAuthorizationController(authorizationRequests: [request])
                controller.delegate = self
                controller.presentationContextProvider = self
                controller.performRequests()
            }
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        continuation?.resume(returning: authorization)
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        continuation?.resume(throwing: (error as? ASAuthorizationError)?.code == .canceled ? PasskeyError.cancelled : error)
        continuation = nil
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        anchor ?? ASPresentationAnchor()
    }

    private func post<T: Decodable>(_ path: String, _ body: [String: String]) async throws -> T {
        guard let base = DiracoServices.authAPIBaseURL else { throw PasskeyError.notAvailable }
        guard let token = await DiracoServices.diroAccessToken() else { throw PasskeyError.server("Please sign in again.") }
        var req = URLRequest(url: base.appendingPathComponent("api/v1/auth/passkeys").appendingPathComponent(path), timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PasskeyError.server("The passkey wasn't accepted. Try again.")
        }
        return try JSONDecoder().decode(T.self, from: data.isEmpty ? Data("{}".utf8) : data)
    }

    static func base64url(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }

    static func encode(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Sessions

enum SessionService {
    /// Signs out every other phone and browser: Diraco Pay revokes all refresh tokens
    /// (`POST /api/v1/users/me/security/revoke-all`). Sandbox: removes the sample devices.
    static func signOutEverywhereElse() async throws {
        if let base = DiracoServices.diroAccountBaseURL, let token = await DiracoServices.diroAccessToken() {
            var req = URLRequest(url: base.appendingPathComponent("api/v1/users/me/security/revoke-all"), timeoutInterval: 20)
            req.httpMethod = "POST"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("{}".utf8)
            let (_, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw BankingAPI.Failure.http((response as? HTTPURLResponse)?.statusCode ?? 0)
            }
        }
        await MainActor.run {
            let profile = ProfileStore.shared
            for d in profile.devices where !d.isThisDevice { profile.removeDevice(d.id) }
            profile.add(.security, "Signed out everywhere else", "Only this phone is still signed in. If you didn't do this, change your password.")
        }
    }
}
