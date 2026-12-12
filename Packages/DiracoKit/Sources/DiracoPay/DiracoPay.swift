import Foundation
#if canImport(UIKit) && os(iOS)
import SafariServices
import UIKit
#endif

/// A Diraco Pay payment link or QR code.
///
/// Businesses make links in Diraco Pay; customers pay them in the Diro checkout at
/// `https://<diro>/l/{code}`. Old links on the Pay site (`https://pay.diraco.com/l/{code}`)
/// still work, and a QR code holds one of these addresses.
public struct PaymentLink: Hashable, Sendable, CustomStringConvertible {
    public let code: String

    /// Accepts a bare code, or any `https://…/l/{code}` address (Diro or the Pay site).
    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if PaymentLink.isValidCode(trimmed) {
            code = trimmed
            return
        }
        guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 2, parts[0] == "l", PaymentLink.isValidCode(parts[1]) else { return nil }
        code = parts[1]
    }

    public init?(url: URL) { self.init(url.absoluteString) }

    public var description: String { code }

    static func isValidCode(_ s: String) -> Bool {
        guard (1...64).contains(s.count) else { return false }
        return s.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "-" || $0 == "_" }
    }
}

/// Opens Diraco Pay payment links in the Diro checkout.
///
/// The app never talks to the Diraco Pay backend itself: reading links and taking
/// payments needs the service key (`X-Diraco-Pay-Key`), which stays on the Diro
/// server. Making links, accounts and money movements belong to Diraco Pay.
public struct DiracoPay: Sendable {
    /// Public address of the Diro checkout.
    public var checkoutBaseURL: URL
    /// The Diraco Pay site (pay.diraco.com), where businesses make links and people see receipts.
    public var siteURL: URL

    public init(checkoutBaseURL: URL, siteURL: URL = URL(string: "https://pay.diraco.com")!) {
        self.checkoutBaseURL = checkoutBaseURL
        self.siteURL = siteURL
    }

    /// `https://<diro>/l/{code}`
    public func checkoutURL(for link: PaymentLink) -> URL {
        checkoutBaseURL.appendingPathComponent("l").appendingPathComponent(link.code)
    }

    /// `https://pay.diraco.com/payments`: the person's receipts on the Pay site.
    public var paymentsURL: URL { siteURL.appendingPathComponent("payments") }

    /// `https://pay.diraco.com/app`: install the Diraco Pay app.
    public var getTheAppURL: URL { siteURL.appendingPathComponent("app") }

    #if canImport(UIKit) && os(iOS)
    /// Shows the checkout for `link` in an in-app Safari sheet. Card details are typed
    /// into the Diro page, never into this app.
    @MainActor
    public func presentCheckout(for link: PaymentLink, from presenter: UIViewController) {
        let safari = SFSafariViewController(url: checkoutURL(for: link))
        safari.dismissButtonStyle = .close
        safari.modalPresentationStyle = .pageSheet
        presenter.present(safari, animated: true)
    }
    #endif
}
