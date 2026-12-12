import Foundation

/// Reads `code`, `state` and `error` from a sign-in redirect such as
/// `diro://auth/callback?code=...&state=...`.
public enum CallbackParser {
    public static func code(from url: URL, expectedState: String?) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }

        if let error = value("error") {
            if error == "access_denied" { throw DiracoError.cancelled }
            throw DiracoError.authorizationFailed(value("error_description") ?? error)
        }
        if let expectedState, value("state") != expectedState {
            throw DiracoError.authorizationFailed("state does not match")
        }
        guard let code = value("code"), !code.isEmpty else {
            throw DiracoError.authorizationFailed("no code in callback")
        }
        return code
    }
}
