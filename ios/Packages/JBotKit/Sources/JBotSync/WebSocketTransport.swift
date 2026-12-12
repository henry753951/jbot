import Foundation
import JBotContracts

/// `SyncTransport` over `URLSessionWebSocketTask`.
public struct WebSocketTransport: SyncTransport {
    private let session: URLSession
    private let openTimeout: Duration

    public init(session: URLSession = .shared, openTimeout: Duration = .seconds(5)) {
        self.session = session
        self.openTimeout = openTimeout
    }

    public func connect(to endpoint: HubEndpoint) async throws -> any SyncConnection {
        let task = session.webSocketTask(with: endpoint.url)
        task.resume()
        do {
            try await waitUntilOpen(task)
        } catch {
            task.cancel(with: .goingAway, reason: nil)
            throw error
        }
        return WebSocketConnection(task: task)
    }

    /// A ping completes only after the handshake, so its pong confirms the hub is
    /// reachable without relying on the first data frame.
    private func waitUntilOpen(_ task: URLSessionWebSocketTask) async throws {
        try await withThrowingTaskGroup { group in
            group.addTask { try await task.ping() }
            group.addTask {
                try await Task.sleep(for: openTimeout)
                throw SyncError.openTimedOut
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }
}

private final class WebSocketConnection: SyncConnection {
    let incoming: AsyncThrowingStream<Data, any Error>
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
        incoming = AsyncThrowingStream { continuation in
            let reader = Task {
                do {
                    while true {
                        switch try await task.receive() {
                        case let .data(data):
                            continuation.yield(data)
                        case .string:
                            throw SyncError.unexpectedTextMessage
                        @unknown default:
                            throw SyncError.unexpectedTextMessage
                        }
                    }
                } catch {
                    continuation.finish(throwing: Self.refusal(of: task) ?? error)
                }
            }
            continuation.onTermination = { _ in
                reader.cancel()
                task.cancel(with: .goingAway, reason: nil)
            }
        }
    }

    func send(_ message: Data) async throws {
        try await task.send(.data(message))
    }

    /// The hub's refusal, if it closed the connection with one. Application
    /// close codes are not among `CloseCode`'s cases but keep their raw value.
    private static func refusal(of task: URLSessionWebSocketTask) -> SyncError? {
        guard task.closeCode.rawValue == JBCloseCode.tokenRejected.rawValue else { return nil }
        let reason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return .tokenRejected(reason: reason)
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
    }
}

private extension URLSessionWebSocketTask {
    func ping() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                sendPing { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
        } onCancel: {
            cancel(with: .goingAway, reason: nil)
        }
    }
}
