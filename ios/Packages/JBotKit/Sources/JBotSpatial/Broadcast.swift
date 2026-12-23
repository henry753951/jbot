import Foundation
import Synchronization

/// Fans values out to any number of `AsyncStream`s. Each stream keeps only its
/// newest unread value, so a slow consumer skips ahead instead of queueing.
final class Broadcast<Element: Sendable>: Sendable {
    private struct State {
        var continuations: [UUID: AsyncStream<Element>.Continuation] = [:]
        var isPaused = false
    }

    private let state = Mutex(State())

    /// Whether producing a value is worth the work: someone listens and the
    /// broadcast is not paused.
    var wantsValues: Bool {
        state.withLock { !$0.isPaused && !$0.continuations.isEmpty }
    }

    /// While paused, values are dropped; streams stay open and carry on after.
    var isPaused: Bool {
        get { state.withLock(\.isPaused) }
        set { state.withLock { $0.isPaused = newValue } }
    }

    func stream() -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream.makeStream(of: Element.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        state.withLock { $0.continuations[id] = continuation }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.continuations.removeValue(forKey: id) }
        }
        return stream
    }

    func yield(_ value: Element) {
        for continuation in state.withLock({ $0.isPaused ? [] : Array($0.continuations.values) }) {
            continuation.yield(value)
        }
    }
}
