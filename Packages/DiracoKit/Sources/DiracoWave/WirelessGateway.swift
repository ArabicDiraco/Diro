import Foundation
#if canImport(os)
import os
#endif

/// The iPhone side of DIRACO WAVE: turns the Wireless Gateway on and off, keeps Diraco Pay informed (heartbeat),
/// answers pairings, runs the encrypted DWP/1 session over WebRTC and moves files.
///
/// It never serves anything to the network by itself: a browser reaches it only after the person approved the
/// computer in AUTHENTIC, Diraco Pay forwarded the browser's WebRTC answer, and both ends proved with the DWP
/// channel binding that they hold the same keys. Banking data never passes through the phone: the browser reads it
/// from Diraco Pay, which allows that only while this gateway is paired, online and checked.
///
/// Rules (from the Wireless Gateway specification and the account holder's requirements):
/// - every layer is verified (Local Network permission, Wi-Fi or Personal Hotspot, internet, Diraco Pay, AUTHENTIC,
///   bank) before the gateway starts, and again while it runs;
/// - when the network goes, everything stops at once and the person sees the network screen; turning the gateway
///   on again checks everything afresh (no old authorisation is reused);
/// - iOS suspends apps in the background, so the gateway stops when Diro leaves the screen;
/// - wrong keys or a forged message are reported to Diraco Pay as a failed attempt (one locks Wireless for an hour,
///   a second blocks it and opens a fraud case).
///
/// All state lives on `queue`; `onChange` is called there with a fresh snapshot after every change.
public final class WirelessGateway {
    public enum State: String, Sendable {
        case stopped = "STOPPED"
        case initializing = "INITIALIZING"
        case checkingConnectivity = "CHECKING_CONNECTIVITY"
        case authenticating = "AUTHENTICATING"
        case starting = "STARTING"
        case waitingForPairing = "WAITING_FOR_PAIRING"
        case pairing = "PAIRING"
        case connected = "CONNECTED"
        case transferActive = "TRANSFER_ACTIVE"
        case suspended = "SUSPENDED"
        case disconnected = "DISCONNECTED"
        case shuttingDown = "SHUTTING_DOWN"
        case error = "ERROR"

        /// Registered with Diraco Pay and reachable for a browser.
        public var isRunning: Bool { [.waitingForPairing, .pairing, .connected, .transferActive].contains(self) }
        /// On its way up or down.
        public var isBusy: Bool { [.initializing, .checkingConnectivity, .authenticating, .starting, .shuttingDown].contains(self) }
    }

    public enum Problem: Equatable, Sendable {
        case localNetworkDenied
        case noLocalNetwork
        case offline
        case dns
        case serverUnreachable
        case signInRequired
        case bankUnavailable
        case authenticUnavailable
        case locked(WaveSecurity)
        case blocked(WaveSecurity)
        /// The network went away while the gateway ran.
        case networkLost
        /// Diraco Pay stopped this gateway (another iPhone took over, or it was unreachable too long).
        case stoppedByServer(String)
        /// Diro left the screen; iOS does not let it keep serving.
        case suspended
        case failed(String)
    }

    public struct Pairing: Equatable, Sendable {
        public var id: String
        public var browserName: String
        public var browserIP: String
        /// "new" or "reconnect".
        public var attempt: String
        /// The six digits the browser shows too, once the encrypted channel is up.
        public var code: String?
        /// Diraco Pay confirmed both channel bindings: banking through this iPhone is open.
        public var active: Bool
    }

    public struct Diagnostics: Equatable, Sendable {
        public var startedAt: Date?
        public var backendLatencyMs: Int?
        public var rttMs: Int?
        public var reconnects = 0
        public var networkChanges = 0
        public var heartbeatFailures = 0
        public var transfersDone = 0
        public var transfersFailed = 0
        public var bytesSent: Int64 = 0
        public var bytesReceived: Int64 = 0
        public var lastThroughput: Int64?
        public var memoryBytes: UInt64?

        public init() {}
    }

    public struct Snapshot: Equatable, Sendable {
        public var state: State
        public var problem: Problem?
        public var connectivity: WaveConnectivity
        public var gatewayId: String?
        public var pairing: Pairing?
        /// Why the last pairing ended ("stopped", "not_me", "key_mismatch", "expired", …).
        public var lastEnded: String?
        public var transfers: [WaveTransferInfo]
        public var security: WaveSecurity?
        public var diagnostics: Diagnostics

        public var connectedDevices: Int { pairing?.active == true ? 1 : 0 }
    }

    public struct Options: Sendable {
        public var heartbeatMs = 5000
        /// Bank and AUTHENTIC reachability is checked again every this many heartbeats.
        public var pingEveryBeats = 6
        /// This many missed heartbeats in a row (≈10 s) count as a lost network.
        public var maxMissedBeats = 2
        /// A connection attempt that does not open within this time is dropped (the browser retries).
        public var connectTimeoutMs = 30_000
        public var dwpPingIntervalMs: Int64 = WaveProtocol.Limits.pingIntervalMs
        public var dwpTimeoutMs: Int64 = WaveProtocol.Limits.timeoutMs

        public init() {}
    }

    public enum SendError: Error, Equatable {
        case notConnected
        case unreadable
        case refused(WaveSendError)
    }

    public let queue: DispatchQueue
    private let backend: GatewayBackend
    private let transport: WaveTransportFactory
    private let network: WaveNetworkObserver
    private let localNetwork: WaveLocalNetworkAuthorizer
    private let inbox: WaveInbox
    private let deviceName: String
    private let appVersion: String
    private let hasSession: () -> Bool
    private let options: Options
    private let now: () -> Date
    private let changeLock = NSLock()
    private var changeHandler: ((Snapshot) -> Void)?
    private static let queueKey = DispatchSpecificKey<ObjectIdentifier>()

    private var state: State = .stopped
    private var problem: Problem?
    private var connectivity = WaveConnectivity()
    private var permission: LocalNetworkPermission = .unknown
    private var lastPath: WaveNetworkPath?
    private var gatewayId: String?
    private var cursor: Int64 = 0
    private var generation = 0
    private var heartbeatTimer: DispatchSourceTimer?
    private var connectTimer: DispatchSourceTimer?
    private var eventsTask: Task<Void, Never>?
    private var beatInFlight = false
    private var beatsSincePing = 0
    private var missedBeats = 0
    private var pairing: Pairing?
    private var lastEnded: String?
    private var security: WaveSecurity?
    private var store = WaveTransferStore()
    private var storePairingId: String?
    private var connection: WavePeerConnection?
    private var connectionDelegate: ConnectionDelegate?
    private var offerId: String?
    private var answerSDP: String?
    private var session: WaveSession?
    private var channelState: GatewayChannelReport.State?
    private var transfers: [String: WaveTransferInfo] = [:]
    private var transferOrder: [String] = []
    private var temporaryFiles: [String: URL] = [:]
    private var diagnostics = Diagnostics()

    /// - Parameters:
    ///   - hasSession: whether the app holds a Diraco Pay session ("Log in with AUTHENTIC"); Diraco Pay checks it.
    public init(backend: GatewayBackend, transport: WaveTransportFactory, network: WaveNetworkObserver,
                localNetwork: WaveLocalNetworkAuthorizer, inbox: WaveInbox, deviceName: String, appVersion: String,
                hasSession: @escaping () -> Bool, options: Options = Options(), queue: DispatchQueue? = nil,
                now: @escaping () -> Date = Date.init) {
        self.backend = backend
        self.transport = transport
        self.network = network
        self.localNetwork = localNetwork
        self.inbox = inbox
        self.deviceName = deviceName
        self.appVersion = appVersion
        self.hasSession = hasSession
        self.options = options
        self.now = now
        self.queue = queue ?? DispatchQueue(label: "com.diraco.wave.gateway")
        store = WaveTransferStore(quotaBytes: inbox.quotaBytes)
        self.queue.setSpecific(key: Self.queueKey, value: ObjectIdentifier(self))
    }

    deinit {
        heartbeatTimer?.cancel()
        connectTimer?.cancel()
        eventsTask?.cancel()
    }

    /// Called on `queue` after every change.
    public var onChange: ((Snapshot) -> Void)? {
        get { changeLock.lock(); defer { changeLock.unlock() }; return changeHandler }
        set { changeLock.lock(); changeHandler = newValue; changeLock.unlock() }
    }

    /// The current state (from any thread).
    public func snapshot() -> Snapshot {
        if DispatchQueue.getSpecific(key: Self.queueKey) == ObjectIdentifier(self) { return makeSnapshot() }
        return queue.sync { makeSnapshot() }
    }

    // MARK: Actions

    public func turnOn() {
        queue.async { [self] in
            guard !state.isRunning, !state.isBusy else { return }
            generation += 1
            let gen = generation
            problem = nil
            security = nil
            lastEnded = nil
            pairing = nil
            transfers = [:]
            transferOrder = []
            diagnostics = Diagnostics()
            connectivity = WaveConnectivity()
            set(.initializing)
            log("gateway_turn_on")
            guard hasSession() else { return halt(.signInRequired, gen, callStop: false) }
            try? inbox.prepare()
            inbox.cleanPartials(olderThan: 24 * 3600, now: now())
            set(.checkingConnectivity)
            lastPath = network.current
            network.start { [weak self] path in
                guard let self else { return }
                self.queue.async { self.pathChanged(path) }
            }
            localNetwork.request { [weak self] permission in
                guard let self else { return }
                self.queue.async { self.permissionChecked(permission, gen) }
            }
        }
    }

    public func turnOff() {
        queue.async { [self] in
            guard state.isRunning || state.isBusy else { return }
            let id = gatewayId
            let gen = generation
            set(.shuttingDown)
            teardown(reason: "stopped")
            generation += 1
            log("gateway_turn_off")
            guard let id else { return set(.stopped) }
            Task { [weak self, backend] in
                try? await backend.stop(gatewayId: id)
                guard let self else { return }
                self.queue.async {
                    guard self.generation == gen + 1, self.state == .shuttingDown else { return }
                    self.set(.stopped)
                }
            }
        }
    }

    /// iOS is about to suspend Diro: stop serving (a suspended app can't answer the browser).
    public func appDidEnterBackground() {
        queue.async { [self] in
            guard state.isRunning || state.isBusy, state != .shuttingDown else { return }
            halt(.suspended, generation)
        }
    }

    /// "This wasn't me": the person did not ask for this computer. Ends the pairing and counts as a failed attempt.
    public func reportNotMe() {
        queue.async { [self] in
            guard let gatewayId, let pairing else { return }
            log("report_not_me", pairing.id)
            dropConnection(reason: "not_me")
            updateRunningState()
            Task { [backend] in try? await backend.report(gatewayId: gatewayId, pairingId: pairing.id, kind: .notMe) }
        }
    }

    /// Sends a file to the paired browser. `deleteWhenDone` removes the file afterwards (a copy from the picker).
    public func sendFile(at url: URL, deleteWhenDone: Bool, completion: @escaping (Result<String, SendError>) -> Void) {
        queue.async { [self] in
            guard let session, pairing?.active == true else { return completion(.failure(.notConnected)) }
            guard let source = try? WaveFileSource(url: url) else { return completion(.failure(.unreadable)) }
            session.sendFile(source, name: url.lastPathComponent) { [weak self] result in
                switch result {
                case .success(let tid):
                    if deleteWhenDone { self?.temporaryFiles[tid] = url }
                    completion(.success(tid))
                case .failure(let e):
                    if deleteWhenDone { try? FileManager.default.removeItem(at: url) }
                    completion(.failure(.refused(e)))
                }
            }
        }
    }

    public func cancelTransfer(_ tid: String) {
        queue.async { [self] in session?.cancel(tid) }
    }

    public var inboxFiles: [WaveInbox.File] { inbox.files() }

    // MARK: Start-up

    private func permissionChecked(_ result: LocalNetworkPermission, _ gen: Int) {
        guard gen == generation, state == .checkingConnectivity else { return }
        permission = result
        let path = network.current
        lastPath = path
        connectivity = WaveConnectivity(permission: result, interfaces: path.localInterfaces, pathSatisfied: path.satisfied)
        guard result == .granted else { return halt(.localNetworkDenied, gen, callStop: false) }
        guard path.satisfied else { return halt(.offline, gen, callStop: false) }
        guard !path.localInterfaces.isEmpty else { return halt(.noLocalNetwork, gen, callStop: false) }
        set(.authenticating)
        Task { [weak self, backend] in
            let result: Result<GatewayPing, GatewayAPIError>
            do { result = .success(try await backend.ping()) } catch { result = .failure(GatewayAPI.networkError(error)) }
            guard let self else { return }
            self.queue.async { self.pinged(result, gen) }
        }
    }

    private func pinged(_ result: Result<GatewayPing, GatewayAPIError>, _ gen: Int) {
        guard gen == generation, state == .authenticating else { return }
        let checked = WaveConnectivity.evaluate(path: network.current, permission: permission, ping: result, at: now())
        connectivity = checked
        diagnostics.backendLatencyMs = checked.latencyMs
        if let problem = Self.problem(for: checked, error: result.failureValue) { return halt(problem, gen, callStop: false) }
        set(.starting)
        let status = checked.report
        Task { [weak self, backend, deviceName, appVersion] in
            do {
                let started = try await backend.start(deviceName: deviceName, appVersion: appVersion, status: status)
                guard let self else { return }
                self.queue.async { self.started(started, gen) }
            } catch {
                let e = GatewayAPI.networkError(error)
                guard let self else { return }
                self.queue.async { self.startFailed(e, gen) }
            }
        }
    }

    static func problem(for c: WaveConnectivity, error: GatewayAPIError?) -> Problem? {
        if c.signInRequired { return .signInRequired }
        if !c.pathSatisfied { return .offline }
        if let e = error {
            if e.code == "dns" { return .dns }
            if e.status == 0 { return e.code == "offline" ? .offline : .serverUnreachable }
            return .serverUnreachable
        }
        if !c.backend { return .serverUnreachable }
        if !c.banking { return .bankUnavailable }
        if !c.authentication { return .authenticUnavailable }
        if !c.localNetwork { return .noLocalNetwork }
        return nil
    }

    private func startFailed(_ e: GatewayAPIError, _ gen: Int) {
        guard gen == generation, state == .starting else { return }
        if e.needsSignIn { return halt(.signInRequired, gen, callStop: false) }
        if e.status == 423, let s = e.security {
            security = s
            return halt(s.state == .blocked ? .blocked(s) : .locked(s), gen, callStop: false)
        }
        if e.code == "local_network_off" { return halt(.localNetworkDenied, gen, callStop: false) }
        if e.isNetwork { return halt(e.code == "dns" ? .dns : .offline, gen, callStop: false) }
        halt(.serverUnreachable, gen, callStop: false)
    }

    private func started(_ s: GatewayStarted, _ gen: Int) {
        guard gen == generation, state == .starting else {
            // Turned off meanwhile: don't leave a gateway registered.
            Task { [backend] in try? await backend.stop(gatewayId: s.gatewayId) }
            return
        }
        gatewayId = s.gatewayId
        cursor = s.cursor
        security = s.security
        diagnostics.startedAt = now()
        log("gateway_started", nil, s.gatewayId)
        set(.waitingForPairing)
        startHeartbeat(gen)
        startEvents(gen, gatewayId: s.gatewayId, after: s.cursor)
    }

    // MARK: Heartbeat and events

    private func startHeartbeat(_ gen: Int) {
        heartbeatTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(options.heartbeatMs), repeating: .milliseconds(options.heartbeatMs))
        timer.setEventHandler { [weak self] in self?.beat(gen) }
        timer.resume()
        heartbeatTimer = timer
    }

    private func beat(_ gen: Int, forcePing: Bool = false) {
        guard gen == generation, state.isRunning, let gatewayId, !beatInFlight else { return }
        beatInFlight = true
        beatsSincePing += 1
        let needPing = forcePing || beatsSincePing >= options.pingEveryBeats
        if needPing { beatsSincePing = 0 }
        let status = connectivity.report
        let channel = pairing.map { p in
            GatewayChannelReport(pairingId: p.id, state: channelState ?? .connecting, rttMs: diagnostics.rttMs)
        }
        Task { [weak self, backend] in
            var ping: Result<GatewayPing, GatewayAPIError>?
            if needPing {
                do { ping = .success(try await backend.ping()) } catch { ping = .failure(GatewayAPI.networkError(error)) }
            }
            let result: Result<GatewayBeat, GatewayAPIError>
            do {
                result = .success(try await backend.heartbeat(gatewayId: gatewayId, status: status, channel: channel))
            } catch {
                result = .failure(GatewayAPI.networkError(error))
            }
            guard let self else { return }
            let checked = ping
            self.queue.async { self.beaten(result, ping: checked, gen) }
        }
    }

    private func beaten(_ result: Result<GatewayBeat, GatewayAPIError>, ping: Result<GatewayPing, GatewayAPIError>?, _ gen: Int) {
        guard gen == generation else { return }
        beatInFlight = false
        guard state.isRunning else { return }
        if let ping {
            let checked = WaveConnectivity.evaluate(path: network.current, permission: permission, ping: ping, at: now())
            if case .success = ping {
                connectivity = checked
                diagnostics.backendLatencyMs = checked.latencyMs
                // Banking stops the moment the bank or AUTHENTIC can't be reached.
                if !checked.banking { return halt(.bankUnavailable, gen) }
                if !checked.authentication { return halt(.authenticUnavailable, gen) }
                if !checked.localNetwork { return halt(.noLocalNetwork, gen) }
            } else if checked.signInRequired {
                return halt(.signInRequired, gen)
            }
        }
        switch result {
        case .success:
            missedBeats = 0
        case .failure(let e):
            if e.needsSignIn { return halt(.signInRequired, gen) }
            if e.status == 404 { return halt(.stoppedByServer(e.code), gen, callStop: false) }
            missedBeats += 1
            diagnostics.heartbeatFailures += 1
            log("heartbeat_failed \(e.code)", pairing?.id)
            if missedBeats >= options.maxMissedBeats { return halt(e.isNetwork ? .networkLost : .serverUnreachable, gen) }
        }
        publish()
    }

    private func startEvents(_ gen: Int, gatewayId: String, after start: Int64) {
        eventsTask?.cancel()
        eventsTask = Task { [weak self, backend] in
            var after = start
            while !Task.isCancelled {
                do {
                    let batch = try await backend.events(gatewayId: gatewayId, after: after)
                    after = max(after, batch.cursor, batch.events.map(\.seq).max() ?? after)
                    guard let self else { return }
                    self.queue.async { self.received(batch, gen) }
                } catch {
                    let e = GatewayAPI.networkError(error)
                    if Task.isCancelled || e.code == "cancelled" { return }
                    guard let self else { return }
                    if e.needsSignIn || e.status == 404 {
                        self.queue.async { self.halt(e.needsSignIn ? .signInRequired : .stoppedByServer(e.code), gen, callStop: false) }
                        return
                    }
                    // The heartbeat decides when the network is gone; the poll just tries again.
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        }
    }

    private func received(_ batch: GatewayEventBatch, _ gen: Int) {
        guard gen == generation, state.isRunning else { return }
        for item in batch.events where item.seq > cursor {
            cursor = item.seq
            handle(item.event, gen)
            guard gen == generation, state.isRunning else { return }
        }
        cursor = max(cursor, batch.cursor)
        publish()
    }

    private func handle(_ event: GatewayServerEvent, _ gen: Int) {
        switch event {
        case let .pair(id, attempt, name, ip, _):
            beginPairing(id: id, attempt: attempt, browserName: name, browserIP: ip, gen)
        case let .answer(id, sdp, offerId):
            guard id == pairing?.id, offerId == self.offerId, let connection, answerSDP == nil else { return }
            answerSDP = sdp
            connection.setRemoteAnswer(sdp) { [weak self, weak connection] error in
                guard let self, let connection, error != nil, connection === self.connection else { return }
                self.log("bad_answer", id)
                self.dropConnection(reason: "bad_answer")
                self.publish()
            }
        case let .bye(id, offerId):
            guard id == pairing?.id, offerId == nil || offerId == self.offerId else { return }
            dropConnection(reason: "bye")
            if state.isRunning { set(.pairing) }
        case let .active(id):
            guard id == pairing?.id else { return }
            pairing?.active = true
            log("pairing_active", id)
            updateRunningState()
        case let .ended(id, reason):
            guard id == pairing?.id else { return }
            endPairing(reason: reason)
        case let .stopped(reason):
            halt(.stoppedByServer(reason), gen, callStop: false)
        case let .security(s):
            security = s
            switch s.state {
            case .blocked: halt(.blocked(s), gen)
            case .locked: halt(.locked(s), gen)
            case .ok: break
            }
        case .unknown:
            break
        }
    }

    // MARK: Pairing and connection

    private func beginPairing(id: String, attempt: String, browserName: String, browserIP: String, _ gen: Int) {
        dropConnection(reason: "replaced")
        if storePairingId != id {
            store.discardInterrupted()
            store = WaveTransferStore(quotaBytes: inbox.quotaBytes)
            storePairingId = id
            transfers = [:]
            transferOrder = []
        }
        if attempt == "reconnect" { diagnostics.reconnects += 1 }
        pairing = Pairing(id: id, browserName: browserName, browserIP: browserIP, attempt: attempt, code: nil, active: false)
        lastEnded = nil
        channelState = .connecting
        log("pair_\(attempt)", id)
        set(.pairing)
        let offerId = WaveEncoding.randomID()
        self.offerId = offerId
        answerSDP = nil
        transport.makeConnection(queue: queue) { [weak self] result in
            guard let self, gen == self.generation, self.pairing?.id == id, self.offerId == offerId else {
                if case .success(let stale) = result { stale.close() }
                return
            }
            switch result {
            case .failure(let error):
                self.log("transport_failed \(error)", id)
                self.offerId = nil
                self.lastEnded = "transport_failed"
                self.publish()
            case .success(let connection):
                let delegate = ConnectionDelegate(gateway: self)
                connection.delegate = delegate
                self.connection = connection
                self.connectionDelegate = delegate
                self.startConnectTimer(for: connection)
                guard let gatewayId = self.gatewayId else { return }
                let sdp = connection.localSDP
                Task { [weak self, backend] in
                    do {
                        try await backend.signalOffer(gatewayId: gatewayId, pairingId: id, sdp: sdp, offerId: offerId)
                    } catch {
                        let e = GatewayAPI.networkError(error)
                        guard let self else { return }
                        self.queue.async {
                            guard gen == self.generation, self.pairing?.id == id else { return }
                            if e.needsSignIn { return self.halt(.signInRequired, gen) }
                            if e.code == "pairing_gone" { return self.endPairing(reason: "gone") }
                            self.dropConnection(reason: "signal_failed")
                            self.publish()
                        }
                    }
                }
            }
        }
    }

    private func startConnectTimer(for connection: WavePeerConnection) {
        connectTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(options.connectTimeoutMs))
        timer.setEventHandler { [weak self, weak connection] in
            guard let self, let connection, connection === self.connection, self.session == nil else { return }
            self.log("connect_timeout", self.pairing?.id)
            self.dropConnection(reason: "connect_timeout")
            self.publish()
        }
        timer.resume()
        connectTimer = timer
    }

    fileprivate func connectionOpened(_ connection: WavePeerConnection) {
        guard connection === self.connection, session == nil, let pairing else { return }
        guard let answerSDP, let localFP = WaveCrypto.sdpFingerprint(connection.localSDP),
              let remoteFP = WaveCrypto.sdpFingerprint(answerSDP) else {
            dropConnection(reason: "no_fingerprint")
            return publish()
        }
        connectTimer?.cancel()
        connectTimer = nil
        var sessionOptions = WaveSession.Options(role: .gateway, pairingId: pairing.id, deviceName: deviceName,
                                                 localFingerprint: localFP, remoteFingerprint: remoteFP)
        sessionOptions.pingIntervalMs = options.dwpPingIntervalMs
        sessionOptions.timeoutMs = options.dwpTimeoutMs
        let pairingId = pairing.id
        let session = WaveSession(options: sessionOptions, channel: PeerChannel(connection), store: store,
                                  sinkFactory: inbox.sinkFactory(), queue: queue) { [weak self, weak connection] event in
            self?.sessionEvent(event, pairingId: pairingId, connection: connection)
        }
        self.session = session
        session.start()
    }

    fileprivate func connectionText(_ connection: WavePeerConnection, _ text: String) {
        guard connection === self.connection else { return }
        session?.receiveText(text)
    }

    fileprivate func connectionBinary(_ connection: WavePeerConnection, _ data: Data) {
        guard connection === self.connection else { return }
        session?.receiveBinary(data)
    }

    fileprivate func connectionBufferLow(_ connection: WavePeerConnection) {
        guard connection === self.connection else { return }
        session?.notifyBufferLow()
    }

    fileprivate func connectionClosed(_ connection: WavePeerConnection) {
        guard connection === self.connection else { return }
        if let session { session.channelClosed() } else { dropConnection(reason: "channel_closed"); publish() }
    }

    private func sessionEvent(_ event: WaveEvent, pairingId: String, connection: WavePeerConnection?) {
        let current = connection != nil && connection === self.connection
        switch event {
        case let .ready(sas, channelBinding, _):
            guard current, let gatewayId else { return }
            pairing?.code = sas
            channelState = .open
            log("dwp_ready", pairingId)
            Task { [weak self, backend] in
                do {
                    try await backend.confirm(gatewayId: gatewayId, pairingId: pairingId, channelBinding: channelBinding)
                } catch {
                    let e = GatewayAPI.networkError(error)
                    guard let self else { return }
                    self.queue.async { self.log("confirm_failed \(e.code)", pairingId) }
                }
            }
        case let .transfer(info):
            guard pairingId == storePairingId else { return }
            record(info)
        case let .rtt(ms):
            if current { diagnostics.rttMs = Int(ms) }
        case .status:
            break
        case let .closed(reason, security, _):
            guard current else { return }
            log("dwp_closed \(reason)", pairingId)
            session = nil
            if security, let gatewayId {
                // Wrong keys or a forged message: Diraco Pay counts it as a failed attempt.
                Task { [backend] in try? await backend.report(gatewayId: gatewayId, pairingId: pairingId, kind: .keyMismatch) }
            }
            dropConnection(reason: reason)
            if state.isRunning, pairing != nil { set(.pairing) }
        }
        updateRunningState()
    }

    private func record(_ info: WaveTransferInfo) {
        let previous = transfers[info.tid]
        if previous == nil { transferOrder.append(info.tid) }
        transfers[info.tid] = info
        let finished = !info.state.isActive && (previous?.state.isActive ?? true)
        guard finished else { return }
        switch info.state {
        case .done:
            diagnostics.transfersDone += 1
            if info.direction == .outgoing { diagnostics.bytesSent += info.size } else { diagnostics.bytesReceived += info.size }
            diagnostics.lastThroughput = info.throughput
            log("transfer_done \(info.direction.rawValue) \(info.size)", storePairingId)
        case .failed, .rejected:
            diagnostics.transfersFailed += 1
            log("transfer_\(info.state.rawValue) \(info.reason ?? "")", storePairingId)
        default:
            break
        }
        if let url = temporaryFiles.removeValue(forKey: info.tid) { try? FileManager.default.removeItem(at: url) }
    }

    /// Closes the connection and its session; transfers in progress keep their data for a reconnect.
    private func dropConnection(reason: String) {
        connectTimer?.cancel()
        connectTimer = nil
        let old = connection
        connection = nil
        connectionDelegate = nil
        offerId = nil
        answerSDP = nil
        if let session {
            self.session = nil
            session.end(reason: String(reason.prefix(40)))
        }
        // After the session said goodbye on the same queue.
        if let old { queue.async { old.close() } }
        if pairing != nil { channelState = .closed }
        pairing?.code = nil
        pairing?.active = false
    }

    private func endPairing(reason: String) {
        log("pairing_ended \(reason)", pairing?.id)
        dropConnection(reason: reason)
        discardPartials(of: store)
        lastEnded = reason
        pairing = nil
        channelState = nil
        if state.isRunning { set(.waitingForPairing) }
    }

    private func updateRunningState() {
        guard state.isRunning else { return publish() }
        let busy = transfers.values.contains { $0.state.isActive && $0.state != .interrupted }
        if let pairing, pairing.active {
            set(busy ? .transferActive : .connected)
        } else if pairing != nil {
            set(.pairing)
        } else {
            set(.waitingForPairing)
        }
    }

    // MARK: Network changes and stopping

    private func pathChanged(_ path: WaveNetworkPath) {
        let previous = lastPath
        lastPath = path
        guard path != previous else { return }
        diagnostics.networkChanges += 1
        connectivity.pathSatisfied = path.satisfied
        connectivity.interfaces = path.localInterfaces
        let gen = generation
        guard state.isRunning || [.checkingConnectivity, .authenticating, .starting].contains(state) else { return publish() }
        log("network_changed satisfied=\(path.satisfied) interfaces=\(path.localInterfaces.count)")
        // Wi-Fi alone proves nothing, and a lost path means stop at once.
        if !path.satisfied { return halt(.networkLost, gen) }
        if path.localInterfaces.isEmpty { return halt(.noLocalNetwork, gen) }
        if state.isRunning {
            if let previous, previous.localInterfaces.map(\.address) != path.localInterfaces.map(\.address), connection != nil {
                // The browser can't reach the old address: drop the connection, the browser reconnects through Diraco Pay.
                dropConnection(reason: "network_changed")
                if pairing != nil { set(.pairing) }
            }
            beat(gen, forcePing: true)
        }
        publish()
    }

    /// Stops everything at once: closes the session and connection, cancels the heartbeat and event poll, and tells
    /// Diraco Pay (when it can still be reached). Partial transfers of the pairing are discarded: a new pairing starts
    /// from scratch, checked again.
    private func halt(_ reason: Problem, _ gen: Int, callStop: Bool = true) {
        guard gen == generation else { return }
        let id = gatewayId
        generation += 1
        log("gateway_halt \(Self.describe(reason))", pairing?.id, id)
        teardown(reason: Self.closeReason(reason))
        problem = reason
        if case .locked(let s) = reason { security = s }
        if case .blocked(let s) = reason { security = s }
        set(Self.state(for: reason))
        if callStop, let id { Task { [backend] in try? await backend.stop(gatewayId: id) } }
    }

    private func teardown(reason: String) {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        eventsTask?.cancel()
        eventsTask = nil
        network.stop()
        beatInFlight = false
        missedBeats = 0
        beatsSincePing = 0
        dropConnection(reason: reason)
        discardPartials(of: store)
        pairing = nil
        channelState = nil
        gatewayId = nil
    }

    /// Runs after the session's own goodbye (queued before this), which marks running transfers as interrupted:
    /// the pairing is over, so their partial data can't resume and is removed.
    private func discardPartials(of store: WaveTransferStore) {
        queue.async { [weak self] in
            store.discardInterrupted()
            guard let self, store === self.store else { return }
            for info in store.list() { self.record(info) }
            self.publish()
        }
    }

    static func state(for problem: Problem) -> State {
        switch problem {
        case .suspended: return .suspended
        case .networkLost, .offline, .dns, .stoppedByServer: return .disconnected
        default: return .error
        }
    }

    static func closeReason(_ problem: Problem) -> String {
        switch problem {
        case .suspended: return "suspended"
        case .networkLost, .offline, .dns, .noLocalNetwork: return "network_lost"
        case .signInRequired: return "signed_out"
        case .locked: return "locked"
        case .blocked: return "blocked"
        default: return "stopped"
        }
    }

    static func describe(_ problem: Problem) -> String {
        switch problem {
        case .locked: return "locked"
        case .blocked: return "blocked"
        case .stoppedByServer(let r): return "stopped_by_server:\(r)"
        case .failed(let r): return "failed:\(r)"
        default: return "\(problem)"
        }
    }

    // MARK: State and output

    private func set(_ next: State) {
        if state != next { state = next }
        publish()
    }

    private func publish() {
        diagnostics.memoryBytes = WaveMemory.footprint()
        let snapshot = makeSnapshot()
        onChange?(snapshot)
    }

    private func makeSnapshot() -> Snapshot {
        Snapshot(state: state, problem: problem, connectivity: connectivity, gatewayId: gatewayId, pairing: pairing,
                 lastEnded: lastEnded, transfers: transferOrder.compactMap { transfers[$0] }.reversed(), security: security,
                 diagnostics: diagnostics)
    }

    /// Structured log lines with the gateway and pairing as correlation ids. Never tokens, keys, SDPs or file contents.
    private func log(_ message: String, _ pairingId: String? = nil, _ gatewayId: String? = nil) {
        #if canImport(os)
        let gw = gatewayId ?? self.gatewayId ?? "-"
        let pairing = pairingId ?? "-"
        WaveLog.logger.info("\(message, privacy: .public) gw=\(gw, privacy: .public) pairing=\(pairing, privacy: .public)")
        #endif
    }
}

private final class ConnectionDelegate: WavePeerConnectionDelegate {
    weak var gateway: WirelessGateway?

    init(gateway: WirelessGateway) { self.gateway = gateway }

    func peerConnectionDidOpen(_ connection: WavePeerConnection) { gateway?.connectionOpened(connection) }
    func peerConnection(_ connection: WavePeerConnection, didReceiveText text: String) { gateway?.connectionText(connection, text) }
    func peerConnection(_ connection: WavePeerConnection, didReceiveBinary data: Data) { gateway?.connectionBinary(connection, data) }
    func peerConnectionBufferLow(_ connection: WavePeerConnection) { gateway?.connectionBufferLow(connection) }
    func peerConnectionDidClose(_ connection: WavePeerConnection) { gateway?.connectionClosed(connection) }
}

#if canImport(os)
enum WaveLog {
    static let logger = Logger(subsystem: "com.diraco.diro", category: "wireless-gateway")
}
#endif

extension Result {
    var failureValue: Failure? {
        if case .failure(let e) = self { return e }
        return nil
    }
}
