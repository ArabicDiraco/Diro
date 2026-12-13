import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Time-based one-time codes (RFC 6238, HMAC-SHA1, 30 s, 6 digits): what authenticator apps show.
public enum TOTP {
    public static let period: TimeInterval = 30

    /// RFC 4648 base32, as authenticator apps expect.
    public static func base32(_ data: Data) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var out = ""
        var buffer = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                out.append(alphabet[(buffer >> (bits - 5)) & 31])
                bits -= 5
            }
        }
        if bits > 0 { out.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return out
    }

    public static func base32Decode(_ s: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var buffer = 0
        var bits = 0
        var out = Data()
        for ch in s.uppercased() where ch != "=" && ch != " " {
            guard let v = alphabet.firstIndex(of: ch) else { return nil }
            buffer = (buffer << 5) | v
            bits += 5
            if bits >= 8 {
                out.append(UInt8((buffer >> (bits - 8)) & 0xFF))
                bits -= 8
            }
        }
        return out
    }

    /// `otpauth://totp/Diro:sara@example.com?secret=…&issuer=Diro` for the QR code.
    public static func provisioningURI(secret: Data, account: String, issuer: String = "Diro") -> URL? {
        var c = URLComponents()
        c.scheme = "otpauth"
        c.host = "totp"
        c.path = "/\(issuer):\(account)"
        c.queryItems = [URLQueryItem(name: "secret", value: base32(secret)), URLQueryItem(name: "issuer", value: issuer),
                        URLQueryItem(name: "algorithm", value: "SHA1"), URLQueryItem(name: "digits", value: "6"),
                        URLQueryItem(name: "period", value: "30")]
        return c.url
    }

    #if canImport(CryptoKit)
    public static func code(secret: Data, at date: Date, digits: Int = 6) -> String {
        let counter = UInt64(floor(date.timeIntervalSince1970 / period))
        var big = counter.bigEndian
        let message = Data(bytes: &big, count: 8)
        let mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: SymmetricKey(data: secret)))
        let offset = Int(mac[mac.count - 1] & 0x0f)
        let value = (UInt32(mac[offset] & 0x7f) << 24) | (UInt32(mac[offset + 1]) << 16) | (UInt32(mac[offset + 2]) << 8) | UInt32(mac[offset + 3])
        var mod: UInt32 = 1
        for _ in 0..<digits { mod *= 10 }
        let s = String(value % mod)
        return String(repeating: "0", count: max(0, digits - s.count)) + s
    }

    /// Accepts the code for now and one step either side (clock drift).
    public static func verify(_ code: String, secret: Data, at date: Date = Date()) -> Bool {
        let clean = code.filter(\.isNumber)
        guard clean.count == 6 else { return false }
        return [-1, 0, 1].contains { Self.code(secret: secret, at: date.addingTimeInterval(Double($0) * period)) == clean }
    }

    public static func newSecret() -> Data {
        // 160 bits, as RFC 4226 recommends for HMAC-SHA1.
        Data(SymmetricKey(size: SymmetricKeySize(bitCount: 160)).withUnsafeBytes { Array($0) })
    }
    #endif
}
