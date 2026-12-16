import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Whether this person may use Wireless right now, as Diraco Pay and the bank decide it.
/// One failed pairing locks Wireless for an hour; a second one within 30 days blocks it until the fraud desk
/// lifts the block (never before 3 hours, at most 30 days), and money can't leave the account meanwhile.
public struct WaveSecurity: Equatable, Sendable {
    public enum State: String, Sendable { case ok, locked, blocked }

    public var state: State
    public var failures: Int?
    /// End of a lock.
    public var until: Date?
    /// Fraud case reference of a block, e.g. FC-20261216-K7Q4M.
    public var caseRef: String?
    public var since: Date?
    /// A block can't be lifted before this time.
    public var notBefore: Date?
    /// A block ends by itself at this time.
    public var endsAt: Date?

    public init(state: State, failures: Int? = nil, until: Date? = nil, caseRef: String? = nil, since: Date? = nil,
                notBefore: Date? = nil, endsAt: Date? = nil) {
        self.state = state
        self.failures = failures
        self.until = until
        self.caseRef = caseRef
        self.since = since
        self.notBefore = notBefore
        self.endsAt = endsAt
    }

    init?(json: [String: WaveJSON]?) {
        guard let o = json, let raw = o["state"]?.string, let state = State(rawValue: raw) else { return nil }
        self.init(state: state, failures: o["failures"]?.int.map { Int($0) }, until: GatewayAPI.date(o["until"]?.string),
                  caseRef: o["caseRef"]?.string, since: GatewayAPI.date(o["since"]?.string),
                  notBefore: GatewayAPI.date(o["notBefore"]?.string), endsAt: GatewayAPI.date(o["endsAt"]?.string))
    }
}

/// What the iPhone reports with every heartbeat. Diraco Pay opens banking pages only while all of it holds.
public struct GatewayStatusReport: Equatable, Sendable {
    public var internet: Bool
    public var localNetwork: Bool
    public var backend: Bool
    public var authentic: Bool
    public var bank: Bool

    public init(internet: Bool, localNetwork: Bool, backend: Bool, authentic: Bool, bank: Bool) {
        self.internet = internet
        self.localNetwork = localNetwork
        self.backend = backend
        self.authentic = authentic
        self.bank = bank
    }

    var json: WaveJSON {
        ["internet": .bool(internet), "localNetwork": .bool(localNetwork), "backend": .bool(backend),
         "authentic": .bool(authentic), "bank": .bool(bank)]
    }
}

public struct GatewayPing: Equatable, Sendable {
    public var backend: Bool
    public var bank: Bool
    public var authentic: Bool
    public var serverTime: Date?
    /// Time the request took, in milliseconds.
    public var latencyMs: Int
}

public struct GatewayStarted: Equatable, Sendable {
    public var gatewayId: String
    public var cursor: Int64
    public var security: WaveSecurity?
    public var heartbeatMs: Int
}

public struct GatewayPairingView: Equatable, Sendable {
    public var id: String
    public var state: String
    public var browser: String
    public var ip: String
}

public struct GatewayBeat: Equatable, Sendable {
    public var cursor: Int64
    public var pairing: GatewayPairingView?
}

public struct GatewayChannelReport: Equatable, Sendable {
    public enum State: String, Sendable { case connecting, open, closed }
    public var pairingId: String
    public var state: State
    public var rttMs: Int?

    public init(pairingId: String, state: State, rttMs: Int? = nil) {
        self.pairingId = pairingId
        self.state = state
        self.rttMs = rttMs
    }
}

/// Events Diraco Pay sends to the gateway (long-poll).
public enum GatewayServerEvent: Equatable, Sendable {
    /// A browser signed in with AUTHENTIC and wants this phone. `attempt` is "new" or "reconnect".
    case pair(pairingId: String, attempt: String, browserName: String, browserIP: String, expiresAt: Date?)
    case answer(pairingId: String, sdp: String, offerId: String)
    case bye(pairingId: String, offerId: String?)
    /// Both ends reported the same channel binding: banking through this phone is open.
    case active(pairingId: String)
    case ended(pairingId: String, reason: String)
    /// The server stopped this gateway (another phone took over, or it was offline too long).
    case stopped(reason: String)
    case security(WaveSecurity)
    case unknown(type: String)

    init(type: String, data: [String: WaveJSON]) {
        let pairingId = data["pairingId"]?.string ?? ""
        switch type {
        case "pair":
            let browser = data["browser"]?.object
            self = .pair(pairingId: pairingId, attempt: data["attempt"]?.string ?? "new",
                         browserName: browser?["name"]?.string ?? "Browser", browserIP: browser?["ip"]?.string ?? "",
                         expiresAt: GatewayAPI.date(data["expiresAt"]?.string))
        case "signal":
            if data["kind"]?.string == "answer", let sdp = data["sdp"]?.string, let offerId = data["offerId"]?.string {
                self = .answer(pairingId: pairingId, sdp: sdp, offerId: offerId)
            } else if data["kind"]?.string == "bye" {
                self = .bye(pairingId: pairingId, offerId: data["offerId"]?.string)
            } else {
                self = .unknown(type: type)
            }
        case "active":
            self = .active(pairingId: pairingId)
        case "ended":
            self = .ended(pairingId: pairingId, reason: data["reason"]?.string ?? "ended")
        case "stopped":
            self = .stopped(reason: data["reason"]?.string ?? "stopped")
        case "security":
            if let security = WaveSecurity(json: data) { self = .security(security) } else { self = .unknown(type: type) }
        default:
            self = .unknown(type: type)
        }
    }
}

public struct GatewayEventBatch: Equatable, Sendable {
    public var events: [(seq: Int64, event: GatewayServerEvent)]
    public var cursor: Int64

    public static func == (a: GatewayEventBatch, b: GatewayEventBatch) -> Bool {
        a.cursor == b.cursor && a.events.map(\.seq) == b.events.map(\.seq) && a.events.map(\.event) == b.events.map(\.event)
    }
}

public struct GatewayAPIError: Error, Equatable, CustomStringConvertible {
    /// HTTP status; 0 when no answer came (network).
    public var status: Int
    /// The server's error code ("locked", "blocked", "local_network_off", "gateway_not_found", "pairing_gone",
    /// "unauthorized", …) or, without an answer: "dns", "offline", "timeout", "network", "cancelled", "bad_response".
    public var code: String
    public var message: String?
    public var security: WaveSecurity?

    public init(status: Int, code: String, message: String? = nil, security: WaveSecurity? = nil) {
        self.status = status
        self.code = code
        self.message = message
        self.security = security
    }

    public var description: String { "\(status) \(code)" }

    /// The Diraco Pay sign-in is no longer valid: sign in again.
    public var needsSignIn: Bool { status == 401 }
    /// No answer at all: the network, DNS or the server is unreachable.
    public var isNetwork: Bool { status == 0 && code != "cancelled" }
}

/// What the gateway controller needs from Diraco Pay; `GatewayAPI` is the real one, tests use fakes.
public protocol GatewayBackend: AnyObject {
    func ping() async throws -> GatewayPing
    func start(deviceName: String, appVersion: String, status: GatewayStatusReport) async throws -> GatewayStarted
    func heartbeat(gatewayId: String, status: GatewayStatusReport, channel: GatewayChannelReport?) async throws -> GatewayBeat
    func events(gatewayId: String, after: Int64) async throws -> GatewayEventBatch
    func signalOffer(gatewayId: String, pairingId: String, sdp: String, offerId: String) async throws
    func signalBye(gatewayId: String, pairingId: String) async throws
    func confirm(gatewayId: String, pairingId: String, channelBinding: String) async throws
    func report(gatewayId: String, pairingId: String, kind: GatewayReportKind) async throws
    func stop(gatewayId: String) async throws
}

public enum GatewayReportKind: String, Sendable {
    /// "This wasn't me" on the iPhone.
    case notMe = "not_me"
    /// The DWP keys did not match (someone in the middle) or a message was forged or replayed.
    case keyMismatch = "key_mismatch"
}

/// Diraco Pay's Wireless Gateway API for the app (`/api/app/gateway/*`), authorised with the Diraco Pay app
/// session from "Log in with AUTHENTIC". The token is sent only to Diraco Pay's own host.
public final class GatewayAPI: GatewayBackend {
    public let baseURL: URL
    private let session: URLSession
    private let token: () -> String?

    /// `token` returns the current Diraco Pay app session token (nil when signed out).
    public init(baseURL: URL, session: URLSession = .shared, token: @escaping () -> String?) {
        self.baseURL = baseURL
        self.session = session
        self.token = token
    }

    public func ping() async throws -> GatewayPing {
        let started = Date()
        let o = try await call("GET", "ping")
        let latency = Int((Date().timeIntervalSince(started) * 1000).rounded())
        return GatewayPing(backend: o["backend"]?.bool ?? false, bank: o["bank"]?.bool ?? false,
                           authentic: o["authentic"]?.bool ?? false, serverTime: Self.date(o["now"]?.string), latencyMs: latency)
    }

    public func start(deviceName: String, appVersion: String, status: GatewayStatusReport) async throws -> GatewayStarted {
        let o = try await call("POST", "start", body: ["deviceName": .string(deviceName), "appVersion": .string(appVersion),
                                                       "status": status.json])
        guard let id = o["gatewayId"]?.string, !id.isEmpty else { throw GatewayAPIError(status: 200, code: "bad_response") }
        return GatewayStarted(gatewayId: id, cursor: o["cursor"]?.int ?? 0, security: WaveSecurity(json: o["security"]?.object),
                              heartbeatMs: Int(o["heartbeatMs"]?.int ?? 5000))
    }

    public func heartbeat(gatewayId: String, status: GatewayStatusReport, channel: GatewayChannelReport?) async throws -> GatewayBeat {
        var body: [String: WaveJSON] = ["gatewayId": .string(gatewayId), "status": status.json]
        if let channel {
            var c: [String: WaveJSON] = ["pairingId": .string(channel.pairingId), "state": .string(channel.state.rawValue)]
            if let rtt = channel.rttMs { c["rttMs"] = .int(Int64(rtt)) }
            body["channel"] = .object(c)
        }
        let o = try await call("POST", "heartbeat", body: body)
        var pairing: GatewayPairingView?
        if let p = o["pairing"]?.object, let id = p["id"]?.string {
            pairing = GatewayPairingView(id: id, state: p["state"]?.string ?? "", browser: p["browser"]?.string ?? "",
                                         ip: p["ip"]?.string ?? "")
        }
        return GatewayBeat(cursor: o["cursor"]?.int ?? 0, pairing: pairing)
    }

    public func events(gatewayId: String, after: Int64) async throws -> GatewayEventBatch {
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "gatewayId", value: gatewayId), URLQueryItem(name: "after", value: String(after))]
        // The server holds the request up to 25 s when there is nothing new.
        let o = try await call("GET", "events?\(components.percentEncodedQuery ?? "")", timeout: 40)
        var events: [(Int64, GatewayServerEvent)] = []
        for item in o["events"]?.array ?? [] {
            guard let e = item.object, let seq = e["seq"]?.int, let type = e["type"]?.string else { continue }
            events.append((seq, GatewayServerEvent(type: type, data: e["data"]?.object ?? [:])))
        }
        return GatewayEventBatch(events: events.map { (seq: $0.0, event: $0.1) }, cursor: o["cursor"]?.int ?? after)
    }

    public func signalOffer(gatewayId: String, pairingId: String, sdp: String, offerId: String) async throws {
        _ = try await call("POST", "signal", body: ["gatewayId": .string(gatewayId), "pairingId": .string(pairingId),
                                                    "kind": "offer", "sdp": .string(sdp), "offerId": .string(offerId)])
    }

    public func signalBye(gatewayId: String, pairingId: String) async throws {
        _ = try await call("POST", "signal", body: ["gatewayId": .string(gatewayId), "pairingId": .string(pairingId), "kind": "bye"])
    }

    public func confirm(gatewayId: String, pairingId: String, channelBinding: String) async throws {
        _ = try await call("POST", "confirm", body: ["gatewayId": .string(gatewayId), "pairingId": .string(pairingId),
                                                     "cb": .string(channelBinding)])
    }

    public func report(gatewayId: String, pairingId: String, kind: GatewayReportKind) async throws {
        _ = try await call("POST", "report", body: ["gatewayId": .string(gatewayId), "pairingId": .string(pairingId),
                                                    "kind": .string(kind.rawValue)])
    }

    public func stop(gatewayId: String) async throws {
        _ = try await call("POST", "stop", body: ["gatewayId": .string(gatewayId)])
    }

    // MARK: Transport

    private func call(_ method: String, _ path: String, body: [String: WaveJSON]? = nil,
                      timeout: TimeInterval = 15) async throws -> [String: WaveJSON] {
        var base = baseURL.absoluteString
        if !base.hasSuffix("/") { base += "/" }
        guard let url = URL(string: base + "api/app/gateway/" + path) else { throw GatewayAPIError(status: 0, code: "bad_request") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The token goes to Diraco Pay's own host only.
        if let token = token(), request.url?.host == baseURL.host {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(try CanonicalJSON.encode(.object(body)).utf8)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.networkError(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONDecoder().decode(ServerJSON.self, from: data))?.value.object
        guard (200..<300).contains(status) else {
            throw GatewayAPIError(status: status, code: object?["error"]?.string ?? (status == 401 ? "unauthorized" : "http_\(status)"),
                                  message: object?["message"]?.string, security: WaveSecurity(json: object?["security"]?.object))
        }
        guard let object else { throw GatewayAPIError(status: status, code: "bad_response") }
        return object
    }

    static func networkError(_ error: Error) -> GatewayAPIError {
        if let e = error as? GatewayAPIError { return e }
        guard let urlError = error as? URLError else {
            if error is CancellationError { return GatewayAPIError(status: 0, code: "cancelled") }
            return GatewayAPIError(status: 0, code: "network")
        }
        switch urlError.code {
        case .cannotFindHost, .dnsLookupFailed: return GatewayAPIError(status: 0, code: "dns")
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: return GatewayAPIError(status: 0, code: "offline")
        case .timedOut: return GatewayAPIError(status: 0, code: "timeout")
        case .cancelled: return GatewayAPIError(status: 0, code: "cancelled")
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid, .clientCertificateRejected, .secureConnectionFailed:
            return GatewayAPIError(status: 0, code: "tls")
        default: return GatewayAPIError(status: 0, code: "network")
        }
    }

    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFraction.date(from: text) { return d }
        return ISO8601DateFormatter().date(from: text)
    }
}

/// Lenient reading of the server's JSON answers (any key order and spacing). DWP/1 messages never go through
/// this: they are parsed with `CanonicalJSON.parseCanonical`.
struct ServerJSON: Decodable {
    let value: WaveJSON

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            value = .null
        } else if let b = try? c.decode(Bool.self) {
            value = .bool(b)
        } else if let n = try? c.decode(Int64.self) {
            value = .int(n)
        } else if let d = try? c.decode(Double.self) {
            // Fractions only appear in numbers the app does not act on (timings); keep the whole part.
            value = d.isFinite && abs(d) < 9e15 ? .int(Int64(d)) : .null
        } else if let s = try? c.decode(String.self) {
            value = .string(s)
        } else if let a = try? c.decode([ServerJSON].self) {
            value = .array(a.map(\.value))
        } else {
            value = .object(try c.decode([String: ServerJSON].self).mapValues(\.value))
        }
    }
}
