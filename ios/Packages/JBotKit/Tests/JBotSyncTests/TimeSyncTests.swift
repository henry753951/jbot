import JBotSync
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TimeSyncTests {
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

    @Test func `requests report the best round trip once one is measured`() async throws {
        let hub = try await connectedHub(client, endpoint, transport)

        let first = try #require(try await hub.nextTimeSync())
        #expect(first.roundTripUs == 0)
        let second = try #require(try await hub.nextTimeSync())
        #expect(second.roundTripUs >= 1)
        client.disconnect()
    }
}
