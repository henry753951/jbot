import Foundation
import JBotSync
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct HubConnectorTests {
    let transport = InMemoryTransport()
    let client: SyncClient
    let defaults: UserDefaults
    let studio = DiscoveredHub(name: "studio")
    let garage = DiscoveredHub(name: "garage")
    let first = HubEndpoint(host: "10.0.0.2", port: 8765)!
    let second = HubEndpoint(host: "10.0.0.3", port: 8765)!

    init() throws {
        client = SyncClient(
            clientName: "test-phone",
            transport: transport,
            datagramTransport: InMemoryDatagramTransport(),
        )
        defaults = try #require(UserDefaults(suiteName: "HubConnectorTests-\(UUID())"))
    }

    private func run(_ connector: HubConnector) -> Task<Void, Never> {
        Task { await connector.run() }
    }

    private func connected(to endpoint: HubEndpoint) async {
        await waitUntil { client.state == .connected && client.endpoint == endpoint }
    }

    @Test func `automatic connects to the hub on the network`() async {
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [studio]), addresses: ["studio": first])
        let connector = HubConnector(sync: client, discovery: discovery, defaults: defaults)
        let running = run(connector)

        await connected(to: first)
        #expect(connector.choice == .automatic)
        #expect(connector.currentHub == studio)
        #expect(connector.status == .connected)
        running.cancel()
        client.disconnect()
    }

    @Test func `automatic moves on from a hub that does not resolve`() async {
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [garage, studio]), addresses: ["studio": first])
        let connector = HubConnector(
            sync: client,
            discovery: discovery,
            defaults: defaults,
            resolveRetryDelay: .milliseconds(10),
        )
        let running = run(connector)

        await connected(to: first)
        #expect(connector.currentHub == studio)
        running.cancel()
        client.disconnect()
    }

    @Test func `keeps resolving a hub that did not answer at first`() async {
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [studio]))
        let connector = HubConnector(
            sync: client,
            discovery: discovery,
            defaults: defaults,
            resolveRetryDelay: .milliseconds(10),
        )
        let running = run(connector)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(connector.status == .searching)

        discovery.move("studio", to: first)
        await connected(to: first)
        running.cancel()
        client.disconnect()
    }

    @Test func `follows a hub that moved to another address`() async throws {
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [studio]), addresses: ["studio": first])
        let connector = HubConnector(sync: client, discovery: discovery, defaults: defaults)
        let running = run(connector)
        var peers = transport.peers.makeAsyncIterator()
        let hub = try #require(await peers.next())
        await connected(to: first)

        discovery.move("studio", to: second)
        await hub.fail()

        await connected(to: second)
        running.cancel()
        client.disconnect()
    }

    @Test func `waits while no hub is found`() async {
        let discovery = SimulatedHubDiscovery()
        let connector = HubConnector(sync: client, discovery: discovery, defaults: defaults)
        let running = run(connector)

        await waitUntil { connector.status == .searching }
        discovery.update(HubBrowse(hubs: [studio]))
        discovery.move("studio", to: first)
        await connected(to: first)
        running.cancel()
        client.disconnect()
    }

    @Test func `automatic prefers the hub used last`() async {
        let network = { SimulatedHubDiscovery(
            HubBrowse(hubs: [garage, studio]),
            addresses: ["garage": first, "studio": second],
        ) }
        let picker = HubConnector(sync: client, discovery: network(), defaults: defaults)
        picker.choose(.named("studio"))
        let running = run(picker)
        await connected(to: second)
        running.cancel()
        client.disconnect()

        let later = HubConnector(sync: client, discovery: network(), defaults: defaults)
        later.choose(.automatic)
        let runningLater = run(later)
        await connected(to: second)
        #expect(later.currentHub == studio)
        runningLater.cancel()
        client.disconnect()
    }

    @Test func `a manual address is used and remembered`() async {
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [studio]), addresses: ["studio": first])
        let connector = HubConnector(sync: client, discovery: discovery, defaults: defaults)
        let running = run(connector)
        connector.choose(.manual(second))

        await connected(to: second)
        #expect(connector.currentHub == nil)
        #expect(HubConnector(sync: client, discovery: discovery, defaults: defaults).choice == .manual(second))
        running.cancel()
        client.disconnect()
    }

    @Test func `stays off after disconnecting until asked to connect`() async {
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [studio]), addresses: ["studio": first])
        let connector = HubConnector(sync: client, discovery: discovery, defaults: defaults)
        let running = run(connector)
        await connected(to: first)

        connector.disconnect()
        #expect(connector.status == .off)
        discovery.update(HubBrowse(hubs: [studio]))
        await Task.yield()
        #expect(client.state == .disconnected)

        connector.connect()
        await connected(to: first)
        running.cancel()
        client.disconnect()
    }

    @Test func `reports when Local Network access is off`() async {
        let discovery = SimulatedHubDiscovery(HubBrowse(status: .localNetworkDenied))
        let connector = HubConnector(sync: client, discovery: discovery, defaults: defaults)
        let running = run(connector)

        await waitUntil { connector.status == .localNetworkDenied }
        running.cancel()
    }
}
