import Foundation

/// Errors thrown by every DiracoKit module.
public enum DiracoError: Error, Equatable, CustomStringConvertible {
    /// The server answered with a status outside 200–299.
    case http(status: Int, body: String)
    /// The response was not HTTP, or its body could not be decoded.
    case invalidResponse(String)
    /// A value passed to the SDK is not valid (for example a malformed link).
    case invalidInput(String)
    /// The person cancelled sign-in.
    case cancelled
    /// The sign-in callback did not match the request (state mismatch, error from the server).
    case authorizationFailed(String)

    public var description: String {
        switch self {
        case let .http(status, body): return "HTTP \(status): \(body.prefix(200))"
        case let .invalidResponse(m): return "Invalid response: \(m)"
        case let .invalidInput(m): return "Invalid input: \(m)"
        case .cancelled: return "Cancelled"
        case let .authorizationFailed(m): return "Authorization failed: \(m)"
        }
    }
}

/// Small JSON-over-HTTPS helper shared by the DiracoKit modules.
public struct HTTPClient: Sendable {
    public let session: URLSession
    public let userAgent: String

    public init(session: URLSession = .shared, userAgent: String = "DiracoKit/\(DiracoKitVersion.current)") {
        self.session = session
        self.userAgent = userAgent
    }

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            if let date = ISO8601.parse(s) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unrecognised date: \(s)")
        }
        return d
    }()

    /// Sends a request and returns the body of a 2xx response.
    public func data(for request: URLRequest) async throws -> Data {
        var request = request
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DiracoError.invalidResponse("not an HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw DiracoError.http(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        return data
    }

    /// Sends a request and decodes a 2xx JSON body.
    public func json<T: Decodable>(_ type: T.Type, for request: URLRequest) async throws -> T {
        let data = try await self.data(for: request)
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw DiracoError.invalidResponse("\(T.self): \(error)")
        }
    }

    /// Builds a URL-encoded form body (`application/x-www-form-urlencoded`).
    public static func formBody(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = fields.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }
        return Data(encoded.joined(separator: "&").utf8)
    }
}

public enum DiracoKitVersion {
    public static let current = "1.0.0"
}

/// ISO 8601 dates as the .NET and Node backends write them (with or without fractions, with or without a zone).
enum ISO8601 {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ s: String) -> Date? {
        if let d = withFraction.date(from: s) ?? plain.date(from: s) { return d }
        // .NET may omit the zone for UTC values, and may write 7 fraction digits.
        var t = s
        if let dot = t.firstIndex(of: ".") {
            let end = t[dot...].firstIndex(where: { !$0.isNumber && $0 != "." }) ?? t.endIndex
            let digits = t[t.index(after: dot)..<end]
            t.replaceSubrange(dot..<end, with: "." + digits.prefix(3))
        }
        if !t.hasSuffix("Z") && !t.contains("+") && t.dropFirst(10).firstIndex(of: "-") == nil { t += "Z" }
        return withFraction.date(from: t) ?? plain.date(from: t)
    }
}
