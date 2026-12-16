import Foundation

/// The only folder DIRACO WAVE writes to on the iPhone: files received from the browser. Nothing else of the
/// iPhone's storage is reachable from the browser, and nothing is uploaded anywhere: files go straight from the
/// browser to this folder over the local network.
public final class WaveInbox {
    public struct File: Equatable, Sendable {
        public var url: URL
        public var name: String
        public var size: Int64
        public var date: Date
    }

    public struct QuotaExceeded: Error {}

    public let folder: URL
    /// Received files and partial files together stay below this.
    public let quotaBytes: Int64
    private let fileManager = FileManager.default

    public init(folder: URL, quotaBytes: Int64 = 500 * 1024 * 1024) {
        self.folder = folder
        self.quotaBytes = quotaBytes
    }

    /// Application Support/Wireless Inbox, kept out of backups.
    public static func standard() -> WaveInbox {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return WaveInbox(folder: base.appendingPathComponent("Wireless Inbox", isDirectory: true))
    }

    public func prepare() throws {
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS) || os(macOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = folder
        try? url.setResourceValues(values)
        #endif
    }

    /// A sink for each accepted file; refuses (the sender sees "quota") when the inbox would grow past the quota.
    public func sinkFactory() -> WaveSinkFactory {
        { [weak self] meta in
            guard let self else { throw QuotaExceeded() }
            try self.prepare()
            guard self.usedBytes() + meta.size <= self.quotaBytes else { throw QuotaExceeded() }
            return try WaveFileSink(folder: self.folder, tid: meta.tid, name: meta.name)
        }
    }

    /// Received files, newest first.
    public func files() -> [File] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { url -> File? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
            return File(url: url, name: url.lastPathComponent, size: Int64(values.fileSize ?? 0),
                        date: values.contentModificationDate ?? Date.distantPast)
        }.sorted { $0.date > $1.date }
    }

    public func delete(_ file: File) throws {
        guard file.url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else { return }
        try fileManager.removeItem(at: file.url)
    }

    /// Bytes used by received and partial files.
    public func usedBytes() -> Int64 {
        files().reduce(0) { $0 + $1.size } + partialFiles().reduce(0) { $0 + $1.size }
    }

    /// Removes partial files older than `age` (left behind when the app was closed mid-transfer).
    @discardableResult
    public func cleanPartials(olderThan age: TimeInterval, now: Date = Date()) -> Int {
        var removed = 0
        for file in partialFiles() where now.timeIntervalSince(file.date) > age {
            if (try? fileManager.removeItem(at: file.url)) != nil { removed += 1 }
        }
        return removed
    }

    private func partialFiles() -> [File] {
        let partial = folder.appendingPathComponent(".partial", isDirectory: true)
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? fileManager.contentsOfDirectory(at: partial, includingPropertiesForKeys: keys)) ?? []
        return urls.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return File(url: url, name: url.lastPathComponent, size: Int64(values?.fileSize ?? 0),
                        date: values?.contentModificationDate ?? Date.distantPast)
        }
    }
}
