#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public enum WaveTransferState: String, Sendable {
    case hashing, queued, offered, sending, receiving, verifying, done, failed, rejected, cancelled, interrupted

    public var isActive: Bool {
        switch self {
        case .hashing, .queued, .offered, .sending, .receiving, .verifying, .interrupted: return true
        default: return false
        }
    }
}

public struct WaveTransferInfo: Equatable, Sendable {
    public enum Direction: String, Sendable { case outgoing = "out", incoming = "in" }

    public var tid: String
    public var direction: Direction
    public var name: String
    public var size: Int64
    public var mime: String
    public var sha256: String
    /// Bytes the receiver has confirmed (outgoing) or written (incoming).
    public var bytes: Int64
    public var state: WaveTransferState
    public var reason: String?
    public var startedAt: Int64
    public var finishedAt: Int64?
    /// Average bytes per second over the transfer, once finished.
    public var throughput: Int64?
    /// Where a received file was stored, once verified (files written to disk).
    public var fileURL: URL?

    public var progress: Double { size > 0 ? min(1, Double(bytes) / Double(size)) : 0 }
}

/// A file to send, read in pieces so large files never sit in memory whole.
public protocol WaveByteSource: AnyObject {
    var size: Int64 { get }
    func read(offset: Int64, length: Int) throws -> Data
}

/// Where received bytes go.
public protocol WaveByteSink: AnyObject {
    func write(_ chunk: Data) throws
    /// Called after the hash and type checks passed. Returns where the finished file is, if on disk.
    func finish() throws -> URL?
    func discard()
}

public struct WaveIncomingMeta: Sendable {
    public let tid: String
    public let name: String
    public let size: Int64
    public let mime: String
}

public typealias WaveSinkFactory = (WaveIncomingMeta) throws -> WaveByteSink

/// Bytes in memory (tests, small exports).
public final class WaveMemorySource: WaveByteSource {
    public let data: Data
    public init(_ data: Data) { self.data = data }
    public var size: Int64 { Int64(data.count) }
    public func read(offset: Int64, length: Int) throws -> Data {
        let start = Int(offset)
        let end = min(data.count, start + length)
        guard start >= 0, start <= end else { return Data() }
        return data.subdata(in: start..<end)
    }
}

/// A file on disk, read with a file handle (security-scoped files must be opened by the caller first).
public final class WaveFileSource: WaveByteSource {
    public let url: URL
    public let size: Int64
    private let handle: FileHandle
    private let lock = NSLock()

    public init(url: URL) throws {
        self.url = url
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        handle = try FileHandle(forReadingFrom: url)
    }

    deinit { try? handle.close() }

    public func read(offset: Int64, length: Int) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        try handle.seek(toOffset: UInt64(offset))
        return try handle.read(upToCount: length) ?? Data()
    }
}

/// Collects received bytes in memory (tests).
public final class WaveMemorySink: WaveByteSink {
    public private(set) var data = Data()
    public private(set) var finished = false
    public private(set) var discarded = false
    public init() {}
    public func write(_ chunk: Data) throws { data.append(chunk) }
    public func finish() throws -> URL? { finished = true; return nil }
    public func discard() { discarded = true; data = Data() }
}

/// Writes a received file into `folder/.partial`, then moves it into `folder` once verified. On iOS the files
/// get complete file protection: unreadable while the iPhone is locked.
public final class WaveFileSink: WaveByteSink {
    public let partialURL: URL
    public let folder: URL
    public let name: String
    private var handle: FileHandle?

    public init(folder: URL, tid: String, name: String) throws {
        self.folder = folder
        self.name = name
        let partial = folder.appendingPathComponent(".partial", isDirectory: true)
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        partialURL = partial.appendingPathComponent(tid)
        var attributes: [FileAttributeKey: Any] = [:]
        #if os(iOS)
        attributes[.protectionKey] = FileProtectionType.complete
        #endif
        guard FileManager.default.createFile(atPath: partialURL.path, contents: nil, attributes: attributes) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: partialURL)
    }

    public func write(_ chunk: Data) throws {
        guard let handle else { throw CocoaError(.fileWriteUnknown) }
        try handle.write(contentsOf: chunk)
    }

    public func finish() throws -> URL? {
        try handle?.synchronize()
        try handle?.close()
        handle = nil
        let target = Self.uniqueURL(in: folder, name: name)
        try FileManager.default.moveItem(at: partialURL, to: target)
        return target
    }

    public func discard() {
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: partialURL)
    }

    /// "Statement.pdf", then "Statement 2.pdf", "Statement 3.pdf", …
    static func uniqueURL(in folder: URL, name: String) -> URL {
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}

final class WaveOutgoing {
    var info: WaveTransferInfo
    let source: WaveByteSource
    /// Next byte to send.
    var offset: Int64 = 0

    init(info: WaveTransferInfo, source: WaveByteSource) {
        self.info = info
        self.source = source
    }
}

final class WaveIncoming {
    var info: WaveTransferInfo
    let sink: WaveByteSink
    var hasher = SHA256()
    var head = Data()
    var sinceAck = 0
    var result: URL?

    init(info: WaveTransferInfo, sink: WaveByteSink) {
        self.info = info
        self.sink = sink
    }
}

/// Transfer bookkeeping that outlives one DWP connection, so a file can resume after a reconnect: the sender
/// keeps its source and hash, the receiver keeps its partial data, running hash and first bytes.
/// Used only on its session's queue.
public final class WaveTransferStore {
    public let quotaBytes: Int64
    var outgoing: [String: WaveOutgoing] = [:]
    var outgoingOrder: [String] = []
    var incoming: [String: WaveIncoming] = [:]
    /// SHA-256 of files already received, for duplicate detection.
    var receivedHashes = Set<String>()

    public init(quotaBytes: Int64 = 500 * 1024 * 1024) { self.quotaBytes = quotaBytes }

    /// Bytes taken by received files and partial files.
    public func usedBytes() -> Int64 {
        incoming.values.reduce(0) { sum, t in
            (t.info.state == .done || t.info.state.isActive) ? sum + t.info.size : sum
        }
    }

    public func quotaLeft() -> Int64 { max(0, quotaBytes - usedBytes()) }

    public func list() -> [WaveTransferInfo] {
        (outgoing.values.map(\.info) + incoming.values.map(\.info)).sorted { $0.startedAt > $1.startedAt }
    }

    func addOutgoing(_ t: WaveOutgoing) {
        outgoing[t.info.tid] = t
        outgoingOrder.append(t.info.tid)
    }

    var orderedOutgoing: [WaveOutgoing] { outgoingOrder.compactMap { outgoing[$0] } }

    /// Marks everything still running as interrupted (connection lost); partial data is kept for resume.
    func interruptAll() -> [WaveTransferInfo] {
        var changed: [WaveTransferInfo] = []
        for t in orderedOutgoing where t.info.state.isActive && t.info.state != .hashing {
            t.info.state = .interrupted
            changed.append(t.info)
        }
        for t in incoming.values where t.info.state.isActive && t.info.state != .hashing {
            t.info.state = .interrupted
            changed.append(t.info)
        }
        return changed
    }

    /// Drops partial data that can no longer resume (the pairing ended for good).
    public func discardInterrupted() {
        for t in incoming.values where t.info.state == .interrupted {
            t.sink.discard()
            t.info.state = .failed
            t.info.reason = "interrupted"
        }
        for t in outgoing.values where t.info.state == .interrupted {
            t.info.state = .failed
            t.info.reason = "interrupted"
        }
    }

    /// Where a received file was stored, once verified.
    public func receivedFile(_ tid: String) -> URL? { incoming[tid]?.result }
}
