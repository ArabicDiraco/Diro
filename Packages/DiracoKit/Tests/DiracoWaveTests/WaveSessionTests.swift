import Foundation
import XCTest
@testable import DiracoWave

/// One end of an in-memory, ordered, reliable channel (what the WebRTC data channel gives the app).
/// Test knobs: hold messages (and release them in order), flip bytes of a binary message, or cut the link.
final class MemoryChannel: WaveChannel {
    weak var peer: WaveSession?
    private let lock = NSLock()
    private var closed = false
    private var holding = false
    private var held: [Either] = []
    private var binarySent = 0
    private var cutAfterBinary: Int?
    private var cut = false
    var tamperBinary: ((Int, Data) -> Data)?
    /// Starts holding right after delivering the first text message that matches.
    var holdAfterText: ((String) -> Bool)?

    private enum Either { case text(String), binary(Data) }

    func sendText(_ text: String) { deliver(.text(text)) }

    func sendBinary(_ data: Data) {
        lock.lock()
        binarySent += 1
        let n = binarySent
        if let limit = cutAfterBinary, n > limit { cut = true }
        let tamper = tamperBinary
        lock.unlock()
        deliver(.binary(tamper?(n, data) ?? data))
    }

    private func deliver(_ message: Either) {
        lock.lock()
        if closed || cut { lock.unlock(); return }
        if holding {
            held.append(message)
            lock.unlock()
            return
        }
        if case .text(let t) = message, let match = holdAfterText, match(t) {
            holdAfterText = nil
            holding = true
        }
        lock.unlock()
        switch message {
        case .text(let t): peer?.receiveText(t)
        case .binary(let d): peer?.receiveBinary(d)
        }
    }

    func close() {
        lock.lock()
        let wasClosed = closed
        closed = true
        let isCut = cut
        lock.unlock()
        // Closing one end closes the other, unless the link is already gone.
        if !wasClosed && !isCut { peer?.channelClosed() }
    }

    var bufferedAmount: UInt64 { 0 }

    func hold() { lock.lock(); holding = true; lock.unlock() }

    func release() {
        lock.lock()
        holding = false
        let messages = held
        held = []
        lock.unlock()
        for m in messages { deliver(m) }
    }

    /// Everything after the `n`th binary message is lost, as when the network drops.
    func cut(afterBinary n: Int) { lock.lock(); cutAfterBinary = n; lock.unlock() }
}

/// Records events from a session's queue and fulfils expectations when a matching event arrives.
final class EventLog {
    private let lock = NSLock()
    private(set) var events: [WaveEvent] = []
    private var waiters: [(match: (WaveEvent) -> Bool, expectation: XCTestExpectation)] = []

    func add(_ event: WaveEvent) {
        lock.lock()
        events.append(event)
        var fulfilled: [XCTestExpectation] = []
        waiters.removeAll { waiter in
            guard waiter.match(event) else { return false }
            fulfilled.append(waiter.expectation)
            return true
        }
        lock.unlock()
        fulfilled.forEach { $0.fulfill() }
    }

    func expect(_ test: XCTestCase, _ description: String, _ match: @escaping (WaveEvent) -> Bool) -> XCTestExpectation {
        let expectation = test.expectation(description: description)
        lock.lock()
        if events.contains(where: match) {
            lock.unlock()
            expectation.fulfill()
        } else {
            waiters.append((match, expectation))
            lock.unlock()
        }
        return expectation
    }

    var snapshot: [WaveEvent] { lock.lock(); defer { lock.unlock() }; return events }

    var ready: (sas: String, channelBinding: String, peerName: String)? {
        for case let .ready(sas, cb, name) in snapshot { return (sas, cb, name) }
        return nil
    }

    var closed: (reason: String, security: Bool, byPeer: Bool)? {
        for case let .closed(reason, security, byPeer) in snapshot { return (reason, security, byPeer) }
        return nil
    }

    func transfers(_ tid: String) -> [WaveTransferInfo] {
        snapshot.compactMap { if case .transfer(let t) = $0, t.tid == tid { return t } else { return nil } }
    }

    func last(_ tid: String) -> WaveTransferInfo? { transfers(tid).last }
}

final class SinkRecorder {
    private let lock = NSLock()
    private var sinks: [String: WaveMemorySink] = [:]
    var factory: WaveSinkFactory {
        { [self] meta in
            let sink = WaveMemorySink()
            lock.lock(); sinks[meta.tid] = sink; lock.unlock()
            return sink
        }
    }
    func sink(_ tid: String) -> WaveMemorySink? { lock.lock(); defer { lock.unlock() }; return sinks[tid] }
}

private let gatewayFP = "sha-256 3A:91:0C:5E:77:12:AB:CD:EF:01:23:45:67:89:9A:BC:DE:F0:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE"
private let browserFP = "sha-256 C4:08:1D:2F:3E:4A:5B:6C:7D:8E:9F:A0:B1:C2:D3:E4:F5:06:17:28:39:4A:5B:6C:7D:8E:9F:A0:B1:C2:D3:E4"

/// A gateway and a browser session joined by memory channels.
final class SessionPair {
    let gateway: WaveSession
    let browser: WaveSession
    let gatewayLog = EventLog()
    let browserLog = EventLog()
    /// What the gateway sends travels over `toBrowser`, and the other way round.
    let toBrowser = MemoryChannel()
    let toGateway = MemoryChannel()
    let gatewaySinks = SinkRecorder()
    let browserSinks = SinkRecorder()

    init(pairingId: String = "gp_sessiontest01", browserPairingId: String? = nil,
         gatewayStore: WaveTransferStore = WaveTransferStore(), browserStore: WaveTransferStore = WaveTransferStore(),
         gatewayQueue: DispatchQueue? = nil, browserQueue: DispatchQueue? = nil,
         gatewaySeesBrowserFP: String = browserFP, configure: (inout WaveSession.Options) -> Void = { _ in }) {
        var g = WaveSession.Options(role: .gateway, pairingId: pairingId, deviceName: "Sara’s iPhone",
                                    localFingerprint: gatewayFP, remoteFingerprint: gatewaySeesBrowserFP)
        var b = WaveSession.Options(role: .browser, pairingId: browserPairingId ?? pairingId, deviceName: "Chrome on Mac",
                                    localFingerprint: browserFP, remoteFingerprint: gatewayFP)
        configure(&g)
        configure(&b)
        let gatewayLog = self.gatewayLog
        let browserLog = self.browserLog
        gateway = WaveSession(options: g, channel: toBrowser, store: gatewayStore, sinkFactory: gatewaySinks.factory,
                              queue: gatewayQueue) { gatewayLog.add($0) }
        browser = WaveSession(options: b, channel: toGateway, store: browserStore, sinkFactory: browserSinks.factory,
                              queue: browserQueue) { browserLog.add($0) }
        toBrowser.peer = browser
        toGateway.peer = gateway
    }

    func start() {
        gateway.start()
        browser.start()
    }
}

func isReady(_ e: WaveEvent) -> Bool { if case .ready = e { return true } else { return false } }

func isClosed(_ e: WaveEvent) -> Bool { if case .closed = e { return true } else { return false } }

func transfer(_ tid: @escaping () -> String?, _ state: WaveTransferState) -> (WaveEvent) -> Bool {
    { e in
        guard case .transfer(let t) = e, t.tid == tid() else { return false }
        return t.state == state
    }
}

/// Bytes that pass the PDF check: "%PDF-" then random data.
func pdfBytes(_ count: Int) -> Data { Data("%PDF-1.7\n".utf8) + WaveEncoding.randomBytes(max(0, count - 9)) }

final class Box<T> {
    private let lock = NSLock()
    private var stored: T?
    var value: T? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

final class WaveSessionTests: XCTestCase {
    private func ready(_ pair: SessionPair) {
        let g = pair.gatewayLog.expect(self, "gateway ready", isReady)
        let b = pair.browserLog.expect(self, "browser ready", isReady)
        pair.start()
        wait(for: [g, b], timeout: 10)
    }

    private func send(_ session: WaveSession, _ data: Data, name: String) -> String {
        let tid = Box<String>()
        let done = expectation(description: "offered \(name)")
        session.sendFile(WaveMemorySource(data), name: name) { result in
            if case .success(let id) = result { tid.value = id }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return tid.value ?? ""
    }

    func testHandshakeGivesBothSidesTheSameCodeAndBinding() {
        let pair = SessionPair()
        ready(pair)
        let g = pair.gatewayLog.ready
        let b = pair.browserLog.ready
        XCTAssertEqual(g?.sas, b?.sas)
        XCTAssertEqual(g?.sas.count, 6)
        XCTAssertEqual(g?.channelBinding, b?.channelBinding)
        XCTAssertEqual(g?.channelBinding.count, 43)
        XCTAssertEqual(g?.peerName, "Chrome on Mac")
        XCTAssertEqual(b?.peerName, "Sara’s iPhone")
        XCTAssertNil(pair.gatewayLog.closed)
    }

    func testFilesTravelBothWaysAndAreVerified() throws {
        let pair = SessionPair()
        ready(pair)

        let statement = pdfBytes(300_000)
        let up = send(pair.browser, statement, name: "Statement December.pdf")
        let upDone = [pair.gatewayLog.expect(self, "gateway verified", transfer({ up }, .done)),
                      pair.browserLog.expect(self, "browser confirmed", transfer({ up }, .done))]
        wait(for: upDone, timeout: 10)
        XCTAssertEqual(pair.gatewaySinks.sink(up)?.data, statement)
        XCTAssertEqual(pair.gatewaySinks.sink(up)?.finished, true)
        let received = try XCTUnwrap(pair.gatewayLog.last(up))
        XCTAssertEqual(received.direction, .incoming)
        XCTAssertEqual(received.name, "Statement December.pdf")
        XCTAssertEqual(received.sha256, WaveEncoding.hex(WaveCrypto.sha256(statement)))
        XCTAssertEqual(received.bytes, Int64(statement.count))
        XCTAssertNotNil(received.throughput)
        XCTAssertEqual(pair.browserLog.last(up)?.bytes, Int64(statement.count))

        let csv = Data("date,description,amount\n2026-12-01,Salary,4200.00\n".utf8)
        let down = send(pair.gateway, csv, name: "transactions.csv")
        let downDone = [pair.browserLog.expect(self, "browser verified", transfer({ down }, .done)),
                        pair.gatewayLog.expect(self, "gateway confirmed", transfer({ down }, .done))]
        wait(for: downDone, timeout: 10)
        XCTAssertEqual(pair.browserSinks.sink(down)?.data, csv)
        XCTAssertNil(pair.gatewayLog.closed)
        XCTAssertNil(pair.browserLog.closed)
    }

    func testExactChunkMultiplesAndTinyFiles() {
        let pair = SessionPair()
        ready(pair)
        for size in [WaveProtocol.Limits.chunkBytes, 2 * WaveProtocol.Limits.chunkBytes, 9, WaveProtocol.Limits.chunkBytes + 1] {
            let data = pdfBytes(size)
            let tid = send(pair.browser, data, name: "file-\(size).pdf")
            wait(for: [pair.gatewayLog.expect(self, "received \(size)", transfer({ tid }, .done))], timeout: 10)
            XCTAssertEqual(pair.gatewaySinks.sink(tid)?.data, data)
        }
    }

    func testTheSameFileTwiceIsRejectedAsDuplicate() {
        let pair = SessionPair()
        ready(pair)
        let data = pdfBytes(10_000)
        let first = send(pair.browser, data, name: "receipt.pdf")
        wait(for: [pair.browserLog.expect(self, "first done", transfer({ first }, .done))], timeout: 10)
        let second = send(pair.browser, data, name: "receipt copy.pdf")
        wait(for: [pair.browserLog.expect(self, "second rejected", transfer({ second }, .rejected))], timeout: 10)
        XCTAssertEqual(pair.browserLog.last(second)?.reason, "duplicate")
        XCTAssertNil(pair.browserLog.closed)
    }

    func testFilesThatBreakThePolicyAreNeverOffered() {
        let pair = SessionPair()
        ready(pair)
        func attempt(_ data: Data, _ name: String) -> WaveSendError? {
            let error = Box<WaveSendError>()
            let done = expectation(description: name)
            pair.browser.sendFile(WaveMemorySource(data), name: name) { result in
                if case .failure(let e) = result { error.value = e }
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
            return error.value
        }
        XCTAssertEqual(attempt(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), "renamed.pdf"), .type)
        XCTAssertEqual(attempt(pdfBytes(100), "tool.exe"), .type)
        XCTAssertEqual(attempt(Data(), "empty.pdf"), .empty)
        XCTAssertEqual(attempt(Data("%PDF-".utf8) + Data(count: WaveProtocol.Limits.maxFileBytes), "huge.pdf"), .tooLarge)
    }

    func testADifferentFingerprintIsAKeyMismatch() {
        // As if someone in the middle had swapped the browser's DTLS certificate.
        let pair = SessionPair(gatewaySeesBrowserFP: "sha-256 00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF")
        let g = pair.gatewayLog.expect(self, "gateway closed", isClosed)
        let b = pair.browserLog.expect(self, "browser closed", isClosed)
        pair.start()
        wait(for: [g, b], timeout: 10)
        XCTAssertNil(pair.gatewayLog.ready)
        XCTAssertNil(pair.browserLog.ready)
        XCTAssertEqual(pair.gatewayLog.closed?.reason, "key_mismatch")
        XCTAssertEqual(pair.gatewayLog.closed?.security, true)
        XCTAssertEqual(pair.browserLog.closed?.reason, "key_mismatch")
        XCTAssertEqual(pair.browserLog.closed?.security, true)
    }

    func testAnotherPairingIsAWrongSession() {
        let pair = SessionPair(pairingId: "gp_sessiontest01", browserPairingId: "gp_sessiontest02")
        let g = pair.gatewayLog.expect(self, "gateway closed", isClosed)
        pair.start()
        wait(for: [g], timeout: 10)
        XCTAssertEqual(pair.gatewayLog.closed?.reason, "wrong_session")
        XCTAssertEqual(pair.gatewayLog.closed?.security, true)
    }

    func testATamperedChunkClosesTheSessionAsBadMac() {
        let pair = SessionPair()
        ready(pair)
        pair.toGateway.tamperBinary = { n, data in
            guard n == 3 else { return data }
            var copy = data
            copy[WaveFrames.headerBytes + 10] ^= 0xFF
            return copy
        }
        let tid = send(pair.browser, pdfBytes(500_000), name: "statement.pdf")
        wait(for: [pair.gatewayLog.expect(self, "gateway closed", isClosed),
                   pair.browserLog.expect(self, "browser closed", isClosed)], timeout: 10)
        XCTAssertEqual(pair.gatewayLog.closed?.reason, "bad_mac")
        XCTAssertEqual(pair.gatewayLog.closed?.security, true)
        XCTAssertEqual(pair.browserLog.closed?.reason, "channel_closed")
        XCTAssertEqual(pair.browserLog.last(tid)?.state, .interrupted)
        XCTAssertNotEqual(pair.gatewayLog.last(tid)?.state, .done)
    }

    func testCancellingAnOfferedFileFreesTheSlotForTheNext() {
        let pair = SessionPair { $0.maxParallelSends = 1 }
        ready(pair)
        // The gateway's answers wait, so the browser cancels while the accept is on its way.
        pair.toBrowser.hold()
        let big = send(pair.browser, pdfBytes(2_000_000), name: "big.pdf")
        wait(for: [pair.gatewayLog.expect(self, "gateway accepted", transfer({ big }, .receiving))], timeout: 10)
        let small = send(pair.browser, Data("a,b\n1,2\n".utf8), name: "small.csv")
        pair.browser.cancel(big)
        wait(for: [pair.gatewayLog.expect(self, "gateway saw the cancel", transfer({ big }, .cancelled))], timeout: 10)
        XCTAssertEqual(pair.gatewaySinks.sink(big)?.discarded, true)
        pair.toBrowser.release()
        wait(for: [pair.browserLog.expect(self, "small done", transfer({ small }, .done)),
                   pair.gatewayLog.expect(self, "small received", transfer({ small }, .done))], timeout: 10)
        XCTAssertEqual(pair.browserLog.last(big)?.state, .cancelled)
        XCTAssertNil(pair.browserLog.closed, "a late accept for a cancelled file must not end the session")
        XCTAssertNil(pair.gatewayLog.closed)
    }

    func testTheReceiverCanCancel() {
        let pair = SessionPair()
        ready(pair)
        // Once the gateway has accepted, its acknowledgements wait, so the sender stalls at its window.
        pair.toBrowser.holdAfterText = { $0.contains(#""type":"transfer.accept""#) }
        let tid = send(pair.browser, pdfBytes(6_000_000), name: "large.pdf")
        wait(for: [pair.gatewayLog.expect(self, "receiving", { e in
            guard case .transfer(let t) = e, t.tid == tid else { return false }
            return t.state == .receiving && t.bytes > 0
        })], timeout: 10)
        pair.gateway.cancel(tid)
        pair.toBrowser.release()
        wait(for: [pair.browserLog.expect(self, "sender saw the cancel", transfer({ tid }, .cancelled))], timeout: 10)
        XCTAssertEqual(pair.gatewaySinks.sink(tid)?.discarded, true)
        XCTAssertNil(pair.browserLog.closed)
        XCTAssertNil(pair.gatewayLog.closed)
    }

    func testAnInterruptedTransferResumesWhereItStopped() throws {
        let gatewayStore = WaveTransferStore()
        let browserStore = WaveTransferStore()
        let gatewayQueue = DispatchQueue(label: "test.gateway")
        let browserQueue = DispatchQueue(label: "test.browser")
        let first = SessionPair(gatewayStore: gatewayStore, browserStore: browserStore,
                                gatewayQueue: gatewayQueue, browserQueue: browserQueue)
        ready(first)
        let data = pdfBytes(3_000_000)
        first.toGateway.cut(afterBinary: 20) // the Wi-Fi drops after 20 chunks
        let tid = send(first.browser, data, name: "annual statement.pdf")
        wait(for: [first.gatewayLog.expect(self, "some bytes arrived", { e in
            guard case .transfer(let t) = e, t.tid == tid else { return false }
            return t.bytes >= Int64(16 * WaveProtocol.Limits.chunkBytes)
        })], timeout: 10)
        // The data channel reports the loss on both sides.
        first.gateway.channelClosed()
        first.browser.channelClosed()
        wait(for: [first.gatewayLog.expect(self, "gateway interrupted", transfer({ tid }, .interrupted)),
                   first.browserLog.expect(self, "browser interrupted", transfer({ tid }, .interrupted))], timeout: 10)
        let partial = try XCTUnwrap(first.gatewayLog.last(tid)?.bytes)
        let chunk = Int64(WaveProtocol.Limits.chunkBytes)
        XCTAssertEqual(partial % chunk, 0)
        XCTAssertGreaterThanOrEqual(partial, 16 * chunk)
        XCTAssertLessThanOrEqual(partial, 20 * chunk)

        // Reconnect: new keys, same transfer stores.
        let second = SessionPair(gatewayStore: gatewayStore, browserStore: browserStore,
                                 gatewayQueue: gatewayQueue, browserQueue: browserQueue)
        let done = [second.gatewayLog.expect(self, "gateway verified", transfer({ tid }, .done)),
                    second.browserLog.expect(self, "browser confirmed", transfer({ tid }, .done))]
        second.start()
        wait(for: done, timeout: 20)
        XCTAssertEqual(first.gatewaySinks.sink(tid)?.data, data, "the first part and the resumed part make the whole file")
        let accepted = second.gatewayLog.transfers(tid).first
        XCTAssertEqual(accepted?.state, .receiving)
        XCTAssertEqual(accepted?.bytes, partial, "resumed from the bytes already received")
    }

    func testEndingIsSeenByThePeer() {
        let pair = SessionPair()
        ready(pair)
        let b = pair.browserLog.expect(self, "browser closed", isClosed)
        pair.gateway.end(reason: "user")
        wait(for: [b], timeout: 10)
        XCTAssertEqual(pair.browserLog.closed?.reason, "user")
        XCTAssertEqual(pair.browserLog.closed?.byPeer, true)
        XCTAssertEqual(pair.browserLog.closed?.security, false)
        XCTAssertEqual(pair.gatewayLog.closed?.reason, "user")
        XCTAssertEqual(pair.gatewayLog.closed?.byPeer, false)
    }

    func testStatusPingsAndRoundTrips() {
        let pair = SessionPair { $0.pingIntervalMs = 50 }
        ready(pair)
        let status = pair.browserLog.expect(self, "status", { e in if case .status = e { return true } else { return false } })
        pair.gateway.sendStatus(["internet": true, "bank": false, "localNetwork": true, "note": .string(String(repeating: "x", count: 300)),
                                 "nested": ["a": 1]])
        let rtt = pair.browserLog.expect(self, "rtt", { e in if case .rtt = e { return true } else { return false } })
        wait(for: [status, rtt], timeout: 10)
        for case let .status(s) in pair.browserLog.snapshot {
            XCTAssertEqual(s, ["internet": true, "bank": false, "localNetwork": true], "long strings and objects are dropped")
        }
    }

    func testSilenceEndsTheSession() {
        let pair = SessionPair {
            $0.pingIntervalMs = 40
            $0.timeoutMs = 300
        }
        ready(pair)
        let closed = pair.browserLog.expect(self, "browser timed out", isClosed)
        pair.toBrowser.hold() // nothing from the iPhone reaches the browser any more
        wait(for: [closed], timeout: 10)
        XCTAssertEqual(pair.browserLog.closed?.reason, "timeout")
        XCTAssertEqual(pair.browserLog.closed?.security, false)
    }

    func testAHandshakeThatNeverFinishesTimesOut() {
        var options = WaveSession.Options(role: .gateway, pairingId: "gp_sessiontest01", deviceName: "iPhone",
                                          localFingerprint: gatewayFP, remoteFingerprint: browserFP)
        options.handshakeTimeoutMs = 200
        let log = EventLog()
        let channel = MemoryChannel()
        let session = WaveSession(options: options, channel: channel, sinkFactory: { _ in WaveMemorySink() }) { log.add($0) }
        let closed = log.expect(self, "closed", isClosed)
        session.start()
        wait(for: [closed], timeout: 5)
        XCTAssertEqual(log.closed?.reason, "handshake_timeout")
    }

    func testGarbageFromThePeerEndsTheSession() {
        let pair = SessionPair()
        ready(pair)
        let closed = pair.gatewayLog.expect(self, "gateway closed", isClosed)
        pair.gateway.receiveText("not.a message")
        wait(for: [closed], timeout: 5)
        XCTAssertEqual(pair.gatewayLog.closed?.reason, "bad_mac")
    }
}
