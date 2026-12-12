import Foundation
import JBotContracts
import JBotSync
import Observation
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SyncClientTests {
    let transport = InMemoryTransport()
    let client: SyncClient
    let endpoint = HubEndpoint(host: "hub.test", port: 8765)!

    init() {
        client = SyncClient(
            clientName: "test-phone",
            transport: transport,
            datagramTransport: InMemoryDatagramTransport(),
            reconnectPolicy: ReconnectPolicy(initialDelay: .milliseconds(5), maxDelay: .milliseconds(20)),
        )
    }

    @Test func `greets hub and subscribes on connect`() async throws {
        _ = client.subscribe(Topics.driveParams)
        let hub = try await connect()

        let hello = try #require(try await hub.nextFrame()).hello
        #expect(hello.role == .phone)
        #expect(hello.clientName == "test-phone")
        let subscribe = try #require(try await hub.nextFrame()).subscribe
        #expect(subscribe.topics == ["drive/params"])
        client.disconnect()
    }

    @Test func `published messages reach hub with increasing sequence`() async throws {
        let hub = try await connect()
        _ = try await hub.nextFrame()

        var pose = JBPhonePose()
        pose.tracking = .tracking
        pose.pose.position.x = 1.5
        client.publish(Topics.spatialPhonePose, pose)
        pose.pose.position.x = 1.6
        client.publish(Topics.spatialPhonePose, pose)

        let first = try #require(try await hub.nextFrame()).publish
        let second = try #require(try await hub.nextFrame()).publish
        #expect(first.topic == "spatial/phone_pose")
        #expect(try JBPhonePose(serializedBytes: first.payload).pose.position.x == 1.5)
        #expect(try JBPhonePose(serializedBytes: second.payload) == pose)
        #expect(second.seq > first.seq)
        #expect(first.sentAtUnixNs > 0)
        client.disconnect()
    }

    @Test func `subscribers receive hub messages`() async throws {
        let updates = client.subscribe(Topics.driveParams)
        let hub = try await connect()

        let params = driveParams(maxDuty: 0.7)
        try await hub.publish(Topics.driveParams, params, seq: 1)

        var iterator = updates.makeAsyncIterator()
        #expect(await iterator.next() == params)
        client.disconnect()
    }

    @Test func `state topics are retained and replayed to late subscribers`() async throws {
        _ = client.subscribe(Topics.driveParams)
        let hub = try await connect()
        let params = driveParams(maxDuty: 0.4)
        try await hub.publish(Topics.driveParams, params, seq: 1)

        await waitUntil { client.latest(Topics.driveParams) == params }
        var late = client.subscribe(Topics.driveParams).makeAsyncIterator()
        #expect(await late.next() == params)
        client.disconnect()
    }

    @Test func `locally published state is retained while disconnected`() {
        let params = driveParams(maxDuty: 0.5)
        client.publish(Topics.driveParams, params)
        #expect(client.latest(Topics.driveParams) == params)
    }

    @Test func `stale stream samples are dropped`() async throws {
        let states = client.subscribe(Topics.driveState)
        _ = client.subscribe(Topics.driveParams)
        let hub = try await connect()

        var fresh = JBDriveState()
        fresh.timedOut = true
        try await hub.publish(Topics.driveState, fresh, seq: 2)
        try await hub.publish(Topics.driveState, JBDriveState(), seq: 1)
        // Frames are handled in order, so once this arrives both samples above were processed.
        try await hub.publish(Topics.driveParams, driveParams(maxDuty: 1), seq: 1)
        await waitUntil { client.latest(Topics.driveParams) != nil }

        var iterator = states.makeAsyncIterator()
        #expect(await iterator.next() == fresh)
        #expect(client.latest(Topics.driveState) == nil)
        client.disconnect()
    }

    @Test func `reconnects and resubscribes after hub drops connection`() async throws {
        _ = client.subscribe(Topics.driveParams)
        let firstHub = try await connect()
        await firstHub.close()

        var peers = transport.peers.makeAsyncIterator()
        let secondHub = try #require(await peers.next())
        #expect(try await secondHub.nextFrame()?.hello.role == .phone)
        #expect(try await secondHub.nextFrame()?.subscribe.topics == ["drive/params"])
        await waitUntil { client.state == .connected }
        #expect(client.lastError == nil)
        client.disconnect()
    }

    @Test func `retries until hub accepts and reports the failure`() async {
        transport.refuseConnections(3)
        client.connect(to: endpoint)

        await waitUntil {
            if case .waitingToRetry = client.state { client.lastError != nil } else { false }
        }
        await waitUntil { client.state == .connected }
        #expect(transport.connectAttempts == 4)
        client.disconnect()
    }

    @Test func `disconnect stops retrying`() async throws {
        transport.refuseConnections(.max)
        client.connect(to: endpoint)
        await waitUntil {
            if case let .waitingToRetry(failures, _) = client.state { failures >= 2 } else { false }
        }

        client.disconnect()
        #expect(client.state == .disconnected)
        let attempts = transport.connectAttempts
        try await Task.sleep(for: .milliseconds(100))
        #expect(transport.connectAttempts == attempts)
        #expect(client.state == .disconnected)
    }

    @Test func `backoff doubles up to the limit`() {
        let policy = ReconnectPolicy(initialDelay: .milliseconds(500), maxDelay: .seconds(3))
        let delays = (1 ... 5).map { policy.delay(afterFailures: $0) }
        #expect(delays == [.milliseconds(500), .seconds(1), .seconds(2), .seconds(3), .seconds(3)])
    }

    private func connect() async throws -> HubPeer {
        try await connectedHub(client, endpoint, transport)
    }
}
