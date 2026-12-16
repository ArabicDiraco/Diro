#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// DWP/1 cryptography on CryptoKit only: P-256 ECDH, HKDF-SHA256, HMAC-SHA256, SHA-256. No custom primitives.
/// Matches the website's `src/lib/wave/crypto.ts` byte for byte (checked with the shared test vectors).
public enum WaveCrypto {
    public enum Label {
        public static let gatewayToBrowser = "DWP/1 gateway->browser"
        public static let browserToGateway = "DWP/1 browser->gateway"
        public static let confirm = "DWP/1 confirm"
        public static let sas = "DWP/1 SAS"
        public static let channelBinding = "DWP/1 channel-binding"
        public static let message = "DWP1-MSG"
    }

    public static func sha256<D: DataProtocol>(_ data: D) -> Data { Data(SHA256.hash(data: data)) }

    public static func hmac<D: DataProtocol>(key: Data, _ data: D) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    /// Constant-time check of an HMAC-SHA256 tag.
    public static func hmacVerify<D: DataProtocol>(key: Data, tag: Data, _ data: D) -> Bool {
        guard tag.count == 32 else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: data, using: SymmetricKey(data: key))
    }

    public static func hkdf(ikm: Data, salt: Data, info: String, length: Int = 32) -> Data {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm), salt: salt, info: Data(info.utf8),
                                         outputByteCount: length)
        return key.withUnsafeBytes { Data($0) }
    }

    /// A fresh P-256 key for one connection; `publicRaw` is the uncompressed point (65 bytes, 0x04 || X || Y).
    public struct EphemeralKey {
        let privateKey: P256.KeyAgreement.PrivateKey
        public var publicRaw: Data { privateKey.publicKey.x963Representation }

        public init() { privateKey = P256.KeyAgreement.PrivateKey() }

        /// A fixed key from its 32-byte scalar (test vectors only).
        public init(d: Data) throws { privateKey = try P256.KeyAgreement.PrivateKey(rawRepresentation: d) }
    }

    public struct KeyError: Error, Equatable { public let code: String }

    /// ECDH shared secret: the 32-byte X coordinate (as WebCrypto's deriveBits).
    public static func ecdh(_ own: EphemeralKey, peerPublicRaw: Data) throws -> Data {
        guard peerPublicRaw.count == 65, peerPublicRaw.first == 0x04 else { throw KeyError(code: "bad_public_key") }
        guard !WaveEncoding.constantTimeEqual(peerPublicRaw, own.publicRaw) else { throw KeyError(code: "reflected_key") }
        let peer: P256.KeyAgreement.PublicKey
        do { peer = try P256.KeyAgreement.PublicKey(x963Representation: peerPublicRaw) } catch { throw KeyError(code: "bad_public_key") }
        let shared = try own.privateKey.sharedSecretFromKeyAgreement(with: peer)
        return shared.withUnsafeBytes { Data($0) }
    }

    public struct HelloSide: Equatable {
        /// base64url of the 65-byte public key
        public var epk: String
        /// base64url of 16 random bytes
        public var nonce: String
        /// DTLS fingerprint as this side sees it in the SDP, e.g. "sha-256 AB:CD:…"
        public var fp: String

        public init(epk: String, nonce: String, fp: String) {
            self.epk = epk
            self.nonce = nonce
            self.fp = fp
        }
    }

    /// SHA-256 of the canonical transcript of both hellos and both DTLS fingerprints.
    public static func transcriptHash(pairingId: String, gateway: HelloSide, browser: HelloSide) throws -> Data {
        let transcript: WaveJSON = [
            "v": 1,
            "pid": .string(pairingId),
            "gw": ["epk": .string(gateway.epk), "nonce": .string(gateway.nonce), "fp": .string(gateway.fp)],
            "br": ["epk": .string(browser.epk), "nonce": .string(browser.nonce), "fp": .string(browser.fp)],
        ]
        return sha256(Data(try CanonicalJSON.encode(transcript).utf8))
    }

    public struct SessionKeys: Equatable {
        public let gatewayToBrowser: Data
        public let browserToGateway: Data
        public let confirm: Data
        public let transcript: Data
    }

    public static func deriveSessionKeys(shared: Data, transcript: Data) -> SessionKeys {
        SessionKeys(gatewayToBrowser: hkdf(ikm: shared, salt: transcript, info: Label.gatewayToBrowser),
                    browserToGateway: hkdf(ikm: shared, salt: transcript, info: Label.browserToGateway),
                    confirm: hkdf(ikm: shared, salt: transcript, info: Label.confirm),
                    transcript: transcript)
    }

    /// Six-digit code both screens show; equal codes mean both ends hold the same keys.
    public static func shortAuthString(confirmKey: Data) -> String {
        let tag = [UInt8](hmac(key: confirmKey, Data(Label.sas.utf8)))
        let n = UInt32(tag[0]) << 24 | UInt32(tag[1]) << 16 | UInt32(tag[2]) << 8 | UInt32(tag[3])
        let digits = String(n % 1_000_000)
        return String(repeating: "0", count: 6 - digits.count) + digits
    }

    /// The value both ends report to Diraco Pay; it activates the pairing only if they match.
    public static func channelBinding(confirmKey: Data) -> String {
        WaveEncoding.base64url(hmac(key: confirmKey, Data(Label.channelBinding.utf8)))
    }

    /// MAC input for a control message: "DWP1-MSG" 0x00 || UTF-8 JSON.
    public static func messageMacInput(_ json: String) -> Data {
        var data = Data(Label.message.utf8)
        data.append(0)
        data.append(contentsOf: Array(json.utf8))
        return data
    }

    public static func decodePublicKey(_ epk: String) throws -> Data {
        guard let raw = WaveEncoding.fromBase64url(epk), raw.count == 65, raw.first == 0x04 else {
            throw KeyError(code: "bad_public_key")
        }
        return raw
    }

    /// The first DTLS fingerprint in an SDP, normalised to "sha-256 AB:CD:…". Every ICE transport of a DWP
    /// connection uses the same certificate, so the first line identifies the endpoint.
    public static func sdpFingerprint(_ sdp: String) -> String? {
        // "\r\n" is one Character in Swift, so every line ending is matched as a whole.
        for rawLine in sdp.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\r\n" || $0 == "\n" || $0 == "\r" }) {
            var line = Substring(rawLine)
            while let last = line.last, last == "\r" || last == " " || last == "\t" { line = line.dropLast() }
            guard line.hasPrefix("a=fingerprint:") else { continue }
            let rest = line.dropFirst("a=fingerprint:".count)
            let parts = rest.split(separator: " ", omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let algorithm = parts[0]
            let value = parts[1]
            let algOK = !algorithm.isEmpty && algorithm.unicodeScalars.allSatisfy {
                CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-"
            }
            let valueOK = !value.isEmpty && value.unicodeScalars.allSatisfy {
                ($0.isASCII && CharacterSet(charactersIn: "0123456789abcdefABCDEF:").contains($0))
            }
            guard algOK, valueOK else { continue }
            return "\(algorithm.lowercased()) \(value.uppercased())"
        }
        return nil
    }
}
