import Synchronization

/// Asks a Deep read to stop early. The Findings so far are still combined into a (partial) Answer;
/// plain Task cancellation can't do that, because it would cancel the combining step too.
public final class StopReading: Sendable {
    private let requested = Mutex(false)
    public init() {}
    public func request() { requested.withLock { $0 = true } }
    public var isRequested: Bool { requested.withLock { $0 } }
}
