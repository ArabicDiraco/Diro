import Foundation
import XCTest
@testable import DiracoWave

private let phoneFP = "sha-256 3A:91:0C:5E:77:12:AB:CD:EF:01:23:45:67:89:9A:BC:DE:F0:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE"
private let browserFP = "sha-256 C4:08:1D:2F:3E:4A:5B:6C:7D:8E:9F:A0:B1:C2:D3:E4:F5:06:17:28:39:4A:5B:6C:7D:8E:9F:A0:B1:C2:D3:E4"
private let wifi = [LocalInterface(name: "en0", address: "192.168.1.14", kind: .wifi)]

/// Diraco Pay as the gateway sees it, with scripted answers and a mailbox for events.
final class FakeBackend: GatewayBackend {
    private let lock = NSLock()
    var pingResult: Result<GatewayPing, GatewayAPIError> = .success(GatewayPing(backend: true, bank: true, authentic: true,
                                                                                 serverTime: nil, latencyMs: 30))
    var startResult: Result<GatewayStarted, GatewayAPIError> = .success(GatewayStarted(gatewayId: "gw_test1", cursor: 0,
                                                                                         security: WaveSecurity(state: .ok, failures: 0),
                                                                                         heartbeatMs: 50))
    var heartbeatError: GatewayAPIError?
    private var mailbox: [(Int64, GatewayServerEvent)] = []
    private var nextSeq: Int64 = 1
    private(set) var pings = 0
    private(set) var starts = 0
    private(set) var beats = 0
    private(set) var lastStatus: GatewayStatusReport?
    private(set) var offers: [(pairingId: String, sdp: String, offerId: String)] = []
    private(set) var confirms: [(pairingId: String, cb: String)] = []
    private(set) var reports: [(pairingId: String, kind: GatewayReportKind)] = []
    private(set) var stops: [String] = []
    var onOffer: ((String, String, String) -> Void)?

    func sync<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    func push(_ event: GatewayServerEvent) { sync { mailbox.append((nextSeq, event)); nextSeq += 1 } }

    func ping() async throws -> GatewayPing {
        let result: Result<GatewayPing, GatewayAPIError> = sync { pings += 1; return pingResult }
        return try result.get()
    }

    func start(deviceName: String, appVersion: String, status: GatewayStatusReport) async throws -> GatewayStarted {
        let result: Result<GatewayStarted, GatewayAPIError> = sync { starts += 1; lastStatus = status; return startResult }
        return try result.get()
    }

    func heartbeat(gatewayId: String, status: GatewayStatusReport, channel: GatewayChannelReport?) async throws -> GatewayBeat {
        let error: GatewayAPIError? = sync { beats += 1; lastStatus = status; return heartbeatError }
        if let error { throw error }
        return GatewayBeat(cursor: 0, pairing: nil)
    }

    func events(gatewayId: String, after: Int64) async throws -> GatewayEventBatch {
        for _ in 0..<40 {
            if Task.isCancelled { throw CancellationError() }
            let ready: [(Int64, GatewayServerEvent)] = sync { mailbox.filter { $0.0 > after } }
            if !ready.isEmpty {
                return GatewayEventBatch(events: ready.map { (seq: $0.0, event: $0.1) }, cursor: ready.last!.0)
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        return GatewayEventBatch(events: [], cursor: after)
    }

    func signalOffer(gatewayId: String, pairingId: String, sdp: String, offerId: String) async throws {
        let handler: ((String, String, String) -> Void)? = sync { offers.append((pairingId, sdp, offerId)); return onOffer }
        handler?(pairingId, sdp, offerId)
    }

    func signalBye(gatewayId: String, pairingId: String) async throws {}

    func confirm(gatewayId: String, pairingId: String, channelBinding: String) async throws {
        sync { confirms.append((pairingId, channelBinding)) }
    }

    func report(gatewayId: String, pairingId: String, kind: GatewayReportKind) async throws {
        sync { reports.append((pairingId, kind)) }
    }

    func stop(gatewayId: String) async throws { sync { stops.append(gatewayId) } }
}

/// A peer connection whose far end is a browser-side WaveSession in memory.
final class FakePeer: WavePeerConnection {
    let queue: DispatchQueue
    let localSDP = "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\na=fingerprint:\(phoneFP)\r\n"
    weak var delegate: WavePeerConnectionDelegate?
    var browser: WaveSession?
    private(set) var answers: [String] = []
    private(set) var closed = false

    init(queue: DispatchQueue) { self.queue = queue }

    func setRemoteAnswer(_ sdp: String, completion: @escaping (Error?) -> Void) {
        answers.append(sdp)
        queue.async {
            completion(nil)
            self.delegate?.peerConnectionDidOpen(self)
            self.browser?.start()
        }
    }

    func sendText(_ text: String) { if !closed { browser?.receiveText(text) } }
    func sendBinary(_ data: Data) { if !closed { browser?.receiveBinary(data) } }
    var bufferedAmount: UInt64 { 0 }

    func close() {
        guard !closed else { return }
        closed = true
        browser?.channelClosed()
    }

    /// What the browser sends arrives here.
    func deliverText(_ text: String) { queue.async { if !self.closed { self.delegate?.peerConnection(self, didReceiveText: text) } } }
    func deliverBinary(_ data: Data) { queue.async { if !self.closed { self.delegate?.peerConnection(self, didReceiveBinary: data) } } }

    func remoteClosed() {
        queue.async {
            guard !self.closed else { return }
            self.closed = true
            self.delegate?.peerConnectionDidClose(self)
        }
    }
}

final class FakeTransport: WaveTransportFactory {
    private let lock = NSLock()
    private var made: [FakePeer] = []
    var peers: [FakePeer] { lock.lock(); defer { lock.unlock() }; return made }

    func makeConnection(queue: DispatchQueue, completion: @escaping (Result<WavePeerConnection, Error>) -> Void) {
        let peer = FakePeer(queue: queue)
        lock.lock(); made.append(peer); lock.unlock()
        queue.async { completion(.success(peer)) }
    }
}

final class FakeNetwork: WaveNetworkObserver {
    private let lock = NSLock()
    private var path = WaveNetworkPath(satisfied: true, localInterfaces: wifi)
    private var handler: ((WaveNetworkPath) -> Void)?

    var current: WaveNetworkPath { lock.lock(); defer { lock.unlock() }; return path }
    func start(_ onChange: @escaping (WaveNetworkPath) -> Void) { lock.lock(); handler = onChange; lock.unlock() }
    func stop() { lock.lock(); handler = nil; lock.unlock() }

    func change(_ next: WaveNetworkPath) {
        lock.lock(); path = next; let h = handler; lock.unlock()
        h?(next)
    }
}

final class FakeAuthorizer: WaveLocalNetworkAuthorizer {
    var answer: LocalNetworkPermission = .granted
    func request(completion: @escaping (LocalNetworkPermission) -> Void) {
        let answer = self.answer
        DispatchQueue.global().async { completion(answer) }
    }
}

/// The browser's channel: what its session sends goes to the phone's peer connection. With `stallAfterBinaries`
/// the link goes quiet after that many chunks (nothing more arrives, in order), like a browser that stops mid-file.
final class BrowserChannel: WaveChannel {
    weak var peer: FakePeer?
    private let lock = NSLock()
    private let stallAfterBinaries: Int?
    private var binaries = 0

    init(peer: FakePeer, stallAfterBinaries: Int? = nil) {
        self.peer = peer
        self.stallAfterBinaries = stallAfterBinaries
    }

    func sendText(_ text: String) { if pass(binary: false) { peer?.deliverText(text) } }
    func sendBinary(_ data: Data) { if pass(binary: true) { peer?.deliverBinary(data) } }
    func close() { peer?.remoteClosed() }
    var bufferedAmount: UInt64 { 0 }

    private func pass(binary: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let limit = stallAfterBinaries, binaries >= limit { return false }
        if binary { binaries += 1 }
        return true
    }
}

/// Plays the browser and Diraco Pay's forwarding: answers each offer with a browser session over a fake peer.
final class Harness {
    let backend = FakeBackend()
    let transport = FakeTransport()
    let network = FakeNetwork()
    let authorizer = FakeAuthorizer()
    let inbox: WaveInbox
    let gateway: WirelessGateway
    let snapshots = SnapshotLog()
    let browserLog = EventLog()
    let browserSinks = SinkRecorder()
    var browserSeesPhoneFP = phoneFP
    var stallBrowserAfterBinaries: Int?
    private let lock = NSLock()
    private var browsers: [WaveSession] = []
    var hasSession = true

    var browser: WaveSession? { lock.lock(); defer { lock.unlock() }; return browsers.last }

    init(test: XCTestCase) {
        inbox = WaveInbox(folder: FileManager.default.temporaryDirectory.appendingPathComponent("wave-inbox-\(UUID().uuidString)"))
        var options = WirelessGateway.Options()
        options.heartbeatMs = 40
        options.pingEveryBeats = 1000
        options.connectTimeoutMs = 3000
        let box = HarnessBox()
        gateway = WirelessGateway(backend: backend, transport: transport, network: network, localNetwork: authorizer, inbox: inbox,
                                  deviceName: "Sara’s iPhone", appVersion: "1.0", hasSession: { box.harness?.hasSession ?? false },
                                  options: options)
        box.harness = self
        gateway.onChange = { [snapshots] in snapshots.add($0) }
        backend.onOffer = { [weak self] pairingId, sdp, offerId in self?.answer(pairingId: pairingId, offerSDP: sdp, offerId: offerId) }
    }

    deinit { try? FileManager.default.removeItem(at: inbox.folder) }

    private func answer(pairingId: String, offerSDP: String, offerId: String) {
        // Diraco Pay hands the offer to the browser; the browser answers with its own fingerprint.
        guard let peer = transport.peers.last else { return }
        var options = WaveSession.Options(role: .browser, pairingId: pairingId, deviceName: "Chrome on macOS",
                                          localFingerprint: browserFP, remoteFingerprint: browserSeesPhoneFP)
        options.pingIntervalMs = 5000
        let browserLog = self.browserLog
        let channel = BrowserChannel(peer: peer, stallAfterBinaries: stallBrowserAfterBinaries)
        let session = WaveSession(options: options, channel: channel, sinkFactory: browserSinks.factory) {
            browserLog.add($0)
        }
        peer.browser = session
        lock.lock(); browsers.append(session); lock.unlock()
        XCTAssertEqual(WaveCrypto.sdpFingerprint(offerSDP), phoneFP)
        backend.push(.answer(pairingId: pairingId, sdp: "v=0\r\na=fingerprint:\(browserFP)\r\n", offerId: offerId))
    }
}

private final class HarnessBox { weak var harness: Harness? }

final class SnapshotLog {
    private let lock = NSLock()
    private var all: [WirelessGateway.Snapshot] = []
    private var waiters: [(match: (WirelessGateway.Snapshot) -> Bool, expectation: XCTestExpectation)] = []

    func add(_ s: WirelessGateway.Snapshot) {
        lock.lock()
        all.append(s)
        var done: [XCTestExpectation] = []
        waiters.removeAll { w in
            guard w.match(s) else { return false }
            done.append(w.expectation)
            return true
        }
        lock.unlock()
        done.forEach { $0.fulfill() }
    }

    var last: WirelessGateway.Snapshot? { lock.lock(); defer { lock.unlock() }; return all.last }
    var states: [WirelessGateway.State] { lock.lock(); defer { lock.unlock() }; return all.map(\.state) }

    func expect(_ test: XCTestCase, _ description: String, _ match: @escaping (WirelessGateway.Snapshot) -> Bool) -> XCTestExpectation {
        let e = test.expectation(description: description)
        lock.lock()
        if let last = all.last, match(last) {
            lock.unlock()
            e.fulfill()
        } else {
            waiters.append((match, e))
            lock.unlock()
        }
        return e
    }
}

final class WirelessGatewayTests: XCTestCase {
    private func waitFor(_ h: Harness, _ description: String, timeout: TimeInterval = 10, _ match: @escaping (WirelessGateway.Snapshot) -> Bool) {
        wait(for: [h.snapshots.expect(self, description, match)], timeout: timeout)
    }

    /// Turns the gateway on and pairs one browser up to "active".
    private func connect(_ h: Harness, pairingId: String = "gp_pairing01") {
        h.gateway.turnOn()
        waitFor(h, "waiting for pairing") { $0.state == .waitingForPairing }
        h.backend.push(.pair(pairingId: pairingId, attempt: "new", browserName: "Chrome on macOS", browserIP: "192.168.1.20", expiresAt: nil))
        let browserReady = h.browserLog.expect(self, "browser ready", isReady)
        waitFor(h, "code shown") { $0.pairing?.code != nil }
        wait(for: [browserReady], timeout: 10)
        h.backend.push(.active(pairingId: pairingId))
        waitFor(h, "connected") { $0.state == .connected }
    }

    func testStartsChecksPairsAndConfirmsTheBinding() throws {
        let h = Harness(test: self)
        connect(h)
        let states = h.snapshots.states
        for state in [WirelessGateway.State.initializing, .checkingConnectivity, .authenticating, .starting, .waitingForPairing, .pairing, .connected] {
            XCTAssertTrue(states.contains(state), "went through \(state.rawValue)")
        }
        let snapshot = try XCTUnwrap(h.snapshots.last)
        XCTAssertEqual(snapshot.connectedDevices, 1)
        XCTAssertEqual(snapshot.pairing?.browserName, "Chrome on macOS")
        XCTAssertEqual(snapshot.pairing?.browserIP, "192.168.1.20")
        XCTAssertEqual(snapshot.pairing?.code, h.browserLog.ready?.sas)
        XCTAssertTrue(snapshot.connectivity.bankingAllowed)
        XCTAssertEqual(h.backend.sync { h.backend.confirms.map { $0.cb } }, [h.browserLog.ready?.channelBinding].compactMap { $0 })
        XCTAssertEqual(h.backend.sync { h.backend.lastStatus }, GatewayStatusReport(internet: true, localNetwork: true, backend: true, authentic: true, bank: true))
        XCTAssertEqual(h.transport.peers.last?.answers.count, 1)
    }

    func testFilesGoBothWaysThroughTheInbox() throws {
        let h = Harness(test: self)
        connect(h)
        // Browser → iPhone: lands in the inbox.
        let statement = pdfBytes(400_000)
        let done = expectation(description: "offered")
        var tid = ""
        h.browser?.sendFile(WaveMemorySource(statement), name: "Statement December.pdf") { result in
            if case .success(let id) = result { tid = id }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        waitFor(h, "received") { $0.transfers.contains { $0.tid == tid && $0.state == .done } }
        let file = try XCTUnwrap(h.inbox.files().first)
        XCTAssertEqual(file.name, "Statement December.pdf")
        XCTAssertEqual(try Data(contentsOf: file.url), statement)
        XCTAssertTrue(h.snapshots.states.contains(.transferActive))
        waitFor(h, "back to connected") { $0.state == .connected }
        XCTAssertEqual(h.snapshots.last?.diagnostics.transfersDone, 1)
        XCTAssertEqual(h.snapshots.last?.diagnostics.bytesReceived, Int64(statement.count))

        // iPhone → browser: a copy from the document picker, removed afterwards.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString).csv")
        let csv = Data("date,amount\n2026-12-01,42\n".utf8)
        try csv.write(to: copy)
        let sent = expectation(description: "sent")
        var outTid = ""
        h.gateway.sendFile(at: copy, deleteWhenDone: true) { result in
            if case .success(let id) = result { outTid = id }
            sent.fulfill()
        }
        wait(for: [sent], timeout: 5)
        wait(for: [h.browserLog.expect(self, "browser has it", transfer({ outTid }, .done))], timeout: 10)
        XCTAssertEqual(h.browserSinks.sink(outTid)?.data, csv)
        waitFor(h, "phone saw it done") { $0.transfers.contains { $0.tid == outTid && $0.state == .done } }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "the picker copy is deleted")
    }

    func testNothingStartsWithoutTheAppSession() {
        let h = Harness(test: self)
        h.hasSession = false
        h.gateway.turnOn()
        waitFor(h, "error") { $0.state == .error }
        XCTAssertEqual(h.snapshots.last?.problem, .signInRequired)
        XCTAssertEqual(h.backend.sync { h.backend.pings }, 0)
    }

    func testAnExpiredSessionMeansSignInAgain() {
        let h = Harness(test: self)
        h.backend.pingResult = .failure(GatewayAPIError(status: 401, code: "unauthorized"))
        h.gateway.turnOn()
        waitFor(h, "error") { $0.state == .error }
        XCTAssertEqual(h.snapshots.last?.problem, .signInRequired)
        XCTAssertEqual(h.backend.sync { h.backend.starts }, 0)
    }

    func testLocalNetworkPermissionIsRequired() {
        let h = Harness(test: self)
        h.authorizer.answer = .denied
        h.gateway.turnOn()
        waitFor(h, "error") { $0.state == .error }
        XCTAssertEqual(h.snapshots.last?.problem, .localNetworkDenied)
        XCTAssertEqual(h.backend.sync { h.backend.pings }, 0)
    }

    func testNoWiFiOrHotspotMeansNoGateway() {
        let h = Harness(test: self)
        h.network.change(WaveNetworkPath(satisfied: true, localInterfaces: []))
        h.gateway.turnOn()
        waitFor(h, "error") { $0.state == .error }
        XCTAssertEqual(h.snapshots.last?.problem, .noLocalNetwork)
    }

    func testTheBankMustBeReachable() {
        let h = Harness(test: self)
        h.backend.pingResult = .success(GatewayPing(backend: true, bank: false, authentic: true, serverTime: nil, latencyMs: 20))
        h.gateway.turnOn()
        waitFor(h, "error") { $0.state == .error }
        XCTAssertEqual(h.snapshots.last?.problem, .bankUnavailable)
        XCTAssertEqual(h.backend.sync { h.backend.starts }, 0)
    }

    func testALockShowsWhenItEnds() {
        let h = Harness(test: self)
        let until = Date().addingTimeInterval(3600)
        let lock = WaveSecurity(state: .locked, failures: 1, until: until)
        h.backend.startResult = .failure(GatewayAPIError(status: 423, code: "locked", security: lock))
        h.gateway.turnOn()
        waitFor(h, "error") { $0.state == .error }
        XCTAssertEqual(h.snapshots.last?.problem, .locked(lock))
        XCTAssertEqual(h.snapshots.last?.security?.until, until)
    }

    func testABlockFromDiracoPayStopsEverything() {
        let h = Harness(test: self)
        connect(h)
        let block = WaveSecurity(state: .blocked, caseRef: "FC-20261216-K7Q4M", since: Date(), notBefore: Date().addingTimeInterval(3 * 3600),
                                 endsAt: Date().addingTimeInterval(30 * 86400))
        let browserClosed = h.browserLog.expect(self, "browser closed", isClosed)
        h.backend.push(.security(block))
        waitFor(h, "blocked") { $0.state == .error }
        wait(for: [browserClosed], timeout: 5)
        let last = h.snapshots.last
        XCTAssertEqual(last?.problem, .blocked(block))
        XCTAssertNil(last?.pairing)
        XCTAssertNil(last?.gatewayId)
        XCTAssertEqual(last?.connectedDevices, 0)
    }

    func testWrongKeysAreReportedAsAFailedAttempt() {
        let h = Harness(test: self)
        h.browserSeesPhoneFP = "sha-256 00:11:22:33" // someone in the middle swapped the certificate
        h.gateway.turnOn()
        waitFor(h, "waiting") { $0.state == .waitingForPairing }
        h.backend.push(.pair(pairingId: "gp_pairing01", attempt: "new", browserName: "Chrome", browserIP: "192.168.1.20", expiresAt: nil))
        let reported = expectation(description: "reported")
        DispatchQueue.global().async {
            for _ in 0..<500 {
                if h.backend.sync({ !h.backend.reports.isEmpty }) { return reported.fulfill() }
                usleep(10_000)
            }
        }
        wait(for: [reported], timeout: 10)
        XCTAssertEqual(h.backend.sync { h.backend.reports.first?.kind }, .keyMismatch)
        XCTAssertEqual(h.backend.sync { h.backend.reports.first?.pairingId }, "gp_pairing01")
        XCTAssertTrue(h.backend.sync { h.backend.confirms.isEmpty }, "no binding is confirmed with wrong keys")
    }

    func testThisWasntMeEndsThePairingAndIsReported() {
        let h = Harness(test: self)
        connect(h)
        h.gateway.reportNotMe()
        waitFor(h, "dropped") { $0.pairing?.active == false }
        let reported = expectation(description: "reported")
        DispatchQueue.global().async {
            for _ in 0..<300 {
                if h.backend.sync({ !h.backend.reports.isEmpty }) { return reported.fulfill() }
                usleep(10_000)
            }
        }
        wait(for: [reported], timeout: 5)
        XCTAssertEqual(h.backend.sync { h.backend.reports.first?.kind }, .notMe)
        h.backend.push(.ended(pairingId: "gp_pairing01", reason: "not_me"))
        waitFor(h, "waiting again") { $0.state == .waitingForPairing && $0.lastEnded == "not_me" }
    }

    func testLosingTheNetworkStopsAtOnce() {
        let h = Harness(test: self)
        connect(h)
        let browserClosed = h.browserLog.expect(self, "browser closed", isClosed)
        h.network.change(WaveNetworkPath(satisfied: false, localInterfaces: []))
        waitFor(h, "disconnected") { $0.state == .disconnected }
        wait(for: [browserClosed], timeout: 5)
        XCTAssertEqual(h.snapshots.last?.problem, .networkLost)
        XCTAssertNil(h.snapshots.last?.pairing)
        // Turning on again checks everything afresh.
        h.network.change(WaveNetworkPath(satisfied: true, localInterfaces: wifi))
        let pingsBefore = h.backend.sync { h.backend.pings }
        h.gateway.turnOn()
        waitFor(h, "running again") { $0.state == .waitingForPairing }
        XCTAssertEqual(h.backend.sync { h.backend.pings }, pingsBefore + 1)
        XCTAssertEqual(h.backend.sync { h.backend.starts }, 2)
    }

    func testMissedHeartbeatsCountAsALostNetwork() {
        let h = Harness(test: self)
        h.gateway.turnOn()
        waitFor(h, "waiting") { $0.state == .waitingForPairing }
        h.backend.heartbeatError = GatewayAPIError(status: 0, code: "timeout")
        waitFor(h, "disconnected") { $0.state == .disconnected }
        XCTAssertEqual(h.snapshots.last?.problem, .networkLost)
        XCTAssertGreaterThanOrEqual(h.snapshots.last?.diagnostics.heartbeatFailures ?? 0, 2)
    }

    func testAForgottenGatewayStops() {
        let h = Harness(test: self)
        h.gateway.turnOn()
        waitFor(h, "waiting") { $0.state == .waitingForPairing }
        h.backend.heartbeatError = GatewayAPIError(status: 404, code: "gateway_not_found")
        waitFor(h, "disconnected") { $0.state == .disconnected }
        XCTAssertEqual(h.snapshots.last?.problem, .stoppedByServer("gateway_not_found"))
    }

    func testLeavingTheScreenSuspends() {
        let h = Harness(test: self)
        connect(h)
        h.gateway.appDidEnterBackground()
        waitFor(h, "suspended") { $0.state == .suspended }
        XCTAssertEqual(h.snapshots.last?.problem, .suspended)
    }

    func testAByeWaitsForTheBrowserToReconnect() {
        let h = Harness(test: self)
        connect(h)
        let firstOffer = h.backend.sync { h.backend.offers.last?.offerId }
        h.backend.push(.bye(pairingId: "gp_pairing01", offerId: firstOffer))
        waitFor(h, "pairing again") { $0.state == .pairing && $0.pairing?.active == false }
        let readyAgain = expectation(description: "two confirms")
        DispatchQueue.global().async {
            for _ in 0..<500 {
                if h.backend.sync({ h.backend.confirms.count >= 2 }) { return readyAgain.fulfill() }
                usleep(10_000)
            }
        }
        h.backend.push(.pair(pairingId: "gp_pairing01", attempt: "reconnect", browserName: "Chrome on macOS", browserIP: "192.168.1.20", expiresAt: nil))
        wait(for: [readyAgain], timeout: 10)
        h.backend.push(.active(pairingId: "gp_pairing01"))
        waitFor(h, "connected again") { $0.state == .connected }
        XCTAssertEqual(h.snapshots.last?.diagnostics.reconnects, 1)
        XCTAssertEqual(h.backend.sync { h.backend.offers.count }, 2)
        XCTAssertNotEqual(h.backend.sync { h.backend.offers.last?.offerId }, firstOffer, "every offer has its own id")
    }

    func testAnAnswerToAnOlderOfferIsIgnored() {
        let h = Harness(test: self)
        h.backend.onOffer = { _, _, _ in } // no browser answers
        h.gateway.turnOn()
        waitFor(h, "waiting") { $0.state == .waitingForPairing }
        h.backend.push(.pair(pairingId: "gp_pairing01", attempt: "new", browserName: "Chrome", browserIP: "192.168.1.20", expiresAt: nil))
        waitFor(h, "pairing") { $0.state == .pairing }
        let offered = expectation(description: "offered")
        DispatchQueue.global().async {
            for _ in 0..<300 {
                if h.backend.sync({ !h.backend.offers.isEmpty }) { return offered.fulfill() }
                usleep(10_000)
            }
        }
        wait(for: [offered], timeout: 5)
        h.backend.push(.answer(pairingId: "gp_pairing01", sdp: "v=0\r\na=fingerprint:\(browserFP)\r\n", offerId: "offer_from_before_0001"))
        h.backend.push(.answer(pairingId: "gp_other", sdp: "v=0", offerId: h.backend.sync { h.backend.offers[0].offerId }))
        usleep(300_000)
        XCTAssertEqual(h.transport.peers.last?.answers.count, 0)
    }

    func testTurningOffStopsTheGatewayOnTheServer() {
        let h = Harness(test: self)
        connect(h)
        h.gateway.turnOff()
        waitFor(h, "stopped") { $0.state == .stopped }
        XCTAssertEqual(h.backend.sync { h.backend.stops }, ["gw_test1"])
        XCTAssertTrue(h.snapshots.states.contains(.shuttingDown))
    }

    func testEndedPairingsDiscardPartialFiles() throws {
        let h = Harness(test: self)
        h.stallBrowserAfterBinaries = 20 // the browser stops after 20 of the file's 64 chunks
        connect(h)
        let started = expectation(description: "offered")
        var tid = ""
        h.browser?.sendFile(WaveMemorySource(pdfBytes(3_000_000)), name: "big.pdf") { result in
            if case .success(let id) = result { tid = id }
            started.fulfill()
        }
        wait(for: [started], timeout: 5)
        waitFor(h, "receiving") { $0.transfers.contains { $0.tid == tid && $0.bytes > 0 } }
        h.backend.push(.ended(pairingId: "gp_pairing01", reason: "browser_gone"))
        waitFor(h, "discarded") { $0.transfers.contains { $0.tid == tid && $0.state == .failed } }
        XCTAssertTrue(h.inbox.files().isEmpty, "no half file is kept")
        XCTAssertEqual(h.inbox.usedBytes(), 0)
        XCTAssertEqual(h.snapshots.last?.state, .waitingForPairing)
        XCTAssertEqual(h.snapshots.last?.lastEnded, "browser_gone")
    }
}
