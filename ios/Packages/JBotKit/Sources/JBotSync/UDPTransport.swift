import Foundation
import Network

/// `DatagramTransport` over a connected UDP socket.
public struct UDPTransport: DatagramTransport {
    public init() {}

    public func connect(host: String, port: Int) async throws -> any SyncConnection {
        guard let port = UInt16(exactly: port).flatMap(NWEndpoint.Port.init(rawValue:)), port != .any else {
            throw SyncError.invalidDatagramPort
        }
        let connection = NetworkConnection(to: .hostPort(host: NWEndpoint.Host(host), port: port)) { UDP() }
        return UDPConnection(connection)
    }
}

/// The socket closes when the last reference to the `NetworkConnection` goes,
/// so `close()` ends the reader and the owner drops this object.
private final class UDPConnection: SyncConnection {
    let incoming: AsyncThrowingStream<Data, any Error>
    private let connection: NetworkConnection<UDP>
    private let continuation: AsyncThrowingStream<Data, any Error>.Continuation

    init(_ connection: NetworkConnection<UDP>) {
        self.connection = connection
        let (incoming, continuation) = AsyncThrowingStream.makeStream(of: Data.self)
        self.incoming = incoming
        self.continuation = continuation
        let reader = Task {
            do {
                while !Task.isCancelled {
                    try await continuation.yield(connection.receive().content)
                }
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in reader.cancel() }
    }

    func send(_ message: Data) async throws {
        try await connection.send(message)
    }

    func close() {
        continuation.finish()
    }
}
