import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import DiracoWave

/// Answers requests from a table, and remembers what was asked.
final class GatewayStub: URLProtocol {
    struct Seen { let method: String; let url: URL; let headers: [String: String]; let body: [String: WaveJSON]? }

    private static let lock = NSLock()
    private static var routes: [String: (Int, String)] = [:]
    private static var failures: [String: URLError.Code] = [:]
    private static var seen: [Seen] = []

    static func reset() {
        lock.lock(); routes = [:]; failures = [:]; seen = []; lock.unlock()
    }

    static func route(_ action: String, status: Int = 200, _ json: String) {
        lock.lock(); routes[action] = (status, json); lock.unlock()
    }

    static func fail(_ action: String, _ code: URLError.Code) {
        lock.lock(); failures[action] = code; lock.unlock()
    }

    static var requests: [Seen] { lock.lock(); defer { lock.unlock() }; return seen }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let action = url.lastPathComponent
        var bodyData = request.httpBody
        if bodyData == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
            bodyData = data
        }
        let body = bodyData.flatMap { try? JSONDecoder().decode(ServerJSON.self, from: $0).value.object }
        Self.lock.lock()
        Self.seen.append(Seen(method: request.httpMethod ?? "GET", url: url, headers: request.allHTTPHeaderFields ?? [:], body: body))
        let route = Self.routes[action]
        let failure = Self.failures[action]
        Self.lock.unlock()
        if let failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        let (status, json) = route ?? (404, #"{"error":"not_found"}"#)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class GatewayAPITests: XCTestCase {
    private var api: GatewayAPI!

    override func setUp() {
        super.setUp()
        GatewayStub.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatewayStub.self]
        api = GatewayAPI(baseURL: URL(string: "https://pay.example.test")!, session: URLSession(configuration: configuration)) { "app-session-token" }
    }

    func testPingReportsEachService() async throws {
        GatewayStub.route("ping", #"{"ok":true,"now":"2026-12-16T08:00:00.123Z","backend":true,"bank":false,"authentic":true}"#)
        let ping = try await api.ping()
        XCTAssertTrue(ping.backend)
        XCTAssertFalse(ping.bank)
        XCTAssertTrue(ping.authentic)
        XCTAssertNotNil(ping.serverTime)
        let seen = try XCTUnwrap(GatewayStub.requests.first)
        XCTAssertEqual(seen.method, "GET")
        XCTAssertEqual(seen.url.absoluteString, "https://pay.example.test/api/app/gateway/ping")
        XCTAssertEqual(seen.headers["Authorization"], "Bearer app-session-token")
    }

    func testStartSendsTheStatusAndReadsTheGateway() async throws {
        GatewayStub.route("start", #"{"gatewayId":"gw_abc123","cursor":7,"security":{"state":"ok","failures":0},"heartbeatMs":5000}"#)
        let status = GatewayStatusReport(internet: true, localNetwork: true, backend: true, authentic: true, bank: true)
        let started = try await api.start(deviceName: "Sara’s iPhone", appVersion: "1.4", status: status)
        XCTAssertEqual(started.gatewayId, "gw_abc123")
        XCTAssertEqual(started.cursor, 7)
        XCTAssertEqual(started.security?.state, .ok)
        let body = try XCTUnwrap(GatewayStub.requests.first?.body)
        XCTAssertEqual(body["deviceName"], "Sara’s iPhone")
        XCTAssertEqual(body["status"]?["localNetwork"], true)
        XCTAssertEqual(body["status"]?["bank"], true)
    }

    func testLockAndBlockComeBackWithTheirDetails() async {
        GatewayStub.route("start", status: 423,
                          #"{"error":"blocked","message":"Wireless is blocked.","security":{"state":"blocked","caseRef":"FC-20261216-K7Q4M","since":"2026-12-16T08:00:00.000Z","notBefore":"2026-12-16T11:00:00.000Z","endsAt":"2027-01-15T08:00:00.000Z"}}"#)
        do {
            _ = try await api.start(deviceName: "iPhone", appVersion: "1", status: .init(internet: true, localNetwork: true, backend: true, authentic: true, bank: true))
            XCTFail("expected an error")
        } catch let e as GatewayAPIError {
            XCTAssertEqual(e.status, 423)
            XCTAssertEqual(e.code, "blocked")
            XCTAssertEqual(e.security?.state, .blocked)
            XCTAssertEqual(e.security?.caseRef, "FC-20261216-K7Q4M")
            XCTAssertNotNil(e.security?.notBefore)
            XCTAssertNotNil(e.security?.endsAt)
        } catch {
            XCTFail("\(error)")
        }
    }

    func testAnExpiredSessionMeansSignInAgain() async {
        GatewayStub.route("ping", status: 401, #"{"error":"unauthorized"}"#)
        do {
            _ = try await api.ping()
            XCTFail("expected an error")
        } catch let e as GatewayAPIError {
            XCTAssertTrue(e.needsSignIn)
        } catch {
            XCTFail("\(error)")
        }
    }

    func testNetworkFailuresAreNamed() async {
        for (code, expected) in [(URLError.Code.cannotFindHost, "dns"), (.notConnectedToInternet, "offline"), (.timedOut, "timeout"),
                                 (.serverCertificateUntrusted, "tls")] {
            GatewayStub.reset()
            GatewayStub.fail("ping", code)
            do {
                _ = try await api.ping()
                XCTFail("expected an error")
            } catch let e as GatewayAPIError {
                XCTAssertEqual(e.code, expected)
                XCTAssertEqual(e.status, 0)
                XCTAssertTrue(e.isNetwork)
            } catch {
                XCTFail("\(error)")
            }
        }
    }

    func testEventsAreTyped() async throws {
        GatewayStub.route("events", #"""
        {"events":[
          {"seq":8,"type":"pair","data":{"pairingId":"gp_1","attempt":"new","browser":{"name":"Chrome on macOS","ip":"192.168.1.20"},"expiresAt":"2026-12-16T09:00:00.000Z"},"at":1},
          {"seq":9,"type":"signal","data":{"pairingId":"gp_1","kind":"answer","sdp":"v=0\r\n","offerId":"offer_0123456789abcdef"},"at":2},
          {"seq":10,"type":"signal","data":{"pairingId":"gp_1","kind":"bye","offerId":"offer_0123456789abcdef"},"at":3},
          {"seq":11,"type":"active","data":{"pairingId":"gp_1"},"at":4},
          {"seq":12,"type":"ended","data":{"pairingId":"gp_1","reason":"not_me"},"at":5},
          {"seq":13,"type":"security","data":{"state":"locked","until":"2026-12-16T09:00:00.000Z","failures":1},"at":6},
          {"seq":14,"type":"stopped","data":{"reason":"replaced"},"at":7},
          {"seq":15,"type":"something-new","data":{},"at":8}
        ],"cursor":15}
        """#)
        let batch = try await api.events(gatewayId: "gw_abc", after: 7)
        XCTAssertEqual(batch.cursor, 15)
        XCTAssertEqual(batch.events.map(\.seq), Array(8...15))
        guard case let .pair(id, attempt, name, ip, expires) = batch.events[0].event else { return XCTFail("pair") }
        XCTAssertEqual([id, attempt, name, ip], ["gp_1", "new", "Chrome on macOS", "192.168.1.20"])
        XCTAssertNotNil(expires)
        XCTAssertEqual(batch.events[1].event, .answer(pairingId: "gp_1", sdp: "v=0\r\n", offerId: "offer_0123456789abcdef"))
        XCTAssertEqual(batch.events[2].event, .bye(pairingId: "gp_1", offerId: "offer_0123456789abcdef"))
        XCTAssertEqual(batch.events[3].event, .active(pairingId: "gp_1"))
        XCTAssertEqual(batch.events[4].event, .ended(pairingId: "gp_1", reason: "not_me"))
        guard case let .security(security) = batch.events[5].event else { return XCTFail("security") }
        XCTAssertEqual(security.state, .locked)
        XCTAssertEqual(security.failures, 1)
        XCTAssertEqual(batch.events[6].event, .stopped(reason: "replaced"))
        XCTAssertEqual(batch.events[7].event, .unknown(type: "something-new"))
        let url = try XCTUnwrap(GatewayStub.requests.first?.url)
        XCTAssertEqual(url.query, "gatewayId=gw_abc&after=7")
    }

    func testHeartbeatCarriesTheChannel() async throws {
        GatewayStub.route("heartbeat", #"{"gatewayId":"gw_abc","cursor":3,"pairing":{"id":"gp_1","state":"active","browser":"Chrome on macOS","ip":"192.168.1.20"}}"#)
        let status = GatewayStatusReport(internet: true, localNetwork: true, backend: true, authentic: true, bank: true)
        let beat = try await api.heartbeat(gatewayId: "gw_abc", status: status,
                                           channel: GatewayChannelReport(pairingId: "gp_1", state: .open, rttMs: 12))
        XCTAssertEqual(beat.pairing?.id, "gp_1")
        XCTAssertEqual(beat.pairing?.ip, "192.168.1.20")
        let body = try XCTUnwrap(GatewayStub.requests.first?.body)
        XCTAssertEqual(body["channel"], ["pairingId": "gp_1", "state": "open", "rttMs": 12])
        XCTAssertEqual(body["gatewayId"], "gw_abc")
    }

    func testSignalConfirmReportAndStop() async throws {
        for action in ["signal", "confirm", "report", "stop"] { GatewayStub.route(action, #"{"ok":true}"#) }
        try await api.signalOffer(gatewayId: "gw", pairingId: "gp", sdp: "v=0", offerId: "offer_0123456789abcdef")
        try await api.confirm(gatewayId: "gw", pairingId: "gp", channelBinding: String(repeating: "A", count: 43))
        try await api.report(gatewayId: "gw", pairingId: "gp", kind: .keyMismatch)
        try await api.stop(gatewayId: "gw")
        let bodies = GatewayStub.requests.compactMap(\.body)
        XCTAssertEqual(bodies[0]["kind"], "offer")
        XCTAssertEqual(bodies[0]["offerId"], "offer_0123456789abcdef")
        XCTAssertEqual(bodies[1]["cb"]?.string?.count, 43)
        XCTAssertEqual(bodies[2]["kind"], "key_mismatch")
        XCTAssertEqual(bodies[3], ["gatewayId": "gw"])
    }
}

final class WaveConnectivityTests: XCTestCase {
    private let wifi = [LocalInterface(name: "en0", address: "192.168.1.14", kind: .wifi)]

    func testEveryLayerMustHold() {
        let ping = GatewayPing(backend: true, bank: true, authentic: true, serverTime: nil, latencyMs: 40)
        let ok = WaveConnectivity.evaluate(path: .init(satisfied: true, localInterfaces: wifi), permission: .granted, ping: .success(ping))
        XCTAssertTrue(ok.bankingAllowed)
        XCTAssertEqual(ok.available, WaveConnectivity.Layer.allCases)
        XCTAssertEqual(ok.available.map(\.rawValue),
                       ["LOCAL_NETWORK_AVAILABLE", "INTERNET_AVAILABLE", "BACKEND_AVAILABLE", "AUTHENTICATION_AVAILABLE", "BANKING_AVAILABLE"])

        let noPermission = WaveConnectivity.evaluate(path: .init(satisfied: true, localInterfaces: wifi), permission: .denied, ping: .success(ping))
        XCTAssertFalse(noPermission.localNetwork)
        XCTAssertFalse(noPermission.bankingAllowed)

        var noBank = ping
        noBank.bank = false
        let bankDown = WaveConnectivity.evaluate(path: .init(satisfied: true, localInterfaces: wifi), permission: .granted, ping: .success(noBank))
        XCTAssertFalse(bankDown.banking)
        XCTAssertTrue(bankDown.internet)
        XCTAssertFalse(bankDown.bankingAllowed)
    }

    func testWiFiWithoutInternetIsNotInternet() {
        let dns = WaveConnectivity.evaluate(path: .init(satisfied: true, localInterfaces: wifi), permission: .granted,
                                            ping: .failure(GatewayAPIError(status: 0, code: "dns")))
        XCTAssertTrue(dns.localNetwork)
        XCTAssertFalse(dns.internet)
        XCTAssertFalse(dns.dns)
        XCTAssertEqual(dns.available, [.localNetwork])

        let refused = WaveConnectivity.evaluate(path: .init(satisfied: true, localInterfaces: wifi), permission: .granted,
                                                ping: .failure(GatewayAPIError(status: 401, code: "unauthorized")))
        XCTAssertTrue(refused.internet, "an answer from Diraco Pay proves the internet works")
        XCTAssertTrue(refused.signInRequired)
        XCTAssertFalse(refused.authentication)
        XCTAssertEqual(WirelessGateway.problem(for: refused, error: GatewayAPIError(status: 401, code: "unauthorized")), .signInRequired)
        XCTAssertEqual(WirelessGateway.problem(for: dns, error: GatewayAPIError(status: 0, code: "dns")), .dns)
    }

    func testInterfacesThatABrowserNearbyCanUse() {
        XCTAssertEqual(LocalInterfaces.classify(name: "en0", octets: [192, 168, 1, 14])?.kind, .wifi)
        XCTAssertEqual(LocalInterfaces.classify(name: "bridge100", octets: [172, 20, 10, 1])?.kind, .hotspot)
        XCTAssertEqual(LocalInterfaces.classify(name: "en5", octets: [10, 0, 0, 5])?.kind, .other)
        XCTAssertNil(LocalInterfaces.classify(name: "pdp_ip0", octets: [10, 64, 1, 2]), "cellular")
        XCTAssertNil(LocalInterfaces.classify(name: "utun3", octets: [10, 8, 0, 2]), "VPN tunnel")
        XCTAssertNil(LocalInterfaces.classify(name: "lo0", octets: [127, 0, 0, 1]))
        XCTAssertNil(LocalInterfaces.classify(name: "en0", octets: [84, 22, 10, 1]), "public address")
        XCTAssertNil(LocalInterfaces.classify(name: "en0", octets: [172, 32, 0, 1]))
        XCTAssertNotNil(LocalInterfaces.classify(name: "en0", octets: [169, 254, 3, 4]))
        _ = LocalInterfaces.current() // reads the real interfaces without crashing
    }
}
