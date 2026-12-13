import Foundation

/// One key per confirm screen. The same key twice means "the same payment": do it once, then return the first result.
/// The backend does the same with the `Idempotency-Key` header; this guards the phone (double taps, retries in flight).
public final class IdempotencyRegistry<Result>: @unchecked Sendable {
    private var results: [UUID: Result] = [:]
    private var inFlight = Set<UUID>()
    private let lock = NSLock()

    public init() {}

    public enum Claim { case proceed, inFlight, done(Result) }

    /// Call before starting. `.proceed` means go; otherwise don't start again.
    public func claim(_ key: UUID) -> Claim {
        lock.lock(); defer { lock.unlock() }
        if let r = results[key] { return .done(r) }
        if inFlight.contains(key) { return .inFlight }
        inFlight.insert(key)
        return .proceed
    }

    /// The work succeeded: remember the result.
    public func finish(_ key: UUID, _ result: Result) {
        lock.lock(); defer { lock.unlock() }
        inFlight.remove(key)
        results[key] = result
    }

    /// The work failed before anything was booked: the same key may try again.
    public func release(_ key: UUID) {
        lock.lock(); defer { lock.unlock() }
        inFlight.remove(key)
    }
}
