import Foundation

/// Opens message connections to the hub. `WebSocketTransport` is the production
/// implementation; tests supply an in-memory one.
public protocol SyncTransport: Sendable {
    /// Returns once the connection is open and ready to send.
    func connect(to endpoint: HubEndpoint) async throws -> any SyncConnection
}

/// Opens the hub's datagram channel for `stream` topics. `UDPTransport` is the
/// production implementation; tests supply an in-memory one.
public protocol DatagramTransport: Sendable {
    /// Each message on the returned connection is one datagram: delivery is
    /// unreliable and unordered, and an unreachable hub may only surface as a
    /// failed send or receive.
    func connect(host: String, port: Int) async throws -> any SyncConnection
}

/// One open connection carrying whole binary messages, each a serialized `JBFrame`.
public protocol SyncConnection: Sendable {
    /// Messages from the hub. Finishes when the hub closes the connection and
    /// throws when the connection fails.
    var incoming: AsyncThrowingStream<Data, any Error> { get }

    func send(_ message: Data) async throws

    func close()
}

public enum SyncError: Error, Equatable, LocalizedError {
    case openTimedOut
    case closedByHub
    case unexpectedTextMessage
    case invalidDatagramPort
    case hubStoppedResponding
    /// The hub closed the connection with `JBCloseCode.tokenRejected`: the
    /// access token was missing or wrong. Retrying with it would fail again.
    case tokenRejected(reason: String)

    public var errorDescription: String? {
        switch self {
        case .openTimedOut: "The hub did not respond in time."
        case .closedByHub: "The hub closed the connection."
        case .unexpectedTextMessage: "The hub sent a text message; the sync protocol is binary only."
        case .invalidDatagramPort: "The hub announced an invalid UDP port."
        case .hubStoppedResponding: "The hub stopped responding."
        case let .tokenRejected(reason): reason
        }
    }
}
