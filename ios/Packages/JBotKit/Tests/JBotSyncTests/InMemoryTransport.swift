import Foundation
import JBotContracts
import JBotSync
import Synchronization

/// Connects the client to in-process hub peers instead of a socket.
final class InMemoryTransport: SyncTransport {
    /// The hub side of every accepted connection, in order.
    let peers: AsyncStream<HubPeer>
    private let acceptor: AsyncStream<HubPeer>.Continuation
    private let refusals = Mutex(0)
    private let attempts = Mutex(0)

    init() {
        (peers, acceptor) = AsyncStream.makeStream(of: HubPeer.self)
    }

    var connectAttempts: Int {
        attempts.withLock { $0 }
    }

    func refuseConnections(_ count: Int) {
        refusals.withLock { $0 = count }
    }

    func connect(to _: HubEndpoint) async throws -> any SyncConnection {
        attempts.withLock { $0 += 1 }
        let refused = refusals.withLock { remaining in
            guard remaining > 0 else { return false }
            remaining -= 1
            return true
        }
        if refused {
            throw URLError(.cannotConnectToHost)
        }
        let (connection, peer) = InMemoryConnection.pair()
        acceptor.yield(peer)
        return connection
    }
}

/// Plays the hub's UDP socket: every channel the client opens becomes a peer.
final class InMemoryDatagramTransport: DatagramTransport {
    let peers: AsyncStream<HubPeer>
    private let acceptor: AsyncStream<HubPeer>.Continuation
    private let refusing = Mutex(false)
    private let addresses = Mutex<[String]>([])

    init() {
        (peers, acceptor) = AsyncStream.makeStream(of: HubPeer.self)
    }

    /// `host:port` of every channel the client tried to open, in order.
    var connectAttempts: [String] {
        addresses.withLock { $0 }
    }

    func refuseConnections(_ refuse: Bool) {
        refusing.withLock { $0 = refuse }
    }

    func connect(host: String, port: Int) async throws -> any SyncConnection {
        addresses.withLock { $0.append("\(host):\(port)") }
        if refusing.withLock({ $0 }) {
            throw URLError(.cannotConnectToHost)
        }
        let (connection, peer) = InMemoryConnection.pair()
        acceptor.yield(peer)
        return connection
    }
}

private struct InMemoryConnection: SyncConnection {
    let incoming: AsyncThrowingStream<Data, any Error>
    let outgoing: AsyncThrowingStream<Data, any Error>.Continuation

    static func pair() -> (InMemoryConnection, HubPeer) {
        let (toHub, toHubContinuation) = AsyncThrowingStream.makeStream(of: Data.self)
        let (toClient, toClientContinuation) = AsyncThrowingStream.makeStream(of: Data.self)
        return (
            InMemoryConnection(incoming: toClient, outgoing: toHubContinuation),
            HubPeer(incoming: toHub, outgoing: toClientContinuation),
        )
    }

    func send(_ message: Data) async throws {
        outgoing.yield(message)
    }

    func close() {
        outgoing.finish()
    }
}

/// Plays the hub on one connection. Answers `TimeSync` requests as the hub would,
/// with its clock `clockOffset` ahead of the local one.
actor HubPeer {
    private var incoming: AsyncThrowingStream<Data, any Error>.AsyncIterator
    private let outgoing: AsyncThrowingStream<Data, any Error>.Continuation
    private var clockOffset = Duration.zero

    init(incoming: AsyncThrowingStream<Data, any Error>, outgoing: AsyncThrowingStream<Data, any Error>.Continuation) {
        self.incoming = incoming.makeAsyncIterator()
        self.outgoing = outgoing
    }

    func setClockOffset(_ offset: Duration) {
        clockOffset = offset
    }

    /// The next frame from the client other than `TimeSync`, or nil once the
    /// client closed the connection.
    func nextFrame() async throws -> JBFrame? {
        try await next { frame in
            if case .timeSync = frame.body { return nil }
            return frame
        }
    }

    /// The next `TimeSync` request from the client, answered like the others;
    /// other frames are dropped.
    func nextTimeSync() async throws -> JBTimeSync? {
        try await next { frame in
            if case let .timeSync(timeSync) = frame.body { return timeSync }
            return nil
        }
    }

    private func next<Result>(_ pick: (JBFrame) -> Result?) async throws -> Result? {
        var iterator = incoming
        defer { incoming = iterator }
        while let message = try await iterator.next(isolation: self) {
            let frame = try JBFrame(serializedBytes: message)
            if case var .timeSync(timeSync) = frame.body {
                let offset = clockOffset / .nanoseconds(1)
                let now = Date.now.timeIntervalSince1970 * 1_000_000_000
                timeSync.hubUnixNs = UInt64(now + offset)
                var reply = JBFrame()
                reply.timeSync = timeSync
                try send(reply)
            }
            if let result = pick(frame) { return result }
        }
        return nil
    }

    func send(_ frame: JBFrame) throws {
        try outgoing.yield(frame.serializedBytes())
    }

    func publish<Message>(_ topic: Topic<Message>, _ message: Message, seq: UInt64) throws {
        var publish = JBPublish()
        publish.topic = topic.name
        publish.seq = seq
        publish.payload = try message.serializedBytes()
        var frame = JBFrame()
        frame.publish = publish
        try send(frame)
    }

    func welcome(sessionToken: UInt64, udpPort: UInt32) throws {
        var welcome = JBWelcome()
        welcome.sessionToken = sessionToken
        welcome.udpPort = udpPort
        var frame = JBFrame()
        frame.welcome = welcome
        try send(frame)
    }

    func reply(to call: JBCall, error: String? = nil) throws {
        var reply = JBReply()
        reply.callID = call.callID
        reply.ok = error == nil
        reply.error = error ?? ""
        var frame = JBFrame()
        frame.reply = reply
        try send(frame)
    }

    func close() {
        outgoing.finish()
    }

    func fail() {
        outgoing.finish(throwing: URLError(.networkConnectionLost))
    }

    /// Closes the connection the way the hub refuses an access token.
    func rejectToken(_ reason: String) {
        outgoing.finish(throwing: SyncError.tokenRejected(reason: reason))
    }
}
