import XCTest
@testable import DiracoPay

/// Answers every request from a table: path -> (status, body). Records what was sent.
final class StubProtocol: URLProtocol {
    static var routes: [String: (Int, String)] = [:]
    static var sent: [URLRequest] = []
    /// Answers used up first, before `routes`; nil is a lost connection.
    static var queue: [(Int, String)?] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.sent.append(request)
        if !Self.queue.isEmpty {
            guard let (status, body) = Self.queue.removeFirst() else {
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                return
            }
            return answer(status, body)
        }
        let (status, body) = Self.routes[request.url?.path ?? ""] ?? (404, "{}")
        answer(status, body)
    }
    private func answer(_ status: Int, _ body: String) {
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
        StubProtocol.queue = []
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

    private static let approved = #"{"status":"approved","token":"tok","tokenType":"Bearer","expiresAt":"2099-01-14T21:36:00.000Z","user":{"id":"e7e3","email":null}}"#

    private func started(expiresIn seconds: TimeInterval) -> DiracoPayAuthentic.Started {
        .init(handle: "h1", requestId: "r", appLink: URL(string: "authentic://login/x")!, displayCode: "N6Y-QME",
              expiresAt: Date().addingTimeInterval(seconds))
    }

    func testWaitingSurvivesALostConnectionAndABusyServer() async throws {
        StubProtocol.queue = [(200, #"{"status":"pending"}"#), nil, (502, "{}"), (200, Self.approved)]
        let outcome = try await client.waitForOutcome(of: started(expiresIn: 60), mayAsk: { true }, pause: {})
        guard case .approved(let session) = outcome else { return XCTFail("expected approved, got \(outcome)") }
        XCTAssertEqual(session.token, "tok")
        XCTAssertEqual(StubProtocol.sent.count, 4)
    }

    func testNothingIsAskedInTheBackgroundAndALateReturnStillSignsIn() async throws {
        StubProtocol.queue = [nil, (200, Self.approved)]
        var turns = 0
        let outcome = try await client.waitForOutcome(of: started(expiresIn: -15), mayAsk: { turns += 1; return turns > 3 }, pause: {
            if turns <= 3 { XCTAssertTrue(StubProtocol.sent.isEmpty) }
        })
        guard case .approved = outcome else { return XCTFail("expected approved, got \(outcome)") }
        XCTAssertEqual(StubProtocol.sent.count, 2)
    }

    func testWaitingEndsAfterTheExpiry() async throws {
        StubProtocol.queue = [(200, #"{"status":"pending"}"#)]
        let outcome = try await client.waitForOutcome(of: started(expiresIn: -1), mayAsk: { true }, pause: {})
        XCTAssertEqual(outcome, .expired)

        StubProtocol.queue = [nil, nil, nil]
        do {
            _ = try await client.waitForOutcome(of: started(expiresIn: -1), maxLateFailures: 3, mayAsk: { true }, pause: {})
            XCTFail("expected a network error")
        } catch { XCTAssertTrue(error is URLError) }
    }

    func testWaitingStopsAtAnErrorThatWontPass() async {
        StubProtocol.queue = [(503, "{}")]
        do {
            _ = try await client.waitForOutcome(of: started(expiresIn: 60), mayAsk: { true }, pause: {})
            XCTFail("expected notConfigured")
        } catch { XCTAssertEqual(error as? DiracoPayAuthentic.Failure, .notConfigured) }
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
