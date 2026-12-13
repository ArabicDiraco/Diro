import Foundation

/// What a screen shows while it gets its data.
public enum LoadState: Equatable, Sendable {
    /// Sample data, no backend.
    case sandbox
    case loading
    case loaded(Date)
    /// No network: what's shown is from `since` (nil: nothing loaded yet).
    case offline(since: Date?)
    case failed(String)

    public var isBusy: Bool { self == .loading }

    /// "Updated 3 min ago", "Offline · last updated 10:42", "Couldn't update: …"
    public func caption(now: Date = Date()) -> String? {
        switch self {
        case .sandbox: return nil
        case .loading: return "Updating…"
        case .loaded(let d):
            let minutes = Int(now.timeIntervalSince(d) / 60)
            return minutes < 1 ? "Up to date" : "Updated \(minutes) min ago"
        case .offline(let since):
            guard let since = since else { return "You're offline" }
            let f = DateFormatter()
            f.timeStyle = .short
            f.dateStyle = .none
            return "You're offline · last updated \(f.string(from: since))"
        case .failed(let message): return "Couldn't update: \(message)"
        }
    }
}

/// Retry waits: 2, 4, 8… seconds, at most a minute.
public enum Backoff {
    public static func delay(attempt: Int) -> TimeInterval { min(60, pow(2, Double(max(1, attempt)))) }
}
