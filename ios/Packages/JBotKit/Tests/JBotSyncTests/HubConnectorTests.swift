import Foundation
import JBotSync
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct HubConnectorTests {
    let transport = InMemoryTransport()
    let tokens = InMemoryHubTokenStore()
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
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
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
            tokens: tokens,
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
            tokens: tokens,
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
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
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
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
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
        let picker = HubConnector(sync: client, discovery: network(), tokens: tokens, defaults: defaults)
        picker.choose(.named("studio"))
        let running = run(picker)
        await connected(to: second)
        running.cancel()
        client.disconnect()

        let later = HubConnector(sync: client, discovery: network(), tokens: tokens, defaults: defaults)
        later.choose(.automatic)
        let runningLater = run(later)
        await connected(to: second)
        #expect(later.currentHub == studio)
        runningLater.cancel()
        client.disconnect()
    }

    @Test func `a manual address is used and remembered`() async {
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [studio]), addresses: ["studio": first])
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
        let running = run(connector)
        connector.choose(.manual(second))

        await connected(to: second)
        #expect(connector.currentHub == nil)
        #expect(HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
            .choice == .manual(second))
        running.cancel()
        client.disconnect()
    }

    @Test func `stays off after disconnecting until asked to connect`() async {
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [studio]), addresses: ["studio": first])
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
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
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
        let running = run(connector)

        await waitUntil { connector.status == .localNetworkDenied }
        running.cancel()
    }

    @Test func `connects with the token stored for the hub`() async throws {
        let lab = DiscoveredHub(name: "lab", requiresToken: true)
        tokens.setToken("secret", for: "lab")
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [lab]), addresses: ["lab": first])
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
        let running = run(connector)
        var peers = transport.peers.makeAsyncIterator()
        let hub = try #require(await peers.next())

        let hello = try #require(try await hub.nextFrame()).hello
        #expect(hello.token == "secret")
        #expect(connector.hubKey == "lab")
        #expect(connector.hasToken)
        running.cancel()
        client.disconnect()
    }

    @Test func `asks for a token the hub requires and connects once it is entered`() async throws {
        let lab = DiscoveredHub(name: "lab", requiresToken: true)
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [lab]), addresses: ["lab": first])
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
        let running = run(connector)
        await waitUntil { connector.status == .tokenRequired }
        #expect(connector.hubKey == "lab")
        #expect(transport.connectAttempts == 0)

        connector.setToken(" secret\n")

        var peers = transport.peers.makeAsyncIterator()
        let hub = try #require(await peers.next())
        #expect(try #require(try await hub.nextFrame()).hello.token == "secret")
        await connected(to: first)
        #expect(tokens.token(for: "lab") == "secret")
        running.cancel()
        client.disconnect()
    }

    @Test func `a typed address that requires a token reports it`() async throws {
        let connector = HubConnector(
            sync: client,
            discovery: SimulatedHubDiscovery(),
            tokens: tokens,
            defaults: defaults,
        )
        connector.choose(.manual(first))
        var peers = transport.peers.makeAsyncIterator()
        let hub = try #require(await peers.next())
        _ = try await hub.nextFrame()
        await hub.rejectToken("this hub requires an access token")

        await waitUntil { connector.status == .tokenRequired }
        #expect(connector.hubKey == first.description)
        client.disconnect()
    }

    @Test func `reports a rejected token and does not retry it`() async throws {
        tokens.setToken("stale", for: first.description)
        let connector = HubConnector(
            sync: client,
            discovery: SimulatedHubDiscovery(),
            tokens: tokens,
            defaults: defaults,
        )
        connector.choose(.manual(first))
        var peers = transport.peers.makeAsyncIterator()
        let hub = try #require(await peers.next())
        #expect(try #require(try await hub.nextFrame()).hello.token == "stale")
        await hub.rejectToken("access token rejected")

        await waitUntil { connector.status == .tokenRejected }
        #expect(client.state == .tokenRejected(reason: "access token rejected"))
        try await Task.sleep(for: .milliseconds(100))
        #expect(transport.connectAttempts == 1)
        client.disconnect()
    }

    @Test func `automatic prefers a hub it holds a token for`() async {
        let open = DiscoveredHub(name: "garage")
        let lab = DiscoveredHub(name: "lab", requiresToken: true)
        tokens.setToken("secret", for: "lab")
        let discovery = SimulatedHubDiscovery(
            HubBrowse(hubs: [open, lab]),
            addresses: ["garage": first, "lab": second],
        )
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
        let running = run(connector)

        await connected(to: second)
        #expect(connector.currentHub == lab)
        #expect(client.token == "secret")
        running.cancel()
        client.disconnect()
    }

    @Test func `automatic never joins an open hub once it holds a token`() async throws {
        tokens.setToken("secret", for: "lab")
        let discovery = SimulatedHubDiscovery(HubBrowse(hubs: [studio]), addresses: ["studio": first])
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
        let running = run(connector)

        try await Task.sleep(for: .milliseconds(100))
        #expect(connector.chosenHub == nil)
        #expect(connector.status == .searching)
        #expect(transport.connectAttempts == 0)
        running.cancel()
    }

    @Test func `automatic moves on from a hub that rejected its token`() async throws {
        let lab = DiscoveredHub(name: "lab", requiresToken: true)
        let annex = DiscoveredHub(name: "annex", requiresToken: true)
        tokens.setToken("old", for: "annex")
        tokens.setToken("current", for: "lab")
        let discovery = SimulatedHubDiscovery(
            HubBrowse(hubs: [annex, lab]),
            addresses: ["annex": first, "lab": second],
        )
        let connector = HubConnector(sync: client, discovery: discovery, tokens: tokens, defaults: defaults)
        let running = run(connector)
        var peers = transport.peers.makeAsyncIterator()
        let annexHub = try #require(await peers.next())
        _ = try await annexHub.nextFrame()
        await annexHub.rejectToken("access token rejected")

        await connected(to: second)
        #expect(connector.currentHub == lab)
        running.cancel()
        client.disconnect()
    }
}
