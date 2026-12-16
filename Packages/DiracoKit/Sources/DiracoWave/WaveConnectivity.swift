import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A network interface with a private IPv4 address that a browser nearby can reach.
public struct LocalInterface: Equatable, Sendable {
    public enum Kind: String, Sendable {
        /// The iPhone's Wi-Fi (en0).
        case wifi
        /// The iPhone's Personal Hotspot (bridge100…): the computer is joined to the iPhone.
        case hotspot
        /// Another local interface (a Mac's Ethernet, a simulator).
        case other
    }

    public var name: String
    public var address: String
    public var kind: Kind

    public init(name: String, address: String, kind: Kind) {
        self.name = name
        self.address = address
        self.kind = kind
    }
}

public enum LocalInterfaces {
    /// Interfaces that are up, not loopback, not cellular or VPN tunnels, with a private or link-local IPv4 address.
    public static func current() -> [LocalInterface] {
        var result: [LocalInterface] = []
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let start = first else { return [] }
        defer { freeifaddrs(first) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = start
        while let item = cursor {
            defer { cursor = item.pointee.ifa_next }
            let flags = Int32(truncatingIfNeeded: item.pointee.ifa_flags)
            guard flags & Int32(IFF_UP) != 0, flags & Int32(IFF_LOOPBACK) == 0,
                  let addr = item.pointee.ifa_addr, Int32(addr.pointee.sa_family) == AF_INET else { continue }
            let name = String(cString: item.pointee.ifa_name)
            let octets: [UInt8] = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
                withUnsafeBytes(of: sin.pointee.sin_addr) { Array($0) }
            }
            if let local = classify(name: name, octets: octets) { result.append(local) }
        }
        return result
    }

    /// Nil for interfaces a browser nearby can't use (cellular, VPN, loopback) or for public addresses.
    static func classify(name: String, octets: [UInt8]) -> LocalInterface? {
        guard octets.count == 4, isPrivateIPv4(octets) else { return nil }
        let excluded = ["lo", "pdp_ip", "utun", "ipsec", "awdl", "llw", "anpi", "ap", "gif", "stf", "XHC", "docker", "veth"]
        guard !excluded.contains(where: { name.hasPrefix($0) }) else { return nil }
        let kind: LocalInterface.Kind = name == "en0" ? .wifi : name.hasPrefix("bridge") ? .hotspot : .other
        return LocalInterface(name: name, address: octets.map(String.init).joined(separator: "."), kind: kind)
    }

    /// 10/8, 172.16/12, 192.168/16 and link-local 169.254/16.
    static func isPrivateIPv4(_ o: [UInt8]) -> Bool {
        guard o.count == 4 else { return false }
        return o[0] == 10 || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 192 && o[1] == 168) || (o[0] == 169 && o[1] == 254)
    }
}

/// The five layers DIRACO WAVE checks before banking goes through the iPhone. A working Wi-Fi alone proves
/// nothing: the internet counts only once Diraco Pay answered over HTTPS, and banking only once Diraco Pay
/// confirmed the bank and AUTHENTIC are reachable and accepted this app's sign-in.
public struct WaveConnectivity: Equatable, Sendable {
    public enum Layer: String, CaseIterable, Sendable {
        case localNetwork = "LOCAL_NETWORK_AVAILABLE"
        case internet = "INTERNET_AVAILABLE"
        case backend = "BACKEND_AVAILABLE"
        case authentication = "AUTHENTICATION_AVAILABLE"
        case banking = "BANKING_AVAILABLE"
    }

    public var permission: LocalNetworkPermission
    public var interfaces: [LocalInterface]
    public var pathSatisfied: Bool
    /// The name lookup of Diraco Pay worked (false when the last check failed on DNS).
    public var dns: Bool
    public var internet: Bool
    public var backend: Bool
    /// The app's Diraco Pay session is valid and AUTHENTIC is reachable.
    public var authentication: Bool
    public var banking: Bool
    /// Diraco Pay refused the app's session: sign in again with AUTHENTIC.
    public var signInRequired: Bool
    public var latencyMs: Int?
    public var checkedAt: Date?

    public init(permission: LocalNetworkPermission = .unknown, interfaces: [LocalInterface] = [], pathSatisfied: Bool = false,
                dns: Bool = false, internet: Bool = false, backend: Bool = false, authentication: Bool = false,
                banking: Bool = false, signInRequired: Bool = false, latencyMs: Int? = nil, checkedAt: Date? = nil) {
        self.permission = permission
        self.interfaces = interfaces
        self.pathSatisfied = pathSatisfied
        self.dns = dns
        self.internet = internet
        self.backend = backend
        self.authentication = authentication
        self.banking = banking
        self.signInRequired = signInRequired
        self.latencyMs = latencyMs
        self.checkedAt = checkedAt
    }

    public var localNetwork: Bool { permission == .granted && !interfaces.isEmpty }

    public func has(_ layer: Layer) -> Bool {
        switch layer {
        case .localNetwork: return localNetwork
        case .internet: return internet
        case .backend: return backend
        case .authentication: return authentication
        case .banking: return banking
        }
    }

    public var available: [Layer] { Layer.allCases.filter(has) }

    /// Banking through the iPhone needs every layer.
    public var bankingAllowed: Bool { Layer.allCases.allSatisfy(has) }

    public var report: GatewayStatusReport {
        GatewayStatusReport(internet: internet, localNetwork: localNetwork, backend: backend, authentic: authentication, bank: banking)
    }

    /// Combines the system's view (path, interfaces, permission) with Diraco Pay's answer to `ping`.
    public static func evaluate(path: WaveNetworkPath, permission: LocalNetworkPermission,
                                ping: Result<GatewayPing, GatewayAPIError>, at date: Date = Date()) -> WaveConnectivity {
        var c = WaveConnectivity(permission: permission, interfaces: path.localInterfaces, pathSatisfied: path.satisfied, checkedAt: date)
        switch ping {
        case .success(let p):
            c.dns = true
            c.internet = true
            c.backend = p.backend
            c.authentication = p.authentic
            c.banking = p.bank
            c.latencyMs = p.latencyMs
        case .failure(let e):
            // Any answer from Diraco Pay, even a refusal, proves the internet works.
            c.internet = e.status != 0
            c.dns = e.status != 0 || (e.code != "dns" && e.code != "offline")
            c.signInRequired = e.needsSignIn
        }
        if !path.satisfied { c.internet = false; c.backend = false; c.authentication = false; c.banking = false }
        return c
    }
}
