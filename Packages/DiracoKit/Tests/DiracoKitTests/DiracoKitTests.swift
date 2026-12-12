import XCTest
@testable import DiracoAPI
@testable import DiracoAuth
@testable import DiracoCore
@testable import DiracoPay

final class DiracoKitTests: XCTestCase {
    func testPKCEChallengeIsS256OfVerifier() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K9uhvdlSchyyxMSc0rv-Ga7r-gW8")
        XCTAssertEqual(pkce.challenge, "uDoJH-WkiUPyF8l3seA23nJCOxRci7Fb7jLwkWFAytQ")
        XCTAssertEqual(pkce.method, "S256")
    }

    func testRandomVerifierIsLongEnoughAndURLSafe() {
        let v = PKCE().verifier
        XCTAssertEqual(v.count, 64)
        XCTAssertNil(v.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")))
    }

    func testOAuthAuthorizationURL() {
        let oauth = DiracoOAuth(baseURL: URL(string: "https://api.example.com")!, clientID: "w1_app_diro",
                                redirectURI: URL(string: "diro://oauth/callback")!)
        let req = oauth.authorizationRequest(scopes: ["news:read", "playlists:write"], state: "abc")
        let items = Dictionary(uniqueKeysWithValues: URLComponents(url: req.url, resolvingAgainstBaseURL: false)!
            .queryItems!.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(req.url.path, "/oauth/authorize")
        XCTAssertEqual(items["client_id"], "w1_app_diro")
        XCTAssertEqual(items["scope"], "news:read playlists:write")
        XCTAssertEqual(items["code_challenge"], req.pkce.challenge)
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertNil(items["client_secret"])
    }

    func testCallbackParser() throws {
        XCTAssertEqual(try CallbackParser.code(from: URL(string: "diro://auth/callback?code=c1&state=s")!, expectedState: "s"), "c1")
        XCTAssertThrowsError(try CallbackParser.code(from: URL(string: "diro://auth/callback?code=c1&state=x")!, expectedState: "s"))
        XCTAssertThrowsError(try CallbackParser.code(from: URL(string: "diro://auth/callback?error=access_denied&state=s")!, expectedState: "s")) {
            XCTAssertEqual($0 as? DiracoError, .cancelled)
        }
    }

    func testSignInRequestCarriesStateAndCallback() {
        let auth = DiracoAuth(configuration: .init(
            startURL: URL(string: "https://diro.example.com/auth/mobile/start")!,
            tokenURL: URL(string: "https://diro.example.com/auth/mobile/token")!,
            callbackURL: URL(string: "diro://auth/callback")!))
        let req = auth.signInRequest(state: "s1")
        XCTAssertTrue(req.url.absoluteString.contains("state=s1"))
        XCTAssertTrue(req.url.absoluteString.contains("redirect_uri=diro://auth/callback"))
        XCTAssertEqual(auth.configuration.callbackScheme, "diro")
        XCTAssertTrue(auth.signInRequest(state: "s2", email: "a@b.co").url.absoluteString.contains("login_hint=a@b.co"))
    }

    func testPaymentLinkParsing() {
        XCTAssertEqual(PaymentLink("AB12-cd_3")?.code, "AB12-cd_3")
        XCTAssertEqual(PaymentLink("https://diro.example.com/l/XYZ9")?.code, "XYZ9")
        XCTAssertEqual(PaymentLink("https://pay.diraco.com/l/XYZ9")?.code, "XYZ9")
        XCTAssertNil(PaymentLink("https://pay.diraco.com/pay"))
        XCTAssertNil(PaymentLink("../etc"))
        XCTAssertNil(PaymentLink("javascript:alert(1)"))
        let pay = DiracoPay(checkoutBaseURL: URL(string: "https://diro.example.com")!)
        XCTAssertEqual(pay.checkoutURL(for: PaymentLink("XYZ9")!).absoluteString, "https://diro.example.com/l/XYZ9")
    }

    func testDecodesStatusAndPagedNews() throws {
        let status = try HTTPClient.decoder.decode(APIStatus.self, from: Data("""
        {"status":"operational","version":"1.0.0","timestampUtc":"2026-12-12T10:00:00.1234567Z","services":{"api":"operational"}}
        """.utf8))
        XCTAssertEqual(status.status, "operational")
        XCTAssertNotNil(status.timestampUtc)

        let page = try HTTPClient.decoder.decode(PagedList<Article>.self, from: Data("""
        {"items":[{"id":"7d3f0c1e-0000-0000-0000-000000000001","title":"Hello","slug":"hello","publishedAtUtc":"2026-12-01T08:30:00","tags":["diraco-pay"]}],
         "pageNumber":1,"pageSize":20,"totalCount":1,"totalPages":1,"hasNextPage":false}
        """.utf8))
        XCTAssertEqual(page.items.first?.slug, "hello")
        XCTAssertNotNil(page.items.first?.publishedAtUtc)
    }
}
