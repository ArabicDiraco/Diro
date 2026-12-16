import Foundation
import XCTest
@testable import DiracoWave

private func protocolError(_ code: String, file: StaticString = #filePath, line: UInt = #line, _ work: () throws -> Void) {
    XCTAssertThrowsError(try work(), file: file, line: line) { error in
        XCTAssertEqual((error as? WaveProtocolError)?.code, code, "\(error)", file: file, line: line)
    }
}

private let sid = "gp_testsession01"
private let now: Int64 = 1_797_000_000_000

final class WaveEncodingTests: XCTestCase {
    func testBase64urlRoundTripsAndIsStrict() {
        for n in 0..<40 {
            let bytes = WaveEncoding.randomBytes(n)
            XCTAssertEqual(WaveEncoding.fromBase64url(WaveEncoding.base64url(bytes)), bytes)
        }
        XCTAssertEqual(WaveEncoding.base64url(Data([0xFB, 0xFF])), "-_8")
        XCTAssertNil(WaveEncoding.fromBase64url("AA=="), "padding")
        XCTAssertNil(WaveEncoding.fromBase64url("+/8"), "standard alphabet")
        XCTAssertNil(WaveEncoding.fromBase64url("A"), "impossible length")
        XCTAssertNil(WaveEncoding.fromBase64url("AB"), "non-zero trailing bits")
        XCTAssertNil(WaveEncoding.fromBase64url("AA AA"), "space")
        XCTAssertNil(WaveEncoding.fromBase64url("ÀA"), "non-ASCII")
        XCTAssertEqual(WaveEncoding.fromBase64url("AA"), Data([0]))
    }

    func testHexIsLowerCaseOnly() {
        XCTAssertEqual(WaveEncoding.hex(Data([0x00, 0xAB, 0xFF])), "00abff")
        XCTAssertEqual(WaveEncoding.fromHex("00abff"), Data([0x00, 0xAB, 0xFF]))
        XCTAssertNil(WaveEncoding.fromHex("00ABFF"))
        XCTAssertNil(WaveEncoding.fromHex("abc"))
        XCTAssertNil(WaveEncoding.fromHex("zz"))
    }

    func testIdentifiers() {
        let id = WaveEncoding.randomID()
        XCTAssertEqual(id.count, 22)
        XCTAssertTrue(WaveEncoding.isIDLike(id, 22...22))
        XCTAssertFalse(WaveEncoding.isIDLike("short", 8...64))
        XCTAssertFalse(WaveEncoding.isIDLike("has space in it", 8...64))
        XCTAssertNotEqual(WaveEncoding.randomID(), WaveEncoding.randomID())
        XCTAssertTrue(WaveEncoding.constantTimeEqual(Data([1, 2]), Data([1, 2])))
        XCTAssertFalse(WaveEncoding.constantTimeEqual(Data([1, 2]), Data([1, 3])))
        XCTAssertFalse(WaveEncoding.constantTimeEqual(Data([1, 2]), Data([1, 2, 3])))
    }
}

final class CanonicalJSONTests: XCTestCase {
    func testEncodesLikeJavaScript() throws {
        let value: WaveJSON = ["b": [1, -2, .null], "a": ["text": "tab\t \"q\" \\ / \u{7F} \u{2028} \u{1} é 😀"], "c": true]
        XCTAssertEqual(try CanonicalJSON.encode(value),
                       #"{"a":{"text":"tab\t \"q\" \\ / "# + "\u{7F} \u{2028} " + #"\u0001 é 😀"},"b":[1,-2,null],"c":true}"#)
    }

    func testRefusesWhatCanNeverBeCanonical() {
        let refused = [
            #"{"a": 1}"#, // whitespace
            #"{"b":1,"a":2}"#, // key order
            #"{"a":1,"a":1}"#, // duplicate key
            #"{"a":1.5}"#, #"{"a":1e3}"#, #"{"a":-0}"#, #"{"a":01}"#, // numbers
            #"{"a":9007199254740992}"#, // beyond 2^53 − 1
            #"{"a":"\ud800"}"#, // lone surrogate
            #"{"a":"\u001F"}"#, // upper-case escape
            #"{"a":"\/"}"#, // needless escape
            #"{"a":"\u0041"}"#, // escaped letter
            "{\"a\":\"\u{1}\"}", // raw control character
            #"{"a b":1}"#, #"{"":1}"#, #"{"é":1}"#, // keys
            #"{"a":1}x"#, "", "nul", "[1,]", #"{"a":"x}"#,
        ]
        for text in refused {
            XCTAssertThrowsError(try CanonicalJSON.parseCanonical(text), text)
        }
        let deep = String(repeating: "[", count: 18) + String(repeating: "]", count: 18)
        XCTAssertThrowsError(try CanonicalJSON.parseCanonical(deep))
    }

    func testEncoderRefusesUnsafeValues() {
        XCTAssertThrowsError(try CanonicalJSON.encode(["a": .int(CanonicalJSON.maxSafeInteger + 1)]))
        XCTAssertThrowsError(try CanonicalJSON.encode(["bad key": 1]))
        XCTAssertThrowsError(try CanonicalJSON.encode(["k": .string("x"), String(repeating: "k", count: 65): 1]))
        var deep: WaveJSON = 1
        for _ in 0..<17 { deep = [deep] }
        XCTAssertThrowsError(try CanonicalJSON.encode(deep))
        XCTAssertNoThrow(try CanonicalJSON.encode(["a": .int(-CanonicalJSON.maxSafeInteger)]))
    }

    func testRoundTrip() throws {
        let value: WaveJSON = ["list": [[], [:], ["k.1": "v"]], "n": 0, "s": "line\nnext", "t": false, "z": .null]
        let text = try CanonicalJSON.encode(value)
        XCTAssertEqual(try CanonicalJSON.parseCanonical(text), value)
    }
}

final class WaveProtocolTests: XCTestCase {
    private let key = WaveEncoding.randomBytes(32)

    func testSealOpenAndSequence() throws {
        let tx = WaveDirection(rawKey: key)
        let rx = WaveDirection(rawKey: key)
        for n in 1...3 {
            let wire = try WaveProtocol.seal(tx, sid: sid, type: "ping", body: ["n": .int(Int64(n))], now: now)
            let e = try WaveProtocol.open(rx, sid: sid, text: wire, now: now + 1000)
            XCTAssertEqual(e.seq, Int64(n))
            XCTAssertEqual(e.body["n"], .int(Int64(n)))
        }
    }

    func testTamperingIsABadMac() throws {
        let wire = try WaveProtocol.seal(WaveDirection(rawKey: key), sid: sid, type: "status", body: ["bank": false], now: now)
        let tampered = wire.replacingOccurrences(of: "false", with: "true")
        protocolError("bad_mac") { _ = try WaveProtocol.open(WaveDirection(rawKey: key), sid: sid, text: tampered, now: now) }
        protocolError("bad_mac") {
            _ = try WaveProtocol.open(WaveDirection(rawKey: WaveEncoding.randomBytes(32)), sid: sid, text: wire, now: now)
        }
        protocolError("bad_mac") { _ = try WaveProtocol.open(WaveDirection(rawKey: key), sid: sid, text: "-." + wire.split(separator: ".", maxSplits: 1)[1], now: now) }
    }

    func testReplayAndGapsAreRefused() throws {
        let tx = WaveDirection(rawKey: key)
        let rx = WaveDirection(rawKey: key)
        let first = try WaveProtocol.seal(tx, sid: sid, type: "ping", body: ["n": 1], now: now)
        let second = try WaveProtocol.seal(tx, sid: sid, type: "ping", body: ["n": 2], now: now)
        let third = try WaveProtocol.seal(tx, sid: sid, type: "ping", body: ["n": 3], now: now)
        _ = try WaveProtocol.open(rx, sid: sid, text: first, now: now)
        protocolError("replay") { _ = try WaveProtocol.open(rx, sid: sid, text: first, now: now) }
        protocolError("replay") { _ = try WaveProtocol.open(rx, sid: sid, text: third, now: now) }
        _ = second
    }

    func testWrongSessionAndClock() throws {
        let wire = try WaveProtocol.seal(WaveDirection(rawKey: key), sid: "gp_othersession", type: "ping", body: ["n": 1], now: now)
        protocolError("wrong_session") { _ = try WaveProtocol.open(WaveDirection(rawKey: key), sid: sid, text: wire, now: now) }
        let old = try WaveProtocol.seal(WaveDirection(rawKey: key), sid: sid, type: "ping", body: ["n": 1], now: now)
        protocolError("expired") {
            _ = try WaveProtocol.open(WaveDirection(rawKey: key), sid: sid, text: old, now: now + WaveProtocol.Limits.clockSkewMs + 1)
        }
    }

    func testUnknownTypesAndExtraFieldsAreRefused() throws {
        func signed(_ json: String) -> String {
            "\(WaveEncoding.base64url(WaveCrypto.hmac(key: key, WaveCrypto.messageMacInput(json)))).\(json)"
        }
        let id = WaveEncoding.randomID()
        let unknown = #"{"body":{},"corr":"","id":"\#(id)","seq":1,"sid":"\#(sid)","ts":\#(now),"type":"wire.transfer","v":1}"#
        protocolError("unknown_type") { _ = try WaveProtocol.open(WaveDirection(rawKey: key), sid: sid, text: signed(unknown), now: now) }
        let extra = #"{"body":{},"corr":"","extra":1,"id":"\#(id)","seq":1,"sid":"\#(sid)","ts":\#(now),"type":"ping","v":1}"#
        protocolError("malformed") { _ = try WaveProtocol.open(WaveDirection(rawKey: key), sid: sid, text: signed(extra), now: now) }
        let spaced = #"{"body":{}, "corr":"","id":"\#(id)","seq":1,"sid":"\#(sid)","ts":\#(now),"type":"ping","v":1}"#
        protocolError("malformed") { _ = try WaveProtocol.open(WaveDirection(rawKey: key), sid: sid, text: signed(spaced), now: now) }
        let v2 = #"{"body":{},"corr":"","id":"\#(id)","seq":1,"sid":"\#(sid)","ts":\#(now),"type":"ping","v":2}"#
        protocolError("malformed") { _ = try WaveProtocol.open(WaveDirection(rawKey: key), sid: sid, text: signed(v2), now: now) }
        protocolError("too_large") {
            _ = try WaveProtocol.open(WaveDirection(rawKey: key), sid: sid, text: String(repeating: "a", count: 20_000), now: now)
        }
    }

    func testHello() throws {
        let key = WaveCrypto.EphemeralKey()
        let hello = WaveHello(role: "browser", epk: WaveEncoding.base64url(key.publicRaw), nonce: WaveEncoding.randomID(),
                              name: String(repeating: "🙂", count: 60))
        let wire = try WaveProtocol.sealHello(sid: sid, hello: hello, now: now)
        XCTAssertTrue(wire.hasPrefix("-."))
        let opened = try WaveProtocol.openHello(sid: sid, text: wire, expectedRole: "browser", now: now)
        XCTAssertEqual(opened.epk, hello.epk)
        XCTAssertEqual(opened.name.utf16.count, 80, "names are cut to 80 UTF-16 units without splitting a character")
        protocolError("malformed") { _ = try WaveProtocol.openHello(sid: sid, text: wire, expectedRole: "gateway", now: now) }
        protocolError("wrong_session") { _ = try WaveProtocol.openHello(sid: "gp_othersession", text: wire, expectedRole: "browser", now: now) }
        protocolError("unexpected") {
            _ = try WaveProtocol.openHello(sid: sid, text: "x" + wire.dropFirst(1), expectedRole: "browser", now: now)
        }
        // A hello can never pass as an authenticated message.
        protocolError("bad_mac") { _ = try WaveProtocol.open(WaveDirection(rawKey: self.key), sid: sid, text: wire, now: now) }
    }

    func testReflectedAndInvalidKeysAreRefused() {
        let key = WaveCrypto.EphemeralKey()
        XCTAssertThrowsError(try WaveCrypto.ecdh(key, peerPublicRaw: key.publicRaw))
        var offCurve = key.publicRaw
        offCurve[64] ^= 1
        XCTAssertThrowsError(try WaveCrypto.ecdh(key, peerPublicRaw: offCurve))
        XCTAssertThrowsError(try WaveCrypto.decodePublicKey("AAAA"))
    }

    func testFingerprintFromSDP() {
        let sdp = "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\na=group:BUNDLE 0\r\na=fingerprint:SHA-256 ab:cd:EF:01\r\na=fingerprint:sha-256 11:22\r\n"
        XCTAssertEqual(WaveCrypto.sdpFingerprint(sdp), "sha-256 AB:CD:EF:01")
        XCTAssertNil(WaveCrypto.sdpFingerprint("v=0\r\na=setup:actpass\r\n"))
        XCTAssertNil(WaveCrypto.sdpFingerprint("a=fingerprint:sha-256 zz:11\r\n"))
        XCTAssertEqual(WaveCrypto.sdpFingerprint("v=0\na=fingerprint:sha-256 0a:0b \n"), "sha-256 0A:0B")
        XCTAssertEqual(WaveCrypto.sdpFingerprint("v=0\ra=fingerprint:sha-256 01\r"), "sha-256 01")
    }
}

final class WaveFramesTests: XCTestCase {
    private let key = WaveEncoding.randomBytes(32)
    private let tid = WaveEncoding.base64url(WaveEncoding.randomBytes(16))

    func testRoundTripSharesTheSequenceWithText() throws {
        let tx = WaveDirection(rawKey: key)
        let rx = WaveDirection(rawKey: key)
        let text = try WaveProtocol.seal(tx, sid: sid, type: "ping", body: ["n": 1], now: now)
        let payload = WaveEncoding.randomBytes(WaveProtocol.Limits.chunkBytes)
        let frame = try WaveFrames.seal(tx, tid: tid, index: 7, last: false, payload: payload)
        XCTAssertEqual(frame.count, WaveFrames.headerBytes + payload.count + WaveFrames.macBytes)
        _ = try WaveProtocol.open(rx, sid: sid, text: text, now: now)
        let opened = try WaveFrames.open(rx, frame)
        XCTAssertEqual(opened.seq, 2)
        XCTAssertEqual(opened.index, 7)
        XCTAssertEqual(opened.payload, payload)
        XCTAssertEqual(opened.tid, tid)
        XCTAssertFalse(opened.last)
    }

    func testTamperingReplayAndMalformedFrames() throws {
        let frame = try WaveFrames.seal(WaveDirection(rawKey: key), tid: tid, index: 0, last: true, payload: Data("%PDF-1.7".utf8))
        var flipped = frame
        flipped[WaveFrames.headerBytes] ^= 0x01
        protocolError("bad_mac") { _ = try WaveFrames.open(WaveDirection(rawKey: key), flipped) }
        var lastFlag = frame
        lastFlag[5] = 0
        protocolError("bad_mac") { _ = try WaveFrames.open(WaveDirection(rawKey: key), lastFlag) }
        var magic = frame
        magic[0] = 0x00
        protocolError("bad_frame") { _ = try WaveFrames.open(WaveDirection(rawKey: key), magic) }
        var flags = frame
        flags[5] = 0x02
        protocolError("bad_frame") { _ = try WaveFrames.open(WaveDirection(rawKey: key), flags) }
        protocolError("bad_frame") { _ = try WaveFrames.open(WaveDirection(rawKey: key), frame.dropLast()) }
        protocolError("bad_frame") { _ = try WaveFrames.open(WaveDirection(rawKey: key), Data(frame.prefix(20))) }

        let rx = WaveDirection(rawKey: key)
        _ = try WaveFrames.open(rx, frame)
        protocolError("replay") { _ = try WaveFrames.open(rx, frame) }

        protocolError("too_large") {
            _ = try WaveFrames.seal(WaveDirection(rawKey: self.key), tid: self.tid, index: 0, last: true,
                                    payload: Data(count: WaveProtocol.Limits.chunkBytes + 1))
        }
        protocolError("bad_frame") { _ = try WaveFrames.seal(WaveDirection(rawKey: self.key), tid: "short", index: 0, last: true, payload: Data([1])) }
    }
}

final class WaveFilePolicyTests: XCTestCase {
    func testKindsAndSniffing() {
        XCTAssertEqual(WaveFilePolicy.kind(forName: "Statement.PDF")?.mime, "application/pdf")
        XCTAssertEqual(WaveFilePolicy.kind(forName: "photo.jpeg")?.mime, "image/jpeg")
        XCTAssertEqual(WaveFilePolicy.kind(forName: "IMG_1.HEIC")?.mime, "image/heic")
        XCTAssertNil(WaveFilePolicy.kind(forName: "run.exe"))
        XCTAssertNil(WaveFilePolicy.kind(forName: "noextension"))

        let pdf = WaveFilePolicy.kind(forMime: "application/pdf")!
        XCTAssertTrue(pdf.matches(head: Data("%PDF-1.7\n".utf8)))
        XCTAssertFalse(pdf.matches(head: Data("<html>".utf8)))
        let png = WaveFilePolicy.kind(forMime: "image/png")!
        XCTAssertTrue(png.matches(head: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0])))
        let jpeg = WaveFilePolicy.kind(forMime: "image/jpeg")!
        XCTAssertTrue(jpeg.matches(head: Data([0xFF, 0xD8, 0xFF, 0xE0])))
        let heic = WaveFilePolicy.kind(forMime: "image/heic")!
        XCTAssertTrue(heic.matches(head: Data([0, 0, 0, 0x18]) + Data("ftypheic".utf8)))
        XCTAssertFalse(heic.matches(head: Data([0, 0, 0, 0x18]) + Data("ftypisom".utf8)))
        let csv = WaveFilePolicy.kind(forMime: "text/csv")!
        XCTAssertTrue(csv.matches(head: Data("date,amount\r\n2026-12-01,10\n".utf8)))
        XCTAssertFalse(csv.matches(head: Data([0x61, 0x00, 0x62])))
    }

    func testFileNamesAreSanitised() {
        XCTAssertEqual(WaveFilePolicy.sanitizeFileName("../../etc/statement.pdf"), "statement.pdf")
        XCTAssertEqual(WaveFilePolicy.sanitizeFileName("C:\\Users\\sara\\receipt.png"), "receipt.png")
        XCTAssertEqual(WaveFilePolicy.sanitizeFileName("...hidden.csv"), "hidden.csv")
        XCTAssertEqual(WaveFilePolicy.sanitizeFileName("invoice\u{202E}fdp.exe"), "invoicefdp.exe")
        // As on the website: control characters (a tab too) go first, then runs of spaces become one.
        XCTAssertEqual(WaveFilePolicy.sanitizeFileName("a  b\tc.pdf"), "a bc.pdf")
        XCTAssertEqual(WaveFilePolicy.sanitizeFileName("what?.pdf"), "what_.pdf")
        XCTAssertNil(WaveFilePolicy.sanitizeFileName("..."))
        XCTAssertNil(WaveFilePolicy.sanitizeFileName("\u{1}\u{2}"))
        let long = WaveFilePolicy.sanitizeFileName(String(repeating: "x", count: 300) + ".pdf")!
        XCTAssertEqual(long.utf16.count, 120)
        XCTAssertTrue(long.hasSuffix(".pdf"))
    }

    func testOffers() {
        let mb: Int64 = 1024 * 1024
        XCTAssertTrue(WaveFilePolicy.checkOffer(name: "a.pdf", size: 10, mime: "application/pdf", quotaLeft: mb).ok)
        XCTAssertEqual(WaveFilePolicy.checkOffer(name: "a.pdf", size: 10, mime: "image/png", quotaLeft: mb).problem, .type)
        XCTAssertEqual(WaveFilePolicy.checkOffer(name: "a.exe", size: 10, mime: "application/pdf", quotaLeft: mb).problem, .type)
        XCTAssertEqual(WaveFilePolicy.checkOffer(name: "a.pdf", size: 0, mime: "application/pdf", quotaLeft: mb).problem, .empty)
        XCTAssertEqual(WaveFilePolicy.checkOffer(name: "a.pdf", size: 101 * mb, mime: "application/pdf", quotaLeft: 1000 * mb).problem,
                       .tooLarge)
        XCTAssertEqual(WaveFilePolicy.checkOffer(name: "a.pdf", size: 2 * mb, mime: "application/pdf", quotaLeft: mb).problem, .quota)
        XCTAssertEqual(WaveFilePolicy.checkOffer(name: "..", size: 1, mime: "application/pdf", quotaLeft: mb).problem, .name)
    }

    func testFileSinkWritesProtectedPartialsAndUniqueNames() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wave-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try WaveFileSink(folder: folder, tid: "t1", name: "Statement.pdf")
        try first.write(Data("%PDF-".utf8))
        let url1 = try XCTUnwrap(first.finish())
        XCTAssertEqual(url1.lastPathComponent, "Statement.pdf")
        let second = try WaveFileSink(folder: folder, tid: "t2", name: "Statement.pdf")
        try second.write(Data("%PDF-2".utf8))
        let url2 = try XCTUnwrap(second.finish())
        XCTAssertEqual(url2.lastPathComponent, "Statement 2.pdf")
        XCTAssertEqual(try Data(contentsOf: url2), Data("%PDF-2".utf8))
        let third = try WaveFileSink(folder: folder, tid: "t3", name: "x.pdf")
        try third.write(Data([1, 2, 3]))
        third.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: third.partialURL.path))

        let source = try WaveFileSource(url: url2)
        XCTAssertEqual(source.size, 6)
        XCTAssertEqual(try source.read(offset: 2, length: 3), Data("DF-".utf8))
    }
}
