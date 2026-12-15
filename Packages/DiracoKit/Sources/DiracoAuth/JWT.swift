import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }
}

enum PKCE {
    /// 32 random bytes, base64url: a code verifier, state or nonce.
    static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        var generator = SystemRandomNumberGenerator()
        for i in bytes.indices { bytes[i] = UInt8.random(in: .min ... .max, using: &generator) }
        return Base64URL.encode(Data(bytes))
    }

    static func challenge(for verifier: String) -> String {
        Base64URL.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
    }
}

/// A public key from DIRACO's JWKS (ES256, P-256).
struct JWK {
    let kid: String
    let key: P256.Signing.PublicKey

    init?(_ json: [String: Any]) {
        guard json["kty"] as? String == "EC", json["crv"] as? String == "P-256",
              let kid = json["kid"] as? String,
              let x = (json["x"] as? String).flatMap(Base64URL.decode), x.count == 32,
              let y = (json["y"] as? String).flatMap(Base64URL.decode), y.count == 32,
              let key = try? P256.Signing.PublicKey(x963Representation: Data([0x04]) + x + y)
        else { return nil }
        self.kid = kid
        self.key = key
    }
}

enum JWT {
    struct Parts {
        let header: [String: Any]
        let claims: [String: Any]
        let signingInput: Data
        let signature: Data
    }

    static func split(_ token: String) -> Parts? {
        let pieces = token.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 3,
              let h = Base64URL.decode(String(pieces[0])), let p = Base64URL.decode(String(pieces[1])),
              let sig = Base64URL.decode(String(pieces[2])),
              let header = try? JSONSerialization.jsonObject(with: h) as? [String: Any],
              let claims = try? JSONSerialization.jsonObject(with: p) as? [String: Any]
        else { return nil }
        return Parts(header: header, claims: claims, signingInput: Data("\(pieces[0]).\(pieces[1])".utf8), signature: sig)
    }

    /// Checks the ES256 signature and the standard claims; returns the claims.
    static func verify(_ token: String, keys: [JWK], issuer: String, audience: String, nonce: String?,
                       type: String? = nil, now: Date = Date()) throws -> [String: Any] {
        guard let parts = split(token) else { throw DiracoAuthError(.invalidToken, "Not a JWT") }
        guard parts.header["alg"] as? String == "ES256" else { throw DiracoAuthError(.invalidToken, "Unexpected algorithm") }
        if let type, (parts.header["typ"] as? String)?.lowercased() != type {
            throw DiracoAuthError(.invalidToken, "Unexpected token type")
        }
        let kid = parts.header["kid"] as? String
        guard let jwk = keys.first(where: { $0.kid == kid }) else { throw DiracoAuthError(.invalidToken, "Unknown signing key") }
        guard parts.signature.count == 64,
              let signature = try? P256.Signing.ECDSASignature(rawRepresentation: parts.signature),
              jwk.key.isValidSignature(signature, for: parts.signingInput)
        else { throw DiracoAuthError(.invalidToken, "Bad signature") }

        let c = parts.claims
        guard c["iss"] as? String == issuer else { throw DiracoAuthError(.invalidToken, "Wrong issuer") }
        let audiences = (c["aud"] as? [String]) ?? (c["aud"] as? String).map { [$0] } ?? []
        guard audiences.contains(audience) else { throw DiracoAuthError(.invalidToken, "Not issued to this app") }
        let t = now.timeIntervalSince1970
        guard let exp = (c["exp"] as? NSNumber)?.doubleValue, t < exp + 60 else { throw DiracoAuthError(.invalidToken, "Expired") }
        if let nbf = (c["nbf"] as? NSNumber)?.doubleValue, t + 60 < nbf { throw DiracoAuthError(.invalidToken, "Not yet valid") }
        if let nonce, c["nonce"] as? String != nonce { throw DiracoAuthError(.invalidToken, "Nonce mismatch") }
        return c
    }
}
