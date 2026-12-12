import Foundation
import JBotContracts
import JBotSync
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DatagramChannelTests {
    let transport = InMemoryTransport()
    let datagrams = InMemoryDatagramTransport()
    let client: SyncClient
    let endpoint = HubEndpoint(host: "hub.test", port: 8765)!

    init() {
        client = SyncClient(
            clientName: "test-phone",
            transport: transport,
            datagramTransport: datagrams,
            reconnectPolicy: ReconnectPolicy(initialDelay: .milliseconds(5), maxDelay: .milliseconds(20)),
        )
    }

    @Test func `attaches to the announced port and sends streams over UDP`() async throws {
        let (hub, udp) = try await attach(sessionToken: 0xABCD, udpPort: 9100)
        #expect(datagrams.connectAttempts == ["hub.test:9100"])

        client.publish(Topics.spatialPhonePose, phonePose(x: 1))
        client.publish(Topics.driveParams, driveParams(maxDuty: 0.5))

        let datagram = try #require(try await udp.nextFrame()).publish
        #expect(datagram.topic == "spatial/phone_pose")
        #expect(try JBPhonePose(serializedBytes: datagram.payload) == phonePose(x: 1))
        #expect(try await hub.nextFrame()?.publish.topic == "drive/params")
        client.disconnect()
    }

    @Test func `sends stream samples too large for one datagram over the WebSocket`() async throws {
        let (hub, udp) = try await attach(sessionToken: 0xABCD, udpPort: 9100)
        var frame = JBCameraFrame()
        frame.frameID = 9
        frame.data = Data(repeating: 0xFF, count: 40000)

        client.publish(Topics.cameraFrame, frame)
        client.publish(Topics.spatialPhonePose, phonePose(x: 5))

        let viaWebSocket = try #require(try await hub.nextFrame()).publish
        #expect(viaWebSocket.topic == "camera/frame")
        #expect(try JBCameraFrame(serializedBytes: viaWebSocket.payload).frameID == 9)
        #expect(try await udp.nextFrame()?.publish.topic == "spatial/phone_pose")
        client.disconnect()
    }

    @Test func `resends the attach datagram while attached`() async throws {
        let (_, udp) = try await attach(sessionToken: 7, udpPort: 9100)
        let clock = ContinuousClock()
        let start = clock.now
        #expect(try await udp.nextFrame()?.attachDatagram.sessionToken == 7)
        #expect(clock.now - start > .seconds(1))
        client.disconnect()
    }

    @Test func `receives streams over UDP and drops stale samples from either path`() async throws {
        var states = client.subscribe(Topics.driveState).makeAsyncIterator()
        let (hub, udp) = try await attach(sessionToken: 1, udpPort: 9100)

        let viaUDP = driveState(left: 0.2)
        try await udp.publish(Topics.driveState, viaUDP, seq: 2)
        #expect(await states.next() == viaUDP)

        try await hub.publish(Topics.driveState, driveState(left: 0.1), seq: 1)
        let newer = driveState(left: 0.3)
        try await hub.publish(Topics.driveState, newer, seq: 3)
        #expect(await states.next() == newer)
        client.disconnect()
    }

    @Test func `ignores frames other than stream publishes on UDP`() async throws {
        _ = client.subscribe(Topics.driveParams)
        let (hub, udp) = try await attach(sessionToken: 1, udpPort: 9100)

        try await udp.publish(Topics.driveParams, driveParams(maxDuty: 0.9), seq: 5)
        let params = driveParams(maxDuty: 0.4)
        try await hub.publish(Topics.driveParams, params, seq: 1)
        await waitUntil { client.latest(Topics.driveParams) != nil }
        #expect(client.latest(Topics.driveParams) == params)
        client.disconnect()
    }

    @Test func `uses the WebSocket when the hub has no UDP channel`() async throws {
        let hub = try await connectedHub(client, endpoint, transport)
        _ = try await hub.nextFrame()
        try await hub.welcome(sessionToken: 1, udpPort: 0)

        client.publish(Topics.spatialPhonePose, phonePose(x: 2))
        #expect(try await hub.nextFrame()?.publish.topic == "spatial/phone_pose")
        #expect(datagrams.connectAttempts.isEmpty)
        #expect(!client.isDatagramAttached)
        client.disconnect()
    }

    @Test func `falls back to the WebSocket when UDP cannot be opened`() async throws {
        datagrams.refuseConnections(true)
        let hub = try await connectedHub(client, endpoint, transport)
        _ = try await hub.nextFrame()
        try await hub.welcome(sessionToken: 1, udpPort: 9100)
        while datagrams.connectAttempts.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }

        client.publish(Topics.spatialPhonePose, phonePose(x: 3))
        #expect(try await hub.nextFrame()?.publish.topic == "spatial/phone_pose")
        #expect(!client.isDatagramAttached)
        client.disconnect()
    }

    @Test func `falls back when the UDP channel fails and reattaches`() async throws {
        let (hub, udp) = try await attach(sessionToken: 3, udpPort: 9100)
        await udp.fail()
        await waitUntil { !client.isDatagramAttached }

        client.publish(Topics.spatialPhonePose, phonePose(x: 4))
        #expect(try await hub.nextFrame()?.publish.topic == "spatial/phone_pose")

        var peers = datagrams.peers.makeAsyncIterator()
        let reopened = try #require(await peers.next())
        #expect(try await reopened.nextFrame()?.attachDatagram.sessionToken == 3)
        await waitUntil { client.isDatagramAttached }
        client.disconnect()
    }

    @Test func `detaches when the session ends`() async throws {
        let (hub, _) = try await attach(sessionToken: 1, udpPort: 9100)
        await hub.close()
        await waitUntil { !client.isDatagramAttached }
        client.disconnect()
    }

    /// Connects, announces the UDP channel and returns both hub sides once the
    /// client has attached.
    private func attach(sessionToken: UInt64, udpPort: UInt32) async throws -> (HubPeer, HubPeer) {
        let hub = try await connectedHub(client, endpoint, transport)
        #expect(try await hub.nextFrame()?.hello.role == .phone)
        try await hub.welcome(sessionToken: sessionToken, udpPort: udpPort)
        var peers = datagrams.peers.makeAsyncIterator()
        let udp = try #require(await peers.next())
        #expect(try await udp.nextFrame()?.attachDatagram.sessionToken == sessionToken)
        await waitUntil { client.isDatagramAttached }
        return (hub, udp)
    }

    private func driveState(left: Float) -> JBDriveState {
        var state = JBDriveState()
        state.applied.left = left
        return state
    }
}
