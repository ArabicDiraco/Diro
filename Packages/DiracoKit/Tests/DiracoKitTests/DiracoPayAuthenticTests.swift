import XCTest
@testable import DiracoPay

/// Answers every request from a table: path -> (status, body). Records what was sent.
final class StubProtocol: URLProtocol {
    static var routes: [String: (Int, String)] = [:]
    static var sent: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.sent.append(request)
        let (status, body) = Self.routes[request.url?.path ?? ""] ?? (404, "{}")
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class DiracoPayAuthenticTests: XCTestCase {
    private var client: DiracoPayAuthentic!

    override func setUp() {
        StubProtocol.routes = [:]
        StubProtocol.sent = []
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        client = DiracoPayAuthentic(baseURL: URL(string: "https://pay.example.com")!, session: URLSession(configuration: config))
    }

    func testStartReturnsHandleAndAppLink() async throws {
        StubProtocol.routes["/api/app/authentic/start"] = (200, #"{"handle":"h1","requestId":"854af0a1-8907-4b6b-8b40-3d53edb73667","appLink":"authentic://login/t_x/854af0a1-8907-4b6b-8b40-3d53edb73667","displayCode":"N6Y-QME","expiresAt":"2026-12-15T21:40:00.1234567Z"}"#)
        let started = try await client.start()
        XCTAssertEqual(started.handle, "h1")
        XCTAssertEqual(started.displayCode, "N6Y-QME")
        XCTAssertEqual(StubProtocol.sent.first?.httpMethod, "POST")
        XCTAssertNil(StubProtocol.sent.first?.value(forHTTPHeaderField: "Authorization"))
    }

    func testStartRefusesALinkThatIsNotAuthentic() async {
        StubProtocol.routes["/api/app/authentic/start"] = (200, #"{"handle":"h1","requestId":"r","appLink":"https://evil.example/login","displayCode":"N6Y-QME","expiresAt":"2026-12-15T21:40:00Z"}"#)
        do { _ = try await client.start(); XCTFail("expected badResponse") } catch {
            XCTAssertEqual(error as? DiracoPayAuthentic.Failure, .badResponse)
        }
    }

    func testStartWhenTheServerHasNoKeys() async {
        StubProtocol.routes["/api/app/authentic/start"] = (503, #"{"error":"authentic_not_configured"}"#)
        do { _ = try await client.start(); XCTFail("expected notConfigured") } catch {
            XCTAssertEqual(error as? DiracoPayAuthentic.Failure, .notConfigured)
        }
    }

    func testFinishOutcomes() async throws {
        let path = "/api/app/authentic/finish"
        StubProtocol.routes[path] = (200, #"{"status":"pending"}"#)
        let outcome1 = try await client.finish(handle: "h1")
        XCTAssertEqual(outcome1, .waiting)
        StubProtocol.routes[path] = (200, #"{"status":"rejected"}"#)
        let outcome2 = try await client.finish(handle: "h1")
        XCTAssertEqual(outcome2, .rejected)
        StubProtocol.routes[path] = (404, #"{"status":"expired"}"#)
        let outcome3 = try await client.finish(handle: "h1")
        XCTAssertEqual(outcome3, .expired)
        StubProtocol.routes[path] = (400, #"{"status":"rejected","error":"code_mismatch"}"#)
        let outcome4 = try await client.finish(handle: "h1")
        XCTAssertEqual(outcome4, .rejected)

        StubProtocol.routes[path] = (200, #"{"status":"approved","token":"tok","tokenType":"Bearer","expiresAt":"2027-01-14T21:36:00.000Z","user":{"id":"e7e3","email":"sara@example.com"}}"#)
        guard case .approved(let session) = try await client.finish(handle: "h1") else { return XCTFail("expected approved") }
        XCTAssertEqual(session.token, "tok")
        XCTAssertEqual(session.userID, "e7e3")
        XCTAssertFalse(session.isExpired)
        let body = try XCTUnwrap(StubProtocol.sent.last?.httpBody ?? StubProtocol.sent.last?.httpBodyStream.map { s -> Data in
            s.open(); defer { s.close() }
            var d = Data(); var buf = [UInt8](repeating: 0, count: 256)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: 256); if n <= 0 { break }; d.append(buf, count: n) }
            return d
        })
        XCTAssertEqual(String(data: body, encoding: .utf8), #"{"handle":"h1"}"#)
    }

    func testMeSendsTheBearerTokenAndSpotsSignOut() async throws {
        let session = DiracoPayAuthentic.Session(token: "tok", expiresAt: .distantFuture, userID: "e7e3", email: nil)
        StubProtocol.routes["/api/app/me"] = (200, #"{"id":"e7e3","email":"sara@example.com","displayName":"sara"}"#)
        let me = try await client.me(session)
        XCTAssertEqual(me.displayName, "sara")
        XCTAssertEqual(StubProtocol.sent.last?.value(forHTTPHeaderField: "Authorization"), "Bearer tok")

        StubProtocol.routes["/api/app/me"] = (401, #"{"error":"unauthorized"}"#)
        do { _ = try await client.me(session); XCTFail("expected signedOut") } catch {
            XCTAssertEqual(error as? DiracoPayAuthentic.Failure, .signedOut)
        }
    }

    func testTokenIsOnlyAddedForTheDiracoPayHost() {
        let session = DiracoPayAuthentic.Session(token: "tok", expiresAt: .distantFuture, userID: "u", email: nil)
        var other = URLRequest(url: URL(string: "https://elsewhere.example/api/app/me")!)
        client.authorize(&other, with: session)
        XCTAssertNil(other.value(forHTTPHeaderField: "Authorization"))
    }

    func testReturnLink() {
        XCTAssertTrue(DiracoPayAuthentic.isReturn(URL(string: "diro://authentic/return?authentic_request=854af0a1-8907-4b6b-8b40-3d53edb73667&authentic_status=approved")!))
        XCTAssertFalse(DiracoPayAuthentic.isReturn(URL(string: "diro://authentic/return?authentic_request=nope&authentic_status=approved")!))
        XCTAssertFalse(DiracoPayAuthentic.isReturn(URL(string: "diro://l/DEMO42")!))
    }
}
