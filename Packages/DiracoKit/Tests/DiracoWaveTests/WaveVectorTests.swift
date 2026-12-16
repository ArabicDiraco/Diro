import Foundation
import XCTest
@testable import DiracoWave

/// A JSON value read leniently (any key order, whitespace), to feed CanonicalJSON.encode in the vector tests.
struct LenientJSON: Decodable {
    let value: WaveJSON

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            value = .null
        } else if let b = try? c.decode(Bool.self) {
            value = .bool(b)
        } else if let n = try? c.decode(Int64.self) {
            value = .int(n)
        } else if let s = try? c.decode(String.self) {
            value = .string(s)
        } else if let a = try? c.decode([LenientJSON].self) {
            value = .array(a.map(\.value))
        } else {
            value = .object(try c.decode([String: LenientJSON].self).mapValues(\.value))
        }
    }

    static func parse(_ text: String) throws -> WaveJSON {
        try JSONDecoder().decode(LenientJSON.self, from: Data(text.utf8)).value
    }
}

struct Vectors: Decodable {
    struct Canonical: Decodable { let input: String; let canonical: String }
    struct Side: Decodable { let d: String; let x: String; let y: String; let epk: String; let nonce: String; let fp: String }
    struct Hello: Decodable { let id: String; let wire: String }
    struct Keys: Decodable { let gatewayToBrowser: String; let browserToGateway: String; let confirm: String }
    struct Message: Decodable { let direction: String; let seq: Int64; let wire: String }
    struct Frame: Decodable {
        let direction: String; let seq: Int64; let tid: String; let index: UInt32; let last: Bool; let payload: String; let wire: String
    }

    let canonical: [Canonical]
    let pairingId: String
    let ts: Int64
    let ids: [String]
    let gateway: Side
    let browser: Side
    let hello: Hello
    let shared: String
    let transcript: String
    let keys: Keys
    let sas: String
    let channelBinding: String
    let message: Message
    let frame: Frame

    static func load() throws -> Vectors {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "dwp1-vectors", withExtension: "json"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }
}

func hexData(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
    try XCTUnwrap(WaveEncoding.fromHex(text), "not hex: \(text)", file: file, line: line)
}

/// The same file the website checks in src/lib/wave/vectors.test.ts: both implementations must produce every
/// byte of it, so a browser and an iPhone agree on keys, codes and wire formats.
final class WaveVectorTests: XCTestCase {
    func testCanonicalJSONMatchesTheWebsite() throws {
        let v = try Vectors.load()
        XCTAssertEqual(v.canonical.count, 6)
        for c in v.canonical {
            let value = try LenientJSON.parse(c.input)
            XCTAssertEqual(try CanonicalJSON.encode(value), c.canonical, c.input)
            XCTAssertEqual(try CanonicalJSON.parseCanonical(c.canonical), value, c.canonical)
        }
    }

    func testKeysCodesAndBindingMatchTheWebsite() throws {
        let v = try Vectors.load()
        let gw = try WaveCrypto.EphemeralKey(d: XCTUnwrap(WaveEncoding.fromBase64url(v.gateway.d)))
        let br = try WaveCrypto.EphemeralKey(d: XCTUnwrap(WaveEncoding.fromBase64url(v.browser.d)))
        XCTAssertEqual(WaveEncoding.base64url(gw.publicRaw), v.gateway.epk)
        XCTAssertEqual(WaveEncoding.base64url(br.publicRaw), v.browser.epk)

        let shared = try WaveCrypto.ecdh(gw, peerPublicRaw: WaveCrypto.decodePublicKey(v.browser.epk))
        let shared2 = try WaveCrypto.ecdh(br, peerPublicRaw: WaveCrypto.decodePublicKey(v.gateway.epk))
        XCTAssertEqual(WaveEncoding.hex(shared), v.shared)
        XCTAssertEqual(shared, shared2)

        let transcript = try WaveCrypto.transcriptHash(
            pairingId: v.pairingId,
            gateway: .init(epk: v.gateway.epk, nonce: v.gateway.nonce, fp: v.gateway.fp),
            browser: .init(epk: v.browser.epk, nonce: v.browser.nonce, fp: v.browser.fp))
        XCTAssertEqual(WaveEncoding.hex(transcript), v.transcript)

        let keys = WaveCrypto.deriveSessionKeys(shared: shared, transcript: transcript)
        XCTAssertEqual(WaveEncoding.hex(keys.gatewayToBrowser), v.keys.gatewayToBrowser)
        XCTAssertEqual(WaveEncoding.hex(keys.browserToGateway), v.keys.browserToGateway)
        XCTAssertEqual(WaveEncoding.hex(keys.confirm), v.keys.confirm)
        XCTAssertEqual(WaveCrypto.shortAuthString(confirmKey: keys.confirm), v.sas)
        XCTAssertEqual(WaveCrypto.channelBinding(confirmKey: keys.confirm), v.channelBinding)
    }

    func testWireFormatsMatchTheWebsite() throws {
        let v = try Vectors.load()
        let g2b = try hexData(v.keys.gatewayToBrowser)
        let b2g = try hexData(v.keys.browserToGateway)
        let body: [String: WaveJSON] = ["internet": true, "bank": false, "name": "Sara’s iPhone"]

        let wire = try WaveProtocol.seal(WaveDirection(rawKey: g2b), sid: v.pairingId, type: "status", body: body,
                                         corr: "", now: v.ts, id: v.ids[0])
        XCTAssertEqual(wire, v.message.wire)

        let frame = try WaveFrames.seal(WaveDirection(rawKey: b2g), tid: v.frame.tid, index: v.frame.index, last: v.frame.last,
                                        payload: hexData(v.frame.payload))
        XCTAssertEqual(WaveEncoding.hex(frame), v.frame.wire)

        let hello = try WaveProtocol.sealHello(
            sid: v.pairingId, hello: WaveHello(role: "gateway", epk: v.gateway.epk, nonce: v.gateway.nonce, name: "Sara’s iPhone"),
            now: v.ts, id: v.hello.id)
        XCTAssertEqual(hello, v.hello.wire)
    }

    func testStoredWiresOpen() throws {
        let v = try Vectors.load()
        let opened = try WaveProtocol.open(WaveDirection(rawKey: hexData(v.keys.gatewayToBrowser)), sid: v.pairingId,
                                           text: v.message.wire, now: v.ts)
        XCTAssertEqual(opened.type, "status")
        XCTAssertEqual(opened.seq, 1)
        XCTAssertEqual(opened.body, ["internet": true, "bank": false, "name": "Sara’s iPhone"])

        let frame = try WaveFrames.open(WaveDirection(rawKey: hexData(v.keys.browserToGateway)), hexData(v.frame.wire))
        XCTAssertEqual(WaveEncoding.hex(frame.payload), v.frame.payload)
        XCTAssertEqual(frame.tid, v.frame.tid)
        XCTAssertEqual(frame.index, 2)
        XCTAssertTrue(frame.last)
        XCTAssertEqual(frame.seq, 1)

        let hello = try WaveProtocol.openHello(sid: v.pairingId, text: v.hello.wire, expectedRole: "gateway", now: v.ts)
        XCTAssertEqual(hello, WaveHello(role: "gateway", epk: v.gateway.epk, nonce: v.gateway.nonce, name: "Sara’s iPhone"))
    }
}
