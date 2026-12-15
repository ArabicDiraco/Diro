import XCTest
@testable import DiracoAuth
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

final class DiracoAuthTests: XCTestCase {
    let key = P256.Signing.PrivateKey()
    let issuer = "https://api.auth.diraco.com"

    private var jwk: JWK {
        let raw = key.publicKey.x963Representation // 04 || x || y
        return JWK([
            "kty": "EC", "crv": "P-256", "kid": "k1",
            "x": Base64URL.encode(raw.subdata(in: 1..<33)), "y": Base64URL.encode(raw.subdata(in: 33..<65)),
        ])!
    }

    private func token(_ claims: [String: Any], kid: String = "k1", typ: String = "JWT") throws -> String {
        let header = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": kid, "typ": typ])
        let body = try JSONSerialization.data(withJSONObject: claims)
        let input = Base64URL.encode(header) + "." + Base64URL.encode(body)
        let signature = try key.signature(for: Data(input.utf8))
        return input + "." + Base64URL.encode(signature.rawRepresentation)
    }

    private func claims(_ extra: [String: Any] = [:]) -> [String: Any] {
        var c: [String: Any] = ["iss": issuer, "aud": "my-ios-app", "sub": "u1", "exp": Date().timeIntervalSince1970 + 300, "nonce": "n1"]
        extra.forEach { c[$0.key] = $0.value }
        return c
    }

    func testPKCEChallengeIsBase64URLOfSHA256() {
        // Same as Node: crypto.createHash('sha256').update(verifier).digest('base64url').
        XCTAssertEqual(PKCE.challenge(for: "dBjftJeZ4CVP-mJ92K9qZ1Q0mN3ezVSjSTnxl-6xeGw"), "KASGtfJQpXpNy0i8jJHJUsx_5LhULefUeTL1TeWTBN4")
        XCTAssertEqual(PKCE.random().count, 43)
        XCTAssertNotEqual(PKCE.random(), PKCE.random())
    }

    func testVerifiesAGoodIDToken() throws {
        let c = try JWT.verify(try token(claims(["email": "a@b.test", "amr": ["hwk", "face", "mfa"]])), keys: [jwk],
                               issuer: issuer, audience: "my-ios-app", nonce: "n1")
        let user = DiracoUser(claims: c)
        XCTAssertEqual(user.id, "u1")
        XCTAssertEqual(user.email, "a@b.test")
        XCTAssertEqual(user.amr, ["hwk", "face", "mfa"])
    }

    func testRefusesBadTokens() throws {
        func refused(_ t: String, nonce: String? = "n1", type: String? = nil) {
            XCTAssertThrowsError(try JWT.verify(t, keys: [jwk], issuer: issuer, audience: "my-ios-app", nonce: nonce, type: type))
        }
        refused(try token(claims(["aud": "other-app"])))
        refused(try token(claims(["iss": "https://evil.example"])))
        refused(try token(claims(["exp": Date().timeIntervalSince1970 - 120])))
        refused(try token(claims(["nonce": "other"])))
        refused(try token(claims(), kid: "unknown"))
        refused(try token(claims()), type: "at+jwt")
        var t = try token(claims())
        t.removeLast(4)
        refused(t + "AAAA")
        let other = P256.Signing.PrivateKey()
        let header = Base64URL.encode(try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": "k1"]))
        let body = Base64URL.encode(try JSONSerialization.data(withJSONObject: claims()))
        let forged = header + "." + body + "." + Base64URL.encode(try other.signature(for: Data((header + "." + body).utf8)).rawRepresentation)
        refused(forged)
        refused("not.a.jwt")
    }

    func testBuildsTheSignInRequestAndChecksTheAnswer() async throws {
        let config = DiracoConfiguration(clientID: "my-ios-app", redirectURI: URL(string: "com.example.app:/oauth/callback")!)
        XCTAssertEqual(config.callbackScheme, "com.example.app")
        let client = DiracoAuthClient(configuration: config)
        let request = DiracoSignInRequest(url: URL(string: "https://x")!, state: "s1", nonce: "n1", codeVerifier: "v")
        do {
            _ = try await client.completeSignIn(callbackURL: URL(string: "com.example.app:/oauth/callback?code=c&state=WRONG")!, request: request)
            XCTFail("state mismatch accepted")
        } catch let error as DiracoAuthError {
            XCTAssertEqual(error.code, .stateMismatch)
        }
        do {
            _ = try await client.completeSignIn(callbackURL: URL(string: "com.example.app:/oauth/callback?error=access_denied&state=s1")!, request: request)
            XCTFail("decline accepted")
        } catch let error as DiracoAuthError {
            XCTAssertEqual(error.code, .accessDenied)
        }
    }

    func testSessionRoundTripsThroughJSON() throws {
        let session = DiracoSession(user: DiracoUser(id: "u1", email: "a@b.test", roles: ["admin"]),
                                    tokens: DiracoTokens(accessToken: "a", idToken: "i", refreshToken: "r", expiresAt: Date(timeIntervalSince1970: 1_900_000_000), scope: "openid"))
        let back = try JSONDecoder().decode(DiracoSession.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(back, session)
        let store = MemorySessionStore()
        store.save(session)
        XCTAssertEqual(store.load(), session)
    }
}
