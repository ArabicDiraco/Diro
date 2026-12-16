import Foundation

/// DWP/1 binary chunk frames (one data channel binary message each):
///
///     0   4  magic "DWPC"
///     4   1  version (1)
///     5   1  flags (bit 0: last chunk of the file)
///     6  16  transfer id
///    22   4  chunk index, unsigned big-endian
///    26   8  sequence number, unsigned big-endian (shared with text messages of the same direction)
///    34   4  payload length, unsigned big-endian
///    38   N  payload
///  38+N  32  HMAC-SHA256 over bytes 0 … 38+N−1 with the direction's key
public enum WaveFrames {
    public static let magic: [UInt8] = [0x44, 0x57, 0x50, 0x43]
    public static let headerBytes = 38
    public static let macBytes = 32

    public struct Frame: Equatable {
        public var tid: String
        public var index: UInt32
        public var seq: Int64
        public var last: Bool
        public var payload: Data
    }

    public static func seal(_ direction: WaveDirection, tid: String, index: UInt32, last: Bool, payload: Data) throws -> Data {
        guard let tidBytes = WaveEncoding.fromBase64url(tid), tidBytes.count == 16 else { throw WaveProtocolError("bad_frame", "tid") }
        guard payload.count <= WaveProtocol.Limits.chunkBytes else { throw WaveProtocolError("too_large") }
        let seq = UInt64(direction.take())
        var frame = Data(capacity: headerBytes + payload.count + macBytes)
        frame.append(contentsOf: magic)
        frame.append(1)
        frame.append(last ? 1 : 0)
        frame.append(tidBytes)
        frame.append(contentsOf: bigEndian(index))
        frame.append(contentsOf: bigEndian(seq))
        frame.append(contentsOf: bigEndian(UInt32(payload.count)))
        frame.append(payload)
        frame.append(WaveCrypto.hmac(key: direction.rawKey, frame))
        return frame
    }

    public static func open(_ direction: WaveDirection, _ input: Data) throws -> Frame {
        let data = [UInt8](input)
        guard data.count >= headerBytes + macBytes else { throw WaveProtocolError("bad_frame", "short") }
        guard Array(data[0..<4]) == magic else { throw WaveProtocolError("bad_frame", "magic") }
        guard data[4] == 1 else { throw WaveProtocolError("bad_frame", "version") }
        guard data[5] & ~1 == 0 else { throw WaveProtocolError("bad_frame", "flags") }
        let length = Int(readUInt32(data, 34))
        guard length <= WaveProtocol.Limits.chunkBytes, data.count == headerBytes + length + macBytes else {
            throw WaveProtocolError("bad_frame", "length")
        }
        let signed = Data(data[0..<(headerBytes + length)])
        let tag = Data(data[(headerBytes + length)...])
        guard WaveCrypto.hmacVerify(key: direction.rawKey, tag: tag, signed) else { throw WaveProtocolError("bad_mac") }
        let seq = readUInt64(data, 26)
        guard seq <= UInt64(CanonicalJSON.maxSafeInteger) else { throw WaveProtocolError("replay") }
        try direction.accept(Int64(seq))
        return Frame(tid: WaveEncoding.base64url(data[6..<22]), index: readUInt32(data, 22), seq: Int64(seq),
                     last: data[5] & 1 == 1, payload: Data(data[headerBytes..<(headerBytes + length)]))
    }

    static func bigEndian(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    static func bigEndian(_ v: UInt64) -> [UInt8] { (0..<8).map { UInt8(v >> (56 - 8 * UInt64($0)) & 0xFF) } }

    static func readUInt32(_ d: [UInt8], _ at: Int) -> UInt32 {
        UInt32(d[at]) << 24 | UInt32(d[at + 1]) << 16 | UInt32(d[at + 2]) << 8 | UInt32(d[at + 3])
    }

    static func readUInt64(_ d: [UInt8], _ at: Int) -> UInt64 {
        (0..<8).reduce(UInt64(0)) { $0 << 8 | UInt64(d[at + $1]) }
    }
}
