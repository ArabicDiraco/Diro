// wave-harness: apple-only
#if canImport(Network)
import Foundation
import Network

/// The iPhone's network as the Wireless Gateway needs it: whether iOS has a usable path at all (NWPathMonitor), and
/// which Wi-Fi or Personal Hotspot addresses a computer could reach. Wi-Fi alone proves nothing about the internet:
/// the gateway still asks Diraco Pay, the bank and AUTHENTIC before it starts.
public final class SystemNetworkObserver: WaveNetworkObserver {
    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.diraco.wave.path")
    private let lock = NSLock()
    private let firstPath = DispatchGroup()
    private var latest: NWPath?
    private var handler: ((WaveNetworkPath) -> Void)?

    public init() {
        firstPath.enter()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.lock()
            let isFirst = self.latest == nil
            self.latest = path
            let handler = self.handler
            self.lock.unlock()
            if isFirst { self.firstPath.leave() }
            handler?(Self.convert(path))
        }
        monitor.start(queue: monitorQueue)
    }

    deinit { monitor.cancel() }

    public var current: WaveNetworkPath {
        lock.lock()
        var path = latest
        lock.unlock()
        if path == nil {
            // The monitor reports its first path within moments of starting.
            _ = firstPath.wait(timeout: .now() + 1)
            lock.lock()
            path = latest
            lock.unlock()
        }
        return Self.convert(path ?? monitor.currentPath)
    }

    public func start(_ onChange: @escaping (WaveNetworkPath) -> Void) {
        lock.lock()
        handler = onChange
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        handler = nil
        lock.unlock()
    }

    private static func convert(_ path: NWPath) -> WaveNetworkPath {
        WaveNetworkPath(satisfied: path.status == .satisfied, localInterfaces: LocalInterfaces.current())
    }
}

/// Finds out whether Diro may use the local network (Settings › Privacy & Security › Local Network).
///
/// iOS has no API that tells an app this. The way Apple's technical note TN3179 describes: do a local network
/// operation and watch the result. Diro advertises a Bonjour service of its own (`_dirowave._tcp`, listed under
/// NSBonjourServices in Info.plist) and browses for it: finding it means the permission is on; a browse that waits
/// with "policy denied" (kDNSServiceErr_PolicyDenied, -65570) means it is off. The first time, iOS shows its
/// permission alert while the browse waits, so the person gets time to answer it. The listener accepts no connections
/// and both stop as soon as the answer is known.
public final class SystemLocalNetworkAuthorizer: WaveLocalNetworkAuthorizer {
    public static let serviceType = "_dirowave._tcp"
    private static let askedKey = "com.diraco.wave.localNetworkAsked"

    private let queue = DispatchQueue(label: "com.diraco.wave.local-network")
    private let defaults: UserDefaults
    private let firstTimeout: TimeInterval
    private let repeatTimeout: TimeInterval

    /// - Parameters:
    ///   - firstTimeout: how long to wait while iOS shows its alert for the first time.
    ///   - repeatTimeout: how long to wait once the person has answered the alert before.
    public init(defaults: UserDefaults = .standard, firstTimeout: TimeInterval = 60, repeatTimeout: TimeInterval = 4) {
        self.defaults = defaults
        self.firstTimeout = firstTimeout
        self.repeatTimeout = repeatTimeout
    }

    public func request(completion: @escaping (LocalNetworkPermission) -> Void) {
        queue.async { [self] in
            let askedBefore = defaults.bool(forKey: Self.askedKey)
            defaults.set(true, forKey: Self.askedKey)
            let check = LocalNetworkCheck(queue: queue, completion: completion)
            check.run(timeout: askedBefore ? repeatTimeout : firstTimeout)
        }
    }
}

/// One permission check: a listener that advertises a Bonjour service and a browser that looks for it.
/// Keeps itself alive until it has an answer; everything runs on `queue`.
private final class LocalNetworkCheck {
    private static let policyDenied: Int32 = -65570

    private let queue: DispatchQueue
    private let name = "Diro " + String(UUID().uuidString.prefix(8))
    private var completion: ((LocalNetworkPermission) -> Void)?
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var sawDenied = false

    init(queue: DispatchQueue, completion: @escaping (LocalNetworkPermission) -> Void) {
        self.queue = queue
        self.completion = completion
    }

    func run(timeout: TimeInterval) {
        let listener: NWListener
        do {
            listener = try NWListener(using: .tcp)
        } catch {
            return finish(.unknown)
        }
        listener.service = NWListener.Service(name: name, type: SystemLocalNetworkAuthorizer.serviceType)
        listener.newConnectionHandler = { connection in connection.cancel() }
        listener.stateUpdateHandler = { [self] state in
            if case .failed(let error) = state { finish(Self.isPolicyDenied(error) || sawDenied ? .denied : .unknown) }
        }
        let browser = NWBrowser(for: .bonjour(type: SystemLocalNetworkAuthorizer.serviceType, domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [self] state in
            switch state {
            case .waiting(let error):
                if Self.isPolicyDenied(error) { sawDenied = true }
            case .failed(let error):
                finish(Self.isPolicyDenied(error) || sawDenied ? .denied : .unknown)
            default:
                break
            }
        }
        browser.browseResultsChangedHandler = { [self] results, _ in
            let ours = results.contains { result in
                if case let .service(serviceName, _, _, _) = result.endpoint { return serviceName == name }
                return false
            }
            if ours { finish(.granted) }
        }
        self.listener = listener
        self.browser = browser
        listener.start(queue: queue)
        browser.start(queue: queue)
        // The handlers hold this check until it finishes; the timeout ends it in any case.
        queue.asyncAfter(deadline: .now() + timeout) { [self] in finish(sawDenied ? .denied : .unknown) }
    }

    private func finish(_ result: LocalNetworkPermission) {
        guard let completion else { return }
        self.completion = nil
        browser?.stateUpdateHandler = nil
        browser?.browseResultsChangedHandler = nil
        listener?.stateUpdateHandler = nil
        browser?.cancel()
        listener?.cancel()
        browser = nil
        listener = nil
        completion(result)
    }

    private static func isPolicyDenied(_ error: NWError) -> Bool {
        if case .dns(let code) = error { return code == policyDenied }
        return false
    }
}
#endif
