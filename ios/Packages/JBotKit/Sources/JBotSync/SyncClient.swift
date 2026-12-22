import Foundation
import JBotContracts
import Observation
import os
import SwiftProtobuf

public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
    /// The last attempt failed or the connection dropped; the next attempt starts after `delay`.
    case waitingToRetry(failures: Int, delay: Duration)
    /// The hub refused the access token, with its reason. No retry until
    /// `connect(to:token:)` is called again.
    case tokenRejected(reason: String)
}

public enum CallError: Error, Equatable, LocalizedError {
    case notConnected
    /// The topic owner refused the call, with its reason.
    case rejected(String)
    case connectionLost
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .notConnected: String(localized: "Not connected to the hub.")
        case let .rejected(reason): reason
        case .connectionLost: String(localized: "The connection to the hub dropped before it answered.")
        case .timedOut: String(localized: "The hub did not answer in time.")
        }
    }
}

/// The phone's client for the sync hub. Publishes and subscribes to typed topics
/// from `JBotContracts.Topics`, calls command topics, and keeps reconnecting
/// until `disconnect()`.
///
/// `stream` topics travel over the hub's UDP channel while it is attached and
/// over the WebSocket otherwise; everything else always uses the WebSocket.
@MainActor
@Observable
public final class SyncClient {
    public private(set) var state: ConnectionState = .disconnected
    public private(set) var endpoint: HubEndpoint?
    /// The access token sent in Hello; empty for none.
    public private(set) var token = ""
    /// Why the last attempt failed or the last connection dropped; cleared once connected.
    public private(set) var lastError: (any Error)?
    /// Whether `stream` topics currently travel over UDP.
    public private(set) var isDatagramAttached = false
    /// Maps local dates to the hub's time base; re-estimated while connected.
    public private(set) var clock = HubClock()
    /// The name the hub knows this client by (`Hello.client_name`).
    public let clientName: String

    @ObservationIgnored private let transport: any SyncTransport
    @ObservationIgnored private let datagramTransport: any DatagramTransport
    @ObservationIgnored private let reconnectPolicy: ReconnectPolicy
    @ObservationIgnored private let silenceTimeout: Duration
    @ObservationIgnored private let logger = Logger(subsystem: "JBotSync", category: "SyncClient")
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var outbox: AsyncStream<Data>.Continuation?
    /// Stream samples too large for a datagram (camera frames), newest only, so
    /// a slow link drops old samples instead of queueing calls behind them.
    @ObservationIgnored private var surfaceOutbox: AsyncStream<Data>.Continuation?
    @ObservationIgnored private var largeSampleOutbox: AsyncStream<Data>.Continuation?
    @ObservationIgnored private var lastReceived = ContinuousClock.now
    @ObservationIgnored private var datagramOutbox: AsyncStream<Data>.Continuation?
    @ObservationIgnored private var welcomes: AsyncStream<JBWelcome>.Continuation?
    @ObservationIgnored private var subscribedTopics: [String] = []
    @ObservationIgnored private var nextSeq: [String: UInt64] = [:]
    @ObservationIgnored private var lastCallID: UInt32 = 0
    @ObservationIgnored private var pendingCalls: [UInt32: CheckedContinuation<Void, any Error>] = [:]
    private var channels: [String: any AnyTopicChannel] = [:]

    private nonisolated static let timeSyncInterval = Duration.seconds(2)
    /// The hub forgets datagram addresses that go quiet for a few seconds.
    private nonisolated static let attachInterval = Duration.seconds(2)
    /// Only the newest stream samples matter, so a stalled socket drops old ones.
    private nonisolated static let datagramBacklog = 16
    /// Largest serialized frame sent as one datagram; larger stream samples (camera
    /// frames) take the WebSocket. Below every common path MTU after IP and UDP
    /// headers, so a datagram is never fragmented; same limit as `jbot_client`.
    public nonisolated static let maxDatagramBytes = 1200

    public init(
        clientName: String,
        transport: any SyncTransport = WebSocketTransport(),
        datagramTransport: any DatagramTransport = UDPTransport(),
        reconnectPolicy: ReconnectPolicy = ReconnectPolicy(),
        silenceTimeout: Duration = .seconds(6),
    ) {
        self.clientName = clientName
        self.transport = transport
        self.datagramTransport = datagramTransport
        self.reconnectPolicy = reconnectPolicy
        self.silenceTimeout = silenceTimeout
    }

    /// Connects to `endpoint` with the hub's access `token` (empty for none),
    /// replacing any current connection, and reconnects with backoff whenever
    /// the connection fails, unless the hub rejects the token.
    public func connect(to endpoint: HubEndpoint, token: String = "") {
        let previous = runTask
        previous?.cancel()
        if endpoint != self.endpoint {
            clock = HubClock()
        }
        self.endpoint = endpoint
        self.token = token
        state = .connecting
        runTask = Task {
            await previous?.value
            await run(endpoint)
        }
    }

    public func disconnect() {
        runTask?.cancel()
        runTask = nil
        state = .disconnected
    }

    /// Sends `message` on a `state` or `stream` topic if connected; otherwise
    /// drops it. State topics also update the local retained value and local
    /// subscribers immediately. Stream samples up to `maxDatagramBytes` go by
    /// UDP while attached; larger ones replace any not yet sent.
    public func publish<Message>(_ topic: Topic<Message>, _ message: Message) {
        precondition(topic.kind != .command, "\(topic.name) is a command topic; call it instead")
        precondition(topic.owner == .phone || topic.owner == .any, "The phone may not publish \(topic.name)")
        if topic.kind == .state {
            channel(for: topic).deliver(message)
        }
        guard let outbox else { return }
        let seq = nextSeq[topic.name, default: 0] + 1
        nextSeq[topic.name] = seq
        var publish = JBPublish()
        publish.topic = topic.name
        publish.seq = seq
        publish.sentAtUnixNs = clock.hubTime(at: .now)
        publish.payload = Self.serialize(message)
        var frame = JBFrame()
        frame.publish = publish
        let data = Self.serialize(frame)
        if topic.name == Topics.spatialSurfaceUpdate.name, let surfaceOutbox {
            // Keep a snapshot and the following patches on the same transport.
            surfaceOutbox.yield(data)
        } else if topic.kind == .stream, data.count <= Self.maxDatagramBytes, let datagramOutbox {
            datagramOutbox.yield(data)
        } else if topic.kind == .stream, data.count > Self.maxDatagramBytes, let largeSampleOutbox {
            largeSampleOutbox.yield(data)
        } else {
            outbox.yield(data)
        }
    }

    /// Calls a `command` topic and returns once its owner accepts the request.
    /// Throws `CallError.rejected` with the owner's reason, or another
    /// `CallError` when not connected, when the connection drops first, or when
    /// no reply arrives within `timeout`.
    public func call<Message>(
        _ topic: Topic<Message>,
        _ message: Message,
        timeout: Duration = .seconds(5),
    ) async throws {
        precondition(topic.kind == .command, "\(topic.name) is a \(topic.kind) topic; publish or subscribe instead")
        precondition(topic.owner != .phone, "The phone owns \(topic.name) and cannot call it")
        lastCallID &+= 1
        var call = JBCall()
        call.callID = lastCallID
        call.topic = topic.name
        call.payload = Self.serialize(message)
        var frame = JBFrame()
        frame.call = call
        let request = Self.serialize(frame)
        let id = call.callID
        try await withThrowingTaskGroup { group in
            group.addTask { try await self.send(request, awaitingReplyTo: id) }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw CallError.timedOut
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    /// Values received on `topic`; a consumer that falls behind skips to the newest.
    /// For state topics the retained value, if any, is delivered immediately.
    public func subscribe<Message>(_ topic: Topic<Message>) -> AsyncStream<Message> {
        precondition(topic.kind != .command, "\(topic.name) is a command topic; call it instead")
        let stream = channel(for: topic).makeStream()
        if !subscribedTopics.contains(topic.name) {
            subscribedTopics.append(topic.name)
            outbox?.yield(Self.subscribeFrame([topic.name]))
        }
        return stream
    }

    /// Latest value of a state topic that has been subscribed to or published locally.
    public func latest<Message>(_ topic: Topic<Message>) -> Message? {
        (channels[topic.name] as? TopicChannel<Message>)?.retained
    }

    private func channel<Message>(for topic: Topic<Message>) -> TopicChannel<Message> {
        if let existing = channels[topic.name] {
            guard let channel = existing as? TopicChannel<Message> else {
                preconditionFailure("Topic \(topic.name) is registered with another message type")
            }
            return channel
        }
        let channel = TopicChannel(topic: topic)
        channels[topic.name] = channel
        return channel
    }

    private func send(_ request: Data, awaitingReplyTo id: UInt32) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                register(continuation, for: id, sending: request)
            }
        } onCancel: {
            Task { @MainActor in self.pendingCalls.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
        }
    }

    /// Registers before sending so the reply cannot arrive unclaimed.
    private func register(_ continuation: CheckedContinuation<Void, any Error>, for id: UInt32, sending request: Data) {
        guard !Task.isCancelled else {
            continuation.resume(throwing: CancellationError())
            return
        }
        guard let outbox else {
            continuation.resume(throwing: CallError.notConnected)
            return
        }
        pendingCalls[id] = continuation
        outbox.yield(request)
    }

    private func run(_ endpoint: HubEndpoint) async {
        var failures = 0
        while !Task.isCancelled {
            state = .connecting
            do {
                let connection = try await transport.connect(to: endpoint)
                guard !Task.isCancelled else {
                    connection.close()
                    return
                }
                failures = 0
                try await runSession(on: connection, host: endpoint.host)
            } catch {
                guard !Task.isCancelled else { return }
                lastError = error
                logger.notice("Hub connection to \(endpoint) ended: \(error.localizedDescription)")
                if case let SyncError.tokenRejected(reason) = error {
                    state = .tokenRejected(reason: reason)
                    return
                }
            }
            guard !Task.isCancelled else { return }
            failures += 1
            let delay = reconnectPolicy.delay(afterFailures: failures)
            state = .waitingToRetry(failures: failures, delay: delay)
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
        }
    }

    private func runSession(on connection: any SyncConnection, host: String) async throws {
        let (outgoing, outbox) = AsyncStream.makeStream(of: Data.self)
        let (largeSamples, largeSampleOutbox) = AsyncStream.makeStream(
            of: Data.self,
            bufferingPolicy: .bufferingNewest(1),
        )
        let (surfaces, surfaceOutbox) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(1))
        self.surfaceOutbox = surfaceOutbox
        let (welcomes, welcomeContinuation) = AsyncStream.makeStream(of: JBWelcome.self)
        self.outbox = outbox
        self.largeSampleOutbox = largeSampleOutbox
        self.welcomes = welcomeContinuation
        lastReceived = .now
        defer {
            self.outbox = nil
            self.largeSampleOutbox = nil
            self.welcomes = nil
            outbox.finish()
            largeSampleOutbox.finish()
            self.surfaceOutbox = nil
            surfaceOutbox.finish()
            welcomeContinuation.finish()
            connection.close()
            for continuation in pendingCalls.values {
                continuation.resume(throwing: CallError.connectionLost)
            }
            pendingCalls.removeAll()
        }
        for channel in channels.values {
            channel.resetSequence()
        }
        var hello = JBHello()
        hello.role = .phone
        hello.clientName = clientName
        hello.token = token
        var helloFrame = JBFrame()
        helloFrame.hello = hello
        outbox.yield(Self.serialize(helloFrame))
        if !subscribedTopics.isEmpty {
            outbox.yield(Self.subscribeFrame(subscribedTopics))
        }
        state = .connected
        lastError = nil

        try await withThrowingTaskGroup { group in
            group.addTask {
                for await message in outgoing {
                    try await connection.send(message)
                }
            }
            // Independent bounded senders keep a camera burst from discarding a map update.
            group.addTask {
                for await message in surfaces {
                    try await connection.send(message)
                }
            }
            group.addTask {
                for await message in largeSamples {
                    try await connection.send(message)
                }
            }
            group.addTask {
                for try await message in connection.incoming {
                    await self.handle(message)
                }
                throw SyncError.closedByHub
            }
            group.addTask { try await self.synchronizeClock() }
            group.addTask {
                for await welcome in welcomes where welcome.udpPort != 0 {
                    await self.maintainDatagramChannel(host: host, welcome: welcome)
                }
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    private func synchronizeClock() async throws {
        while true {
            var timeSync = JBTimeSync()
            timeSync.clientSentNs = Self.localUnixNanoseconds()
            if let best = clock.bestRoundTrip {
                // The hub reports it in hub/presence; zero means none measured yet.
                timeSync.roundTripUs = UInt32(clamping: max(Int64((best / .microseconds(1)).rounded()), 1))
            }
            var frame = JBFrame()
            frame.timeSync = timeSync
            outbox?.yield(Self.serialize(frame))
            try await Task.sleep(for: Self.timeSyncInterval)
            // The hub answers every TimeSync; a dead Wi-Fi link can leave the
            // socket open for minutes without an error.
            if ContinuousClock.now - lastReceived > silenceTimeout {
                throw SyncError.hubStoppedResponding
            }
        }
    }

    /// Keeps the session attached to the hub's UDP channel, reopening it after
    /// failures, until the session ends.
    private func maintainDatagramChannel(host: String, welcome: JBWelcome) async {
        var attach = JBAttachDatagram()
        attach.sessionToken = welcome.sessionToken
        var frame = JBFrame()
        frame.attachDatagram = attach
        let attachFrame = Self.serialize(frame)
        while !Task.isCancelled {
            do {
                let channel = try await datagramTransport.connect(host: host, port: Int(welcome.udpPort))
                try await runDatagramChannel(channel, attachFrame: attachFrame)
            } catch {
                guard !Task.isCancelled else { return }
                logger.notice("UDP channel to \(host):\(welcome.udpPort) failed: \(error.localizedDescription)")
            }
            try? await Task.sleep(for: Self.attachInterval)
        }
    }

    private func runDatagramChannel(_ channel: any SyncConnection, attachFrame: Data) async throws {
        defer { channel.close() }
        try await channel.send(attachFrame)
        let (outgoing, outbox) = AsyncStream.makeStream(
            of: Data.self,
            bufferingPolicy: .bufferingNewest(Self.datagramBacklog),
        )
        datagramOutbox = outbox
        isDatagramAttached = true
        defer {
            datagramOutbox = nil
            isDatagramAttached = false
            outbox.finish()
        }
        try await withThrowingTaskGroup { group in
            group.addTask {
                while true {
                    try await Task.sleep(for: Self.attachInterval)
                    try await channel.send(attachFrame)
                }
            }
            group.addTask {
                for await datagram in outgoing {
                    try await channel.send(datagram)
                }
            }
            group.addTask {
                for try await datagram in channel.incoming {
                    await self.handle(datagram, viaDatagram: true)
                }
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    private func handle(_ message: Data, viaDatagram: Bool = false) {
        if !viaDatagram {
            lastReceived = .now
        }
        let frame: JBFrame
        do {
            frame = try JBFrame(serializedBytes: message)
        } catch {
            logger.error("Dropped undecodable frame: \(error.localizedDescription)")
            return
        }
        if viaDatagram {
            guard case let .publish(publish) = frame.body, channels[publish.topic]?.kind == .stream else { return }
        }
        switch frame.body {
        case let .publish(publish):
            guard let channel = channels[publish.topic] else { return }
            do {
                try channel.receive(payload: publish.payload, seq: publish.seq)
            } catch {
                logger.error("Dropped \(publish.topic) payload: \(error.localizedDescription)")
            }
        case let .welcome(welcome):
            welcomes?.yield(welcome)
        case let .timeSync(timeSync):
            clock.record(
                sent: timeSync.clientSentNs,
                hub: timeSync.hubUnixNs,
                received: Self.localUnixNanoseconds(),
            )
        case let .reply(reply):
            guard let continuation = pendingCalls.removeValue(forKey: reply.callID) else { return }
            if reply.ok {
                continuation.resume()
            } else {
                continuation.resume(throwing: CallError.rejected(reply.error))
            }
        // Client-to-hub frames; the phone serves no command topics.
        case .hello, .subscribe, .call, .attachDatagram, .serve, nil:
            break
        }
    }

    private static func subscribeFrame(_ topics: [String]) -> Data {
        var subscribe = JBSubscribe()
        subscribe.topics = topics
        var frame = JBFrame()
        frame.subscribe = subscribe
        return serialize(frame)
    }

    /// Contract messages are proto3 without required fields, so encoding cannot fail.
    private nonisolated static func serialize(_ message: some SwiftProtobuf.Message) -> Data {
        do {
            return try message.serializedBytes()
        } catch {
            preconditionFailure("Encoding \(type(of: message)) failed: \(error)")
        }
    }

    private static func localUnixNanoseconds() -> UInt64 {
        UInt64(max(0, HubClock.unixNanoseconds(.now)))
    }
}
