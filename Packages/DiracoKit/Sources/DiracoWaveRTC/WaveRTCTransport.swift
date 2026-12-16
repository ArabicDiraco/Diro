import Foundation
import DiracoWave
import WebRTC

/// The Wireless Gateway's link to the browser: a WebRTC data channel, straight between the iPhone and the computer
/// on the same Wi-Fi or the iPhone's Personal Hotspot.
///
/// - No STUN or TURN servers: only host candidates, so the traffic never leaves the local network and no relay sees
///   it. Cellular interfaces are left out (`lowCost`), so the carrier address is never offered.
/// - The phone makes the offer and waits for its candidates before handing it over (no trickle ICE): Diraco Pay
///   forwards exactly one offer and one answer.
/// - DTLS encrypts the channel; DWP/1 on top binds the session to both DTLS fingerprints and to the pairing the person
///   approved in AUTHENTIC, so a swapped offer or answer is caught (key mismatch).
///
/// Uses the WebRTC build published as the Swift package github.com/stasel/WebRTC (BSD 3-Clause; see the README).
public final class WaveRTCTransport: WaveTransportFactory {
    private static let factory: RTCPeerConnectionFactory = {
        _ = RTCInitializeSSL()
        return RTCPeerConnectionFactory()
    }()

    private let gatherTimeout: TimeInterval

    /// - Parameter gatherTimeout: how long to wait for local candidates before the offer goes out.
    public init(gatherTimeout: TimeInterval = 3) {
        self.gatherTimeout = gatherTimeout
    }

    public func makeConnection(queue: DispatchQueue, completion: @escaping (Result<WavePeerConnection, Error>) -> Void) {
        let connection = WaveRTCConnection(queue: queue)
        connection.prepare(factory: Self.factory, gatherTimeout: gatherTimeout) { result in
            queue.async { completion(result) }
        }
    }
}

public struct WaveRTCError: Error, CustomStringConvertible, Equatable {
    public let code: String
    public var description: String { code }
}

/// One peer connection with one ordered data channel, "dwp/1". Every delegate call arrives on `queue`.
final class WaveRTCConnection: NSObject, WavePeerConnection {
    static let channelLabel = "dwp/1"
    /// Below this, the sender may queue more (the session keeps at most about 1 MiB in flight).
    static let lowWater: UInt64 = 256 * 1024

    private let queue: DispatchQueue
    private let lock = NSLock()
    private var peerConnection: RTCPeerConnection?
    private var dataChannel: RTCDataChannel?
    private var sdp = ""
    private var closed = false
    private var opened = false
    private var gatherDone: (() -> Void)?
    private var pendingFinish: ((Result<WavePeerConnection, Error>) -> Void)?

    weak var delegate: WavePeerConnectionDelegate?

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    var localSDP: String {
        lock.lock()
        defer { lock.unlock() }
        return sdp
    }

    var bufferedAmount: UInt64 { currentChannel?.bufferedAmount ?? 0 }

    private var currentChannel: RTCDataChannel? {
        lock.lock()
        defer { lock.unlock() }
        return closed ? nil : dataChannel
    }

    // MARK: Offer

    /// Creates the connection and its channel, makes the offer and waits for the local candidates. Strong references
    /// below keep the connection alive until `completion` has run (WebRTC holds its delegates weakly).
    func prepare(factory: RTCPeerConnectionFactory, gatherTimeout: TimeInterval,
                 completion: @escaping (Result<WavePeerConnection, Error>) -> Void) {
        let config = RTCConfiguration()
        config.iceServers = []
        config.continualGatheringPolicy = .gatherOnce
        config.candidateNetworkPolicy = .lowCost
        config.bundlePolicy = .maxBundle
        config.rtcpMuxPolicy = .require
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let created: RTCPeerConnection? = factory.peerConnection(with: config, constraints: constraints, delegate: self)
        guard let pc = created else { return completion(.failure(WaveRTCError(code: "peer_connection"))) }

        let channelConfig = RTCDataChannelConfiguration()
        channelConfig.isOrdered = true
        let made: RTCDataChannel? = pc.dataChannel(forLabel: Self.channelLabel, configuration: channelConfig)
        guard let channel = made else {
            pc.close()
            return completion(.failure(WaveRTCError(code: "data_channel")))
        }
        channel.delegate = self

        let once = Once()
        let finish: (Result<WavePeerConnection, Error>) -> Void = { result in
            guard once.claim() else { return }
            self.lock.lock()
            self.pendingFinish = nil
            self.lock.unlock()
            if case .failure = result { self.close() }
            completion(result)
        }
        lock.lock()
        peerConnection = pc
        dataChannel = channel
        pendingFinish = finish
        lock.unlock()

        pc.offer(for: constraints) { offer, error in
            guard let offer, error == nil else { return finish(.failure(WaveRTCError(code: "offer"))) }
            pc.setLocalDescription(offer) { error in
                if error != nil { return finish(.failure(WaveRTCError(code: "local_description"))) }
                let ready: () -> Void = {
                    let full = pc.localDescription?.sdp ?? offer.sdp
                    // Without a single local candidate the browser could never reach the phone.
                    guard full.contains("a=candidate:") else { return finish(.failure(WaveRTCError(code: "no_local_candidates"))) }
                    self.lock.lock()
                    self.sdp = full
                    self.lock.unlock()
                    finish(.success(self))
                }
                self.lock.lock()
                let complete = pc.iceGatheringState == .complete
                if !complete { self.gatherDone = ready }
                self.lock.unlock()
                if complete { return ready() }
                DispatchQueue.global().asyncAfter(deadline: .now() + gatherTimeout) {
                    self.lock.lock()
                    let pending = self.gatherDone
                    self.gatherDone = nil
                    self.lock.unlock()
                    pending?()
                }
            }
        }
    }

    func setRemoteAnswer(_ sdp: String, completion: @escaping (Error?) -> Void) {
        lock.lock()
        let pc = closed ? nil : peerConnection
        lock.unlock()
        guard let pc else { return queue.async { completion(WaveRTCError(code: "closed")) } }
        pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp)) { [queue] error in
            queue.async { completion(error) }
        }
    }

    // MARK: Sending

    func sendText(_ text: String) { send(Data(text.utf8), binary: false) }

    func sendBinary(_ data: Data) { send(data, binary: true) }

    private func send(_ data: Data, binary: Bool) {
        guard let channel = currentChannel, channel.readyState == .open else { return }
        // false: the channel is closing or its buffer overflowed; the session can't continue on it.
        if !channel.sendData(RTCDataBuffer(data: data, isBinary: binary)) { closeFromRemote() }
    }

    func close() {
        lock.lock()
        guard !closed else { return lock.unlock() }
        closed = true
        let channel = dataChannel
        let pc = peerConnection
        dataChannel = nil
        peerConnection = nil
        gatherDone = nil
        let pending = pendingFinish
        pendingFinish = nil
        lock.unlock()
        channel?.delegate = nil
        channel?.close()
        pc?.close()
        // Closed before the offer was ready: the gateway still gets its answer.
        pending?(.failure(WaveRTCError(code: "closed")))
    }

    /// The link went away under us: tell the gateway once, then release WebRTC.
    private func closeFromRemote() {
        lock.lock()
        let wasClosed = closed
        lock.unlock()
        guard !wasClosed else { return }
        close()
        queue.async { [weak self] in
            guard let self else { return }
            self.delegate?.peerConnectionDidClose(self)
        }
    }

    private func onQueue(_ body: @escaping (WaveRTCConnection, WavePeerConnectionDelegate) -> Void) {
        queue.async { [weak self] in
            guard let self, let delegate = self.delegate else { return }
            self.lock.lock()
            let isClosed = self.closed
            self.lock.unlock()
            if !isClosed { body(self, delegate) }
        }
    }
}

// MARK: WebRTC callbacks (on WebRTC's signalling thread)

extension WaveRTCConnection: RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        switch dataChannel.readyState {
        case .open:
            lock.lock()
            let first = !opened && !closed
            opened = true
            lock.unlock()
            if first { onQueue { connection, delegate in delegate.peerConnectionDidOpen(connection) } }
        case .closed:
            closeFromRemote()
        default:
            break
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let data = buffer.data
        if buffer.isBinary {
            onQueue { connection, delegate in delegate.peerConnection(connection, didReceiveBinary: data) }
        } else if let text = String(data: data, encoding: .utf8) {
            onQueue { connection, delegate in delegate.peerConnection(connection, didReceiveText: text) }
        } else {
            // DWP text is always UTF-8; anything else is a broken peer.
            closeFromRemote()
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didChangeBufferedAmount amount: UInt64) {
        // `amount` is the previous value; the channel has the current one.
        guard dataChannel.bufferedAmount <= Self.lowWater else { return }
        onQueue { connection, delegate in delegate.peerConnectionBufferLow(connection) }
    }
}

extension WaveRTCConnection: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        // "disconnected" can recover on its own; "failed" and "closed" can't.
        if newState == .failed || newState == .closed { closeFromRemote() }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        guard newState == .complete else { return }
        lock.lock()
        let pending = gatherDone
        gatherDone = nil
        lock.unlock()
        pending?()
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        // The phone opens the only channel; one the browser opens is not part of DWP/1.
        dataChannel.close()
    }
}

/// Lets exactly one caller through.
private final class Once {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
