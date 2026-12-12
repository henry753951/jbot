import Foundation
import JBotContracts
import JBotSync
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct CallTests {
    let transport = InMemoryTransport()
    let client: SyncClient
    let endpoint = HubEndpoint(host: "hub.test", port: 8765)!

    init() {
        client = SyncClient(
            clientName: "test-phone",
            transport: transport,
            datagramTransport: InMemoryDatagramTransport(),
        )
    }

    @Test func `resolves when the owner accepts`() async throws {
        let hub = try await connectedHub(client, endpoint, transport)
        _ = try await hub.nextFrame()
        var start = JBStartCalibration()
        start.startAtUnixNs = 1234

        let result = Task { try await client.call(Topics.calibrationStart, start) }
        let call = try #require(try await hub.nextFrame()).call
        #expect(call.topic == "calibration/start")
        #expect(try JBStartCalibration(serializedBytes: call.payload) == start)
        try await hub.reply(to: call)
        try await result.value
        client.disconnect()
    }

    @Test func `throws the owner's reason when rejected`() async throws {
        let hub = try await connectedHub(client, endpoint, transport)
        _ = try await hub.nextFrame()

        let result = Task { try await client.call(Topics.calibrationCancel, JBCancelCalibration()) }
        let call = try #require(try await hub.nextFrame()).call
        try await hub.reply(to: call, error: "nothing to cancel")
        await #expect(throws: CallError.rejected("nothing to cancel")) { try await result.value }
        client.disconnect()
    }

    @Test func `replies are matched to their calls`() async throws {
        let hub = try await connectedHub(client, endpoint, transport)
        _ = try await hub.nextFrame()

        let first = Task { try await client.call(Topics.calibrationStart, JBStartCalibration()) }
        let firstCall = try #require(try await hub.nextFrame()).call
        let second = Task { try await client.call(Topics.calibrationCancel, JBCancelCalibration()) }
        let secondCall = try #require(try await hub.nextFrame()).call
        #expect(firstCall.callID != secondCall.callID)

        try await hub.reply(to: secondCall, error: "busy")
        try await hub.reply(to: firstCall)
        try await first.value
        await #expect(throws: CallError.rejected("busy")) { try await second.value }
        client.disconnect()
    }

    @Test func `times out without a reply`() async throws {
        let hub = try await connectedHub(client, endpoint, transport)
        _ = try await hub.nextFrame()

        await #expect(throws: CallError.timedOut) {
            try await client.call(Topics.calibrationStart, JBStartCalibration(), timeout: .milliseconds(50))
        }
        client.disconnect()
    }

    @Test func `fails when the connection drops before the reply`() async throws {
        let hub = try await connectedHub(client, endpoint, transport)
        _ = try await hub.nextFrame()

        let result = Task { try await client.call(Topics.calibrationStart, JBStartCalibration()) }
        _ = try await hub.nextFrame()
        await hub.close()
        await #expect(throws: CallError.connectionLost) { try await result.value }
        client.disconnect()
    }

    @Test func `fails immediately when not connected`() async {
        await #expect(throws: CallError.notConnected) {
            try await client.call(Topics.calibrationStart, JBStartCalibration())
        }
    }
}
