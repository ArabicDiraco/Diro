#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// An ordered, reliable message channel: the WebRTC data channel "dwp/1" in the app, an in-memory pair in tests.
public protocol WaveChannel: AnyObject {
    func sendText(_ text: String)
    func sendBinary(_ data: Data)
    func close()
    /// Bytes queued in the channel and not yet sent.
    var bufferedAmount: UInt64 { get }
}

public enum WaveRole: String, Sendable { case gateway, browser }

public enum WaveEvent {
    /// Both ends hold the same keys. Show `sas` on screen and report `channelBinding` to Diraco Pay.
    case ready(sas: String, channelBinding: String, peerName: String)
    case status([String: WaveJSON])
    case transfer(WaveTransferInfo)
    case rtt(Int64)
    /// `security` is true for reasons that point at an attack (wrong keys, a forged or replayed message).
    case closed(reason: String, security: Bool, byPeer: Bool)
}

public enum WaveSendError: String, Error {
    case type, empty, tooLarge = "too_large", readError = "read_error"
}

/// One DWP/1 connection between the iPhone gateway and a browser. The same rules as the website's
/// `src/lib/wave/session.ts`, which plays the browser side:
///
/// both send "hello" (unauthenticated, seq 0) → both derive keys from ECDH + the transcript (hellos and DTLS
/// fingerprints) → both send "confirm" (first authenticated message) → `.ready` with the six-digit code and the
/// channel binding Diraco Pay compares → files.
///
/// Everything runs on one serial queue, in the order the channel delivered it. Events are reported on that queue.
public final class WaveSession {
    public struct Options {
        public var role: WaveRole
        public var pairingId: String
        public var deviceName: String
        /// This side's DTLS fingerprint (from its local SDP), "sha-256 AB:CD:…".
        public var localFingerprint: String
        /// The other side's DTLS fingerprint (from the remote SDP).
        public var remoteFingerprint: String
        public var pingIntervalMs: Int64 = WaveProtocol.Limits.pingIntervalMs
        public var timeoutMs: Int64 = WaveProtocol.Limits.timeoutMs
        public var handshakeTimeoutMs: Int64 = 10_000
        /// At most this many files are sent at the same time.
        public var maxParallelSends = 2

        public init(role: WaveRole, pairingId: String, deviceName: String, localFingerprint: String, remoteFingerprint: String) {
            self.role = role
            self.pairingId = pairingId
            self.deviceName = deviceName
            self.localFingerprint = localFingerprint
            self.remoteFingerprint = remoteFingerprint
        }
    }

    /// Reasons that point at an attack; Diraco Pay counts them as failed attempts. Malformed messages from a peer
    /// that holds the keys are a bug, not an attack, and are not counted.
    public static let securityReasons: Set<String> = ["key_mismatch", "bad_mac", "replay", "wrong_session"]

    public static func systemNow() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }

    private enum Phase { case new, hello, confirming, open, closed }

    public let store: WaveTransferStore
    public let queue: DispatchQueue
    private let options: Options
    private let channel: WaveChannel
    private let sinkFactory: WaveSinkFactory
    private let onEvent: (WaveEvent) -> Void
    private let now: () -> Int64
    private var ephemeral: WaveCrypto.EphemeralKey?
    private let nonce: String
    private var phase: Phase = .new
    private var sendDir: WaveDirection?
    private var recvDir: WaveDirection?
    private var confirmKey: Data?
    private var confirmSent = false
    private var peerConfirmed = false
    private var peerName = ""
    private var lastReceivedAt: Int64 = 0
    private var pingTimer: DispatchSourceTimer?
    private var handshakeTimer: DispatchSourceTimer?
    private var pingCount: Int64 = 0
    private var pingSent: [(n: Int64, at: Int64)] = []
    /// Transfers waiting for acknowledgements or buffer space, with a check already scheduled.
    private var pumpsScheduled = Set<String>()

    public init(options: Options, channel: WaveChannel, store: WaveTransferStore = WaveTransferStore(),
                sinkFactory: @escaping WaveSinkFactory, queue: DispatchQueue? = nil,
                ephemeral: WaveCrypto.EphemeralKey? = nil, nonce: String? = nil,
                now: @escaping () -> Int64 = WaveSession.systemNow, onEvent: @escaping (WaveEvent) -> Void) {
        self.options = options
        self.channel = channel
        self.store = store
        self.sinkFactory = sinkFactory
        self.queue = queue ?? DispatchQueue(label: "com.diraco.wave.session")
        self.ephemeral = ephemeral
        self.nonce = nonce ?? WaveEncoding.randomID()
        self.now = now
        self.onEvent = onEvent
    }

    deinit {
        pingTimer?.cancel()
        handshakeTimer?.cancel()
    }

    // MARK: API (any thread)

    /// Sends this side's hello. Call once the channel is open.
    public func start() { queue.async { self.startIfNeeded() } }

    /// Feed every text message from the channel here, in order.
    public func receiveText(_ text: String) { queue.async { self.process { try self.handleText(text) } } }

    /// Feed every binary message from the channel here, in order.
    public func receiveBinary(_ data: Data) { queue.async { self.process { try self.handleBinary(data) } } }

    /// Call when the channel's buffered amount drops.
    public func notifyBufferLow() {
        queue.async {
            for t in self.store.orderedOutgoing where t.info.state == .sending { self.pump(t) }
        }
    }

    /// The channel closed underneath the session (network change, the other side went away).
    public func channelClosed() { queue.async { self.close("channel_closed", security: false, byPeer: false) } }

    public func end(reason: String = "ended") {
        queue.async {
            if self.phase == .open { try? self.sendMessage("session.end", ["reason": .string(reason)]) }
            self.close(reason, security: false, byPeer: false)
        }
    }

    public func sendStatus(_ status: [String: WaveJSON]) {
        queue.async { if self.phase == .open { try? self.sendMessage("status", status) } }
    }

    /// Checks the file, then hashes it in the background, offers it and sends it once the other side accepts.
    /// `completion` (on the session queue) gets the transfer id, or why the file can't be sent.
    public func sendFile(_ source: WaveByteSource, name rawName: String, completion: ((Result<String, WaveSendError>) -> Void)? = nil) {
        queue.async {
            guard let name = WaveFilePolicy.sanitizeFileName(rawName), let kind = WaveFilePolicy.kind(forName: name) else {
                completion?(.failure(.type)); return
            }
            guard source.size > 0 else { completion?(.failure(.empty)); return }
            guard source.size <= Int64(WaveProtocol.Limits.maxFileBytes) else { completion?(.failure(.tooLarge)); return }
            guard let head = try? source.read(offset: 0, length: Int(min(4096, source.size))) else {
                completion?(.failure(.readError)); return
            }
            guard kind.matches(head: head) else { completion?(.failure(.type)); return }
            let tid = WaveEncoding.base64url(WaveEncoding.randomBytes(16))
            let info = WaveTransferInfo(tid: tid, direction: .outgoing, name: name, size: source.size, mime: kind.mime, sha256: "",
                                        bytes: 0, state: .hashing, startedAt: self.now())
            let outgoing = WaveOutgoing(info: info, source: source)
            self.store.addOutgoing(outgoing)
            self.emit(outgoing.info)
            completion?(.success(tid))
            DispatchQueue.global(qos: .utility).async {
                let digest = Self.hash(source)
                self.queue.async {
                    guard outgoing.info.state == .hashing else { return } // cancelled meanwhile
                    guard let digest else {
                        outgoing.info.state = .failed
                        outgoing.info.reason = "read_error"
                        self.emit(outgoing.info)
                        return
                    }
                    outgoing.info.sha256 = digest
                    outgoing.info.state = .queued
                    self.emit(outgoing.info)
                    self.offerQueued()
                }
            }
        }
    }

    public func cancel(_ tid: String) {
        queue.async {
            let incoming = self.store.incoming[tid]
            guard let info = self.store.outgoing[tid]?.info ?? incoming?.info, info.state.isActive else { return }
            self.update(tid) { $0.state = .cancelled; $0.finishedAt = self.now() }
            incoming?.sink.discard()
            if self.phase == .open { try? self.sendMessage("transfer.cancel", ["tid": .string(tid)]) }
            // A cancelled send frees a slot for the next file in the queue.
            if incoming == nil { self.offerQueued() }
        }
    }

    /// Reads the file in 1 MiB pieces; nil when it can't be read completely.
    static func hash(_ source: WaveByteSource) -> String? {
        var hasher = SHA256()
        var offset: Int64 = 0
        while offset < source.size {
            let length = Int(min(1024 * 1024, source.size - offset))
            guard let piece = try? source.read(offset: offset, length: length), piece.count == length else { return nil }
            hasher.update(data: piece)
            offset += Int64(length)
        }
        return WaveEncoding.hex(Data(hasher.finalize()))
    }

    // MARK: Internals (on `queue`)

    private func startIfNeeded() {
        guard phase == .new else { return }
        let key = ephemeral ?? WaveCrypto.EphemeralKey()
        ephemeral = key
        phase = .hello
        lastReceivedAt = now()
        handshakeTimer = makeTimer(afterMs: options.handshakeTimeoutMs) { [weak self] in
            self?.close("handshake_timeout", security: false, byPeer: false)
        }
        do {
            let hello = WaveHello(role: options.role.rawValue, epk: WaveEncoding.base64url(key.publicRaw), nonce: nonce,
                                  name: options.deviceName)
            channel.sendText(try WaveProtocol.sealHello(sid: options.pairingId, hello: hello, now: now()))
        } catch {
            close("error", security: false, byPeer: false)
        }
    }

    private func process(_ work: () throws -> Void) {
        guard phase != .closed else { return }
        startIfNeeded()
        do { try work() } catch { fail(error) }
    }

    private func fail(_ error: Error) {
        guard phase != .closed else { return }
        if let e = error as? WaveProtocolError {
            let reason = phase == .confirming && e.code == "bad_mac" ? "key_mismatch" : e.code
            close(reason, security: Self.securityReasons.contains(reason), byPeer: false)
        } else {
            close("error", security: false, byPeer: false)
        }
    }

    private func close(_ reason: String, security: Bool, byPeer: Bool) {
        guard phase != .closed else { return }
        phase = .closed
        pingTimer?.cancel()
        pingTimer = nil
        handshakeTimer?.cancel()
        handshakeTimer = nil
        for info in store.interruptAll() { onEvent(.transfer(info)) }
        channel.close()
        onEvent(.closed(reason: reason, security: security, byPeer: byPeer))
    }

    private func emit(_ info: WaveTransferInfo) { onEvent(.transfer(info)) }

    private func update(_ tid: String, _ change: (inout WaveTransferInfo) -> Void) {
        if let t = store.outgoing[tid] {
            change(&t.info)
            emit(t.info)
        } else if let t = store.incoming[tid] {
            change(&t.info)
            emit(t.info)
        }
    }

    private func makeTimer(afterMs: Int64, repeatingMs: Int64? = nil, _ handler: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        if let repeatingMs {
            timer.schedule(deadline: .now() + .milliseconds(Int(afterMs)), repeating: .milliseconds(Int(repeatingMs)))
        } else {
            timer.schedule(deadline: .now() + .milliseconds(Int(afterMs)))
        }
        timer.setEventHandler(handler: handler)
        timer.resume()
        return timer
    }

    /// Text and frames go out in sequence-number order: everything is sealed on this queue.
    private func sendMessage(_ type: String, _ body: [String: WaveJSON] = [:], corr: String = "") throws {
        guard let dir = sendDir else { throw WaveProtocolError("unexpected", "not ready") }
        guard phase != .closed else { return }
        channel.sendText(try WaveProtocol.seal(dir, sid: options.pairingId, type: type, body: body, corr: corr, now: now()))
    }

    private func handleText(_ text: String) throws {
        if phase == .hello {
            try handleHello(text)
            return
        }
        guard let recv = recvDir else { throw WaveProtocolError("unexpected") }
        let envelope = try WaveProtocol.open(recv, sid: options.pairingId, text: text, now: now())
        lastReceivedAt = now()
        if phase == .confirming {
            guard envelope.type == "confirm" else { throw WaveProtocolError("unexpected", "expected confirm") }
            peerConfirmed = true
            maybeReady()
            return
        }
        try handleMessage(envelope)
    }

    private func handleHello(_ text: String) throws {
        let peerRole = options.role == .gateway ? "browser" : "gateway"
        let hello = try WaveProtocol.openHello(sid: options.pairingId, text: text, expectedRole: peerRole, now: now())
        let peerKey = try WaveCrypto.decodePublicKey(hello.epk)
        guard let key = ephemeral else { throw WaveProtocolError("unexpected") }
        let own = WaveCrypto.HelloSide(epk: WaveEncoding.base64url(key.publicRaw), nonce: nonce, fp: options.localFingerprint)
        let peer = WaveCrypto.HelloSide(epk: hello.epk, nonce: hello.nonce, fp: options.remoteFingerprint)
        let (gw, br) = options.role == .gateway ? (own, peer) : (peer, own)
        let shared = try WaveCrypto.ecdh(key, peerPublicRaw: peerKey)
        let keys = WaveCrypto.deriveSessionKeys(shared: shared,
                                                transcript: try WaveCrypto.transcriptHash(pairingId: options.pairingId, gateway: gw, browser: br))
        let (sendKey, recvKey) = options.role == .gateway
            ? (keys.gatewayToBrowser, keys.browserToGateway) : (keys.browserToGateway, keys.gatewayToBrowser)
        sendDir = WaveDirection(rawKey: sendKey)
        recvDir = WaveDirection(rawKey: recvKey)
        confirmKey = keys.confirm
        peerName = hello.name
        phase = .confirming
        lastReceivedAt = now()
        try sendMessage("confirm")
        confirmSent = true
        maybeReady()
    }

    private func maybeReady() {
        guard phase == .confirming, confirmSent, peerConfirmed, let confirmKey else { return }
        phase = .open
        handshakeTimer?.cancel()
        handshakeTimer = nil
        onEvent(.ready(sas: WaveCrypto.shortAuthString(confirmKey: confirmKey),
                       channelBinding: WaveCrypto.channelBinding(confirmKey: confirmKey), peerName: peerName))
        guard phase == .open else { return } // the event handler may have ended the session
        pingTimer = makeTimer(afterMs: options.pingIntervalMs, repeatingMs: options.pingIntervalMs) { [weak self] in self?.tick() }
        // Files interrupted by an earlier connection resume first.
        for t in store.orderedOutgoing where t.info.state == .interrupted { t.info.state = .queued }
        offerQueued()
    }

    private func tick() {
        guard phase == .open else { return }
        if now() - lastReceivedAt > options.timeoutMs {
            close("timeout", security: false, byPeer: false)
            return
        }
        pingCount += 1
        pingSent.append((pingCount, now()))
        if pingSent.count > 8 { pingSent.removeFirst() }
        try? sendMessage("ping", ["n": .int(pingCount)])
    }

    private func handleMessage(_ e: WaveEnvelope) throws {
        let b = e.body
        switch e.type {
        case "ping":
            guard let n = b["n"]?.int else { throw WaveProtocolError("malformed") }
            try sendMessage("pong", ["n": .int(n)], corr: e.id)
        case "pong":
            if let n = b["n"]?.int, let i = pingSent.firstIndex(where: { $0.n == n }) {
                let sentAt = pingSent[i].at
                pingSent.remove(at: i)
                onEvent(.rtt(now() - sentAt))
            }
        case "status":
            var status: [String: WaveJSON] = [:]
            for (k, v) in b {
                switch v {
                case .bool, .int: status[k] = v
                case .string(let s) where s.utf16.count <= 200: status[k] = v
                default: break
                }
            }
            onEvent(.status(status))
        case "session.end":
            let reason = b["reason"]?.string.map { String($0.prefix(40)) } ?? "ended"
            close(reason, security: false, byPeer: true)
        case "error":
            return
        case "confirm", "hello":
            throw WaveProtocolError("unexpected")
        case "transfer.offer":
            try onOffer(b)
        case "transfer.accept":
            try onAccept(b)
        case "transfer.reject", "transfer.failed", "transfer.cancel":
            guard let tid = b["tid"]?.string else { return }
            let incoming = store.incoming[tid]
            guard let info = store.outgoing[tid]?.info ?? incoming?.info, info.state.isActive else { return }
            let state: WaveTransferState = e.type == "transfer.reject" ? .rejected : e.type == "transfer.failed" ? .failed : .cancelled
            incoming?.sink.discard()
            update(tid) {
                $0.state = state
                $0.reason = b["reason"]?.string.map { String($0.prefix(40)) }
                $0.finishedAt = now()
            }
            offerQueued()
        case "transfer.ack":
            guard let tid = b["tid"]?.string, let t = store.outgoing[tid], let bytes = b["bytes"]?.int,
                  bytes >= t.info.bytes, bytes <= t.offset else { throw WaveProtocolError("malformed", "ack") }
            t.info.bytes = bytes
            emit(t.info)
            pump(t)
        case "transfer.end":
            try onEnd(b)
        case "transfer.verified":
            guard let tid = b["tid"]?.string, let t = store.outgoing[tid] else { throw WaveProtocolError("unexpected", "verified") }
            if !t.info.state.isActive { return } // cancelled here while the receiver was verifying
            guard t.info.state == .verifying else { throw WaveProtocolError("unexpected", "verified") }
            let ok = b["sha256"]?.string == t.info.sha256
            t.info.state = ok ? .done : .failed
            t.info.reason = ok ? nil : "integrity"
            if ok { t.info.bytes = t.info.size }
            finish(&t.info)
            emit(t.info)
            offerQueued()
        default:
            return
        }
    }

    private func finish(_ info: inout WaveTransferInfo) {
        let finishedAt = now()
        info.finishedAt = finishedAt
        let seconds = max(0.001, Double(finishedAt - info.startedAt) / 1000)
        info.throughput = Int64((Double(info.size) / seconds).rounded())
    }

    private func offerQueued() {
        guard phase == .open else { return }
        let running = store.orderedOutgoing.filter { [.offered, .sending, .verifying].contains($0.info.state) }.count
        var slots = options.maxParallelSends - running
        for t in store.orderedOutgoing {
            if slots <= 0 { break }
            guard t.info.state == .queued else { continue }
            t.info.state = .offered
            slots -= 1
            emit(t.info)
            try? sendMessage("transfer.offer", [
                "tid": .string(t.info.tid), "name": .string(t.info.name), "size": .int(t.info.size), "mime": .string(t.info.mime),
                "sha256": .string(t.info.sha256), "chunk": .int(Int64(WaveProtocol.Limits.chunkBytes)),
            ])
        }
    }

    private func onOffer(_ b: [String: WaveJSON]) throws {
        guard let tid = b["tid"]?.string, let name = b["name"]?.string, let size = b["size"]?.int, let mime = b["mime"]?.string,
              let sha256 = b["sha256"]?.string, sha256.utf8.count == 64, WaveEncoding.fromHex(sha256) != nil,
              b["chunk"]?.int == Int64(WaveProtocol.Limits.chunkBytes) else {
            throw WaveProtocolError("malformed", "offer")
        }
        guard WaveEncoding.fromBase64url(tid)?.count == 16 else { throw WaveProtocolError("malformed", "tid") }

        if let existing = store.incoming[tid] {
            // Resume after a reconnect: same file, continue where the data stops.
            guard existing.info.state == .interrupted, existing.info.sha256 == sha256, existing.info.size == size else {
                try sendMessage("transfer.reject", ["tid": .string(tid), "reason": "declined"])
                return
            }
            existing.info.state = .receiving
            emit(existing.info)
            try sendMessage("transfer.accept", ["tid": .string(tid), "have": .int(existing.info.bytes)])
            return
        }
        if store.receivedHashes.contains(sha256) {
            try sendMessage("transfer.reject", ["tid": .string(tid), "reason": "duplicate"])
            return
        }
        let check = WaveFilePolicy.checkOffer(name: name, size: size, mime: mime, quotaLeft: store.quotaLeft())
        guard check.ok, let cleanName = check.name else {
            try sendMessage("transfer.reject", ["tid": .string(tid), "reason": .string(check.problem?.rawValue ?? "declined")])
            return
        }
        let sink: WaveByteSink
        do {
            sink = try sinkFactory(WaveIncomingMeta(tid: tid, name: cleanName, size: size, mime: mime))
        } catch {
            try sendMessage("transfer.reject", ["tid": .string(tid), "reason": "quota"])
            return
        }
        let info = WaveTransferInfo(tid: tid, direction: .incoming, name: cleanName, size: size, mime: mime, sha256: sha256,
                                    bytes: 0, state: .receiving, startedAt: now())
        store.incoming[tid] = WaveIncoming(info: info, sink: sink)
        emit(info)
        try sendMessage("transfer.accept", ["tid": .string(tid), "have": 0])
    }

    private func onAccept(_ b: [String: WaveJSON]) throws {
        guard let tid = b["tid"]?.string, let t = store.outgoing[tid] else { throw WaveProtocolError("unexpected", "accept") }
        if !t.info.state.isActive { return } // cancelled here while the accept was on its way
        guard t.info.state == .offered else { throw WaveProtocolError("unexpected", "accept") }
        let chunk = Int64(WaveProtocol.Limits.chunkBytes)
        guard let have = b["have"]?.int, have >= 0, have <= t.info.size, have % chunk == 0 || have == t.info.size else {
            throw WaveProtocolError("malformed", "have")
        }
        t.offset = have
        t.info.bytes = have
        t.info.state = .sending
        emit(t.info)
        pump(t)
    }

    private func pump(_ t: WaveOutgoing) {
        let chunk = Int64(WaveProtocol.Limits.chunkBytes)
        do {
            while t.info.state == .sending && phase == .open && t.offset < t.info.size {
                let inFlight = t.offset - t.info.bytes
                if inFlight >= Int64(WaveProtocol.Limits.windowBytes) || channel.bufferedAmount > WaveProtocol.Limits.highWaterBytes {
                    schedulePump(t)
                    return
                }
                let length = Int(min(chunk, t.info.size - t.offset))
                let payload = try t.source.read(offset: t.offset, length: length)
                guard payload.count == length else { throw WaveSendError.readError }
                let index = UInt32(t.offset / chunk)
                let last = t.offset + Int64(length) == t.info.size
                t.offset += Int64(length)
                guard let dir = sendDir else { return }
                channel.sendBinary(try WaveFrames.seal(dir, tid: t.info.tid, index: index, last: last, payload: payload))
            }
            if t.info.state == .sending && phase == .open && t.offset == t.info.size {
                t.info.state = .verifying
                emit(t.info)
                try sendMessage("transfer.end", ["tid": .string(t.info.tid), "chunks": .int((t.info.size + chunk - 1) / chunk)])
            }
        } catch {
            if t.info.state == .sending {
                t.info.state = .failed
                t.info.reason = "read_error"
                emit(t.info)
                if phase == .open { try? sendMessage("transfer.cancel", ["tid": .string(t.info.tid)]) }
            }
        }
    }

    /// Waits for acknowledgements or for the channel to drain; checks again shortly in any case.
    private func schedulePump(_ t: WaveOutgoing) {
        let tid = t.info.tid
        guard !pumpsScheduled.contains(tid) else { return }
        pumpsScheduled.insert(tid)
        queue.asyncAfter(deadline: .now() + .milliseconds(25)) { [weak self, weak t] in
            guard let self else { return }
            self.pumpsScheduled.remove(tid)
            if let t { self.pump(t) }
        }
    }

    private func handleBinary(_ data: Data) throws {
        guard phase == .open, let recv = recvDir else { throw WaveProtocolError("unexpected", "frame before ready") }
        let frame = try WaveFrames.open(recv, data)
        lastReceivedAt = now()
        guard let t = store.incoming[frame.tid] else { throw WaveProtocolError("unexpected", "unknown transfer") }
        if t.info.state == .cancelled || t.info.state == .failed { return } // in flight when cancelled
        guard t.info.state == .receiving else { throw WaveProtocolError("unexpected", "not receiving") }
        let chunk = Int64(WaveProtocol.Limits.chunkBytes)
        let expectedIndex = t.info.bytes / chunk
        let end = t.info.bytes + Int64(frame.payload.count)
        let last = end == t.info.size
        guard t.info.bytes % chunk == 0, Int64(frame.index) == expectedIndex, end <= t.info.size, frame.last == last,
              last || frame.payload.count == Int(chunk), !frame.payload.isEmpty else {
            throw WaveProtocolError("bad_frame", "chunk order")
        }
        try t.sink.write(frame.payload)
        t.hasher.update(data: frame.payload)
        if t.head.count < 4096 { t.head.append(frame.payload.prefix(4096 - t.head.count)) }
        t.info.bytes = end
        t.sinceAck += 1
        if t.sinceAck >= WaveProtocol.Limits.ackEveryChunks || last {
            t.sinceAck = 0
            emit(t.info)
            try sendMessage("transfer.ack", ["tid": .string(frame.tid), "bytes": .int(end)])
        }
    }

    private func onEnd(_ b: [String: WaveJSON]) throws {
        guard let tid = b["tid"]?.string, let t = store.incoming[tid] else { throw WaveProtocolError("unexpected", "end") }
        guard t.info.state == .receiving else {
            if t.info.state == .cancelled || t.info.state == .failed { return }
            throw WaveProtocolError("unexpected", "end")
        }
        func failWith(_ reason: String) throws {
            t.info.state = .failed
            t.info.reason = reason
            t.info.finishedAt = now()
            t.sink.discard()
            emit(t.info)
            try sendMessage("transfer.failed", ["tid": .string(tid), "reason": .string(reason)])
        }
        guard t.info.bytes == t.info.size else { return try failWith("incomplete") }
        t.info.state = .verifying
        emit(t.info)
        let digest = WaveEncoding.hex(Data(t.hasher.finalize()))
        guard digest == t.info.sha256 else { return try failWith("integrity") }
        guard let kind = WaveFilePolicy.kind(forName: t.info.name), kind.matches(head: t.head) else { return try failWith("type") }
        do {
            t.result = try t.sink.finish()
        } catch {
            return try failWith("io")
        }
        store.receivedHashes.insert(digest)
        t.info.state = .done
        t.info.fileURL = t.result
        finish(&t.info)
        emit(t.info)
        try sendMessage("transfer.verified", ["tid": .string(tid), "sha256": .string(digest)])
    }
}
