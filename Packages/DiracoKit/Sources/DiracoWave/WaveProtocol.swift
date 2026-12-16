import Foundation

/// DWP/1 control messages: envelope, MAC, sequence numbers and replay protection.
/// Wire format of a text message: "<base64url HMAC>.<canonical JSON>"; hellos (before keys exist) use "-".
public enum WaveProtocol {
    public static let version: Int64 = 1

    public enum Limits {
        /// Largest file either side accepts.
        public static let maxFileBytes = 100 * 1024 * 1024
        /// Payload bytes per chunk frame (frames stay below 64 KiB, the safe data channel message size).
        public static let chunkBytes = 48 * 1024
        /// Unacknowledged bytes a sender may have in flight.
        public static let windowBytes = 4 * 1024 * 1024
        /// The receiver acknowledges every this many chunks.
        public static let ackEveryChunks = 16
        /// Data channel buffer above which the sender pauses.
        public static let highWaterBytes: UInt64 = 1024 * 1024
        public static let pingIntervalMs: Int64 = 5_000
        /// Nothing received for this long ends the session.
        public static let timeoutMs: Int64 = 15_000
        /// Allowed difference between the sender's and the receiver's clock.
        public static let clockSkewMs: Int64 = 10 * 60 * 1000
        public static let maxTextUnits = 16 * 1024
        public static let maxNameLength = 120
    }

    public static let messageTypes: Set<String> = [
        "hello", "confirm", "ping", "pong", "status",
        "transfer.offer", "transfer.accept", "transfer.reject", "transfer.ack", "transfer.end",
        "transfer.verified", "transfer.failed", "transfer.cancel", "session.end", "error",
    ]
}

public struct WaveProtocolError: Error, Equatable, CustomStringConvertible {
    /// malformed, bad_mac, replay, wrong_session, expired, unknown_type, unexpected, too_large, bad_frame
    public let code: String
    public let detail: String

    public init(_ code: String, _ detail: String = "") {
        self.code = code
        self.detail = detail
    }

    public var description: String { detail.isEmpty ? code : "\(code): \(detail)" }
}

public struct WaveEnvelope: Equatable {
    public var v: Int64
    public var sid: String
    public var seq: Int64
    public var id: String
    public var type: String
    public var ts: Int64
    public var corr: String
    public var body: [String: WaveJSON]

    var json: WaveJSON {
        .object(["v": .int(v), "sid": .string(sid), "seq": .int(seq), "id": .string(id), "type": .string(type),
                 "ts": .int(ts), "corr": .string(corr), "body": .object(body)])
    }
}

/// One direction of a session: its key and the next sequence number. Text and chunk frames share it.
public final class WaveDirection {
    public let rawKey: Data
    public private(set) var expected: Int64 = 1

    public init(rawKey: Data) { self.rawKey = rawKey }

    /// Takes the next sequence number (sender side).
    public func take() -> Int64 {
        defer { expected += 1 }
        return expected
    }

    /// Accepts exactly the next sequence number (receiver side); anything else is a replay or a gap.
    public func accept(_ seq: Int64) throws {
        guard seq == expected else { throw WaveProtocolError("replay", "expected \(expected), got \(seq)") }
        expected += 1
    }
}

public struct WaveHello: Equatable {
    public var role: String
    public var epk: String
    public var nonce: String
    public var name: String
}

extension WaveProtocol {
    static func checkEnvelope(_ value: WaveJSON) throws -> WaveEnvelope {
        guard let o = value.object else { throw WaveProtocolError("malformed") }
        guard o.count == 8 else { throw WaveProtocolError("malformed", "unexpected fields") }
        guard o["v"]?.int == version else { throw WaveProtocolError("malformed", "version") }
        guard let sid = o["sid"]?.string, WaveEncoding.isIDLike(sid, 8...64) else { throw WaveProtocolError("malformed", "sid") }
        guard let seq = o["seq"]?.int, seq >= 0 else { throw WaveProtocolError("malformed", "seq") }
        guard let id = o["id"]?.string, WaveEncoding.isIDLike(id, 22...22) else { throw WaveProtocolError("malformed", "id") }
        guard let type = o["type"]?.string else { throw WaveProtocolError("malformed", "type") }
        guard messageTypes.contains(type) else { throw WaveProtocolError("unknown_type", type) }
        guard let ts = o["ts"]?.int else { throw WaveProtocolError("malformed", "ts") }
        guard let corr = o["corr"]?.string, corr.utf16.count <= 64 else { throw WaveProtocolError("malformed", "corr") }
        guard let body = o["body"]?.object else { throw WaveProtocolError("malformed", "body") }
        return WaveEnvelope(v: version, sid: sid, seq: seq, id: id, type: type, ts: ts, corr: corr, body: body)
    }

    static func splitWire(_ text: String) throws -> (mac: String, json: String) {
        if text.utf16.count > Limits.maxTextUnits { throw WaveProtocolError("too_large") }
        guard let dot = text.firstIndex(of: "."), dot != text.startIndex else { throw WaveProtocolError("malformed", "no mac") }
        return (String(text[..<dot]), String(text[text.index(after: dot)...]))
    }

    static func parseEnvelope(_ json: String) throws -> WaveEnvelope {
        let value: WaveJSON
        do { value = try CanonicalJSON.parseCanonical(json) } catch { throw WaveProtocolError("malformed", "not canonical JSON") }
        return try checkEnvelope(value)
    }

    static func checkClock(_ e: WaveEnvelope, now: Int64) throws {
        if abs(e.ts - now) > Limits.clockSkewMs { throw WaveProtocolError("expired") }
    }

    /// Seals a control message with the next sequence number of `direction`.
    public static func seal(_ direction: WaveDirection, sid: String, type: String, body: [String: WaveJSON] = [:],
                            corr: String = "", now: Int64, id: String? = nil) throws -> String {
        let envelope = WaveEnvelope(v: version, sid: sid, seq: direction.take(), id: id ?? WaveEncoding.randomID(),
                                    type: type, ts: now, corr: corr, body: body)
        let json = try CanonicalJSON.encode(envelope.json)
        let tag = WaveCrypto.hmac(key: direction.rawKey, WaveCrypto.messageMacInput(json))
        return "\(WaveEncoding.base64url(tag)).\(json)"
    }

    /// Verifies the MAC over the exact bytes received, then the session, sequence number and clock.
    public static func open(_ direction: WaveDirection, sid: String, text: String, now: Int64) throws -> WaveEnvelope {
        let (mac, json) = try splitWire(text)
        guard let tag = WaveEncoding.fromBase64url(mac) else { throw WaveProtocolError("bad_mac") }
        guard WaveCrypto.hmacVerify(key: direction.rawKey, tag: tag, WaveCrypto.messageMacInput(json)) else {
            throw WaveProtocolError("bad_mac")
        }
        let envelope = try parseEnvelope(json)
        guard envelope.sid == sid else { throw WaveProtocolError("wrong_session") }
        try direction.accept(envelope.seq)
        try checkClock(envelope, now: now)
        if envelope.type == "hello" { throw WaveProtocolError("unexpected", "hello after keys") }
        return envelope
    }

    /// The unauthenticated first message of each side (seq 0).
    public static func sealHello(sid: String, hello: WaveHello, now: Int64, id: String? = nil) throws -> String {
        let envelope = WaveEnvelope(v: version, sid: sid, seq: 0, id: id ?? WaveEncoding.randomID(), type: "hello", ts: now,
                                    corr: "", body: ["role": .string(hello.role), "epk": .string(hello.epk),
                                                     "nonce": .string(hello.nonce), "name": .string(truncateUTF16(hello.name, 80))])
        return "-.\(try CanonicalJSON.encode(envelope.json))"
    }

    public static func openHello(sid: String, text: String, expectedRole: String, now: Int64) throws -> WaveHello {
        let (mac, json) = try splitWire(text)
        guard mac == "-" else { throw WaveProtocolError("unexpected", "hello must be unauthenticated") }
        let envelope = try parseEnvelope(json)
        guard envelope.type == "hello", envelope.seq == 0 else { throw WaveProtocolError("unexpected", "expected hello") }
        guard envelope.sid == sid else { throw WaveProtocolError("wrong_session") }
        try checkClock(envelope, now: now)
        let b = envelope.body
        guard let role = b["role"]?.string, role == expectedRole else { throw WaveProtocolError("malformed", "role") }
        guard let epk = b["epk"]?.string, epk.utf16.count == 87 else { throw WaveProtocolError("malformed", "epk") }
        guard let nonce = b["nonce"]?.string, WaveEncoding.isIDLike(nonce, 22...22) else { throw WaveProtocolError("malformed", "nonce") }
        guard let name = b["name"]?.string, name.utf16.count <= 80 else { throw WaveProtocolError("malformed", "name") }
        return WaveHello(role: role, epk: epk, nonce: nonce, name: name)
    }

    /// At most `limit` UTF-16 units, never splitting a character.
    static func truncateUTF16(_ text: String, _ limit: Int) -> String {
        guard text.utf16.count > limit else { return text }
        var out = ""
        var units = 0
        for ch in text {
            let n = String(ch).utf16.count
            if units + n > limit { break }
            out.append(ch)
            units += n
        }
        return out
    }
}
