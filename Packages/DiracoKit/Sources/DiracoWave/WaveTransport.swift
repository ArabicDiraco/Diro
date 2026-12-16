import Foundation

/// The callbacks of one peer connection's data channel. A transport calls them on the queue it was given, in
/// the order the channel delivered the messages.
public protocol WavePeerConnectionDelegate: AnyObject {
    func peerConnectionDidOpen(_ connection: WavePeerConnection)
    func peerConnection(_ connection: WavePeerConnection, didReceiveText text: String)
    func peerConnection(_ connection: WavePeerConnection, didReceiveBinary data: Data)
    func peerConnectionBufferLow(_ connection: WavePeerConnection)
    func peerConnectionDidClose(_ connection: WavePeerConnection)
}

/// One WebRTC peer connection with the ordered data channel "dwp/1". The iPhone makes the offer, the browser
/// answers. Only host candidates are gathered: the browser must be on the same Wi-Fi or on the iPhone's Personal
/// Hotspot, and no relay server ever sees the traffic.
public protocol WavePeerConnection: AnyObject {
    /// The offer with its ICE candidates and the DTLS fingerprint of this side.
    var localSDP: String { get }
    var delegate: WavePeerConnectionDelegate? { get set }
    func setRemoteAnswer(_ sdp: String, completion: @escaping (Error?) -> Void)
    func sendText(_ text: String)
    func sendBinary(_ data: Data)
    /// Bytes queued in the data channel and not yet sent.
    var bufferedAmount: UInt64 { get }
    func close()
}

/// Makes peer connections; the app uses WebRTC (DiracoWaveRTC), tests use memory pipes.
public protocol WaveTransportFactory: AnyObject {
    /// Creates a connection and its offer. `queue` is where the delegate is called and where `completion` runs.
    func makeConnection(queue: DispatchQueue, completion: @escaping (Result<WavePeerConnection, Error>) -> Void)
}

/// Adapts a peer connection to the session's channel.
final class PeerChannel: WaveChannel {
    private weak var connection: WavePeerConnection?

    init(_ connection: WavePeerConnection) { self.connection = connection }

    func sendText(_ text: String) { connection?.sendText(text) }
    func sendBinary(_ data: Data) { connection?.sendBinary(data) }
    func close() { connection?.close() }
    var bufferedAmount: UInt64 { connection?.bufferedAmount ?? 0 }
}

/// Is Local Network access allowed for the app (iOS: Settings › Privacy & Security › Local Network)?
public enum LocalNetworkPermission: String, Sendable { case unknown, granted, denied }

public protocol WaveLocalNetworkAuthorizer: AnyObject {
    /// Checks Local Network access; the first time, iOS asks the person. Calls back on any queue.
    func request(completion: @escaping (LocalNetworkPermission) -> Void)
}

/// The iPhone's network path as the system reports it.
public struct WaveNetworkPath: Equatable, Sendable {
    /// Some route to the internet exists (it may still not work: the gateway verifies that separately).
    public var satisfied: Bool
    /// Wi-Fi or Personal Hotspot addresses a browser nearby can reach.
    public var localInterfaces: [LocalInterface]

    public init(satisfied: Bool, localInterfaces: [LocalInterface]) {
        self.satisfied = satisfied
        self.localInterfaces = localInterfaces
    }
}

public protocol WaveNetworkObserver: AnyObject {
    var current: WaveNetworkPath { get }
    /// Reports every change of path, on any queue, until `stop()`.
    func start(_ onChange: @escaping (WaveNetworkPath) -> Void)
    func stop()
}
