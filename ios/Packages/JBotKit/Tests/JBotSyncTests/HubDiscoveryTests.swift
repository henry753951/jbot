import dnssd
@testable import JBotSync
import Network
import Testing

struct HubDiscoveryTests {
    @Test func `one hub per name however many interfaces advertise it`() {
        let hubs = HubBrowse.hubs(from: [
            BrowsedService(name: "studio", txt: ["path": "/sync"]),
            BrowsedService(name: "studio", txt: ["path": "/sync"]),
            BrowsedService(name: "garage", txt: [:]),
        ])
        #expect(hubs == [DiscoveredHub(name: "garage"), DiscoveredHub(name: "studio")])
    }

    @Test func `uses the advertised path and defaults to sync`() {
        let hubs = HubBrowse.hubs(from: [
            BrowsedService(name: "a", txt: ["path": "/v2/sync"]),
            BrowsedService(name: "b", txt: [:]),
        ])
        #expect(hubs.map(\.path) == ["/v2/sync", "/sync"])
    }

    @Test func `reads whether the hub requires an access token`() {
        let hubs = HubBrowse.hubs(from: [
            BrowsedService(name: "a", txt: ["auth": "token"]),
            BrowsedService(name: "b", txt: ["auth": "none"]),
            BrowsedService(name: "c", txt: [:]),
        ])
        #expect(hubs.map(\.requiresToken) == [true, false, false])
    }

    @Test func `in-memory token store keeps one token per hub`() {
        let store = InMemoryHubTokenStore()
        store.setToken("one", for: "lab")
        store.setToken("two", for: "10.0.0.2:8765")
        store.setToken("", for: "10.0.0.2:8765")
        #expect(store.token(for: "lab") == "one")
        #expect(store.token(for: "10.0.0.2:8765") == nil)
        #expect(store.hubs() == ["lab"])
    }

    @Test func `ignores advertisements without a usable path`() {
        let hubs = HubBrowse.hubs(from: [BrowsedService(name: "broken", txt: ["path": "sync"])])
        #expect(hubs.isEmpty)
    }

    @Test func `sorts names the way people read numbers`() {
        let hubs = HubBrowse.hubs(from: ["hub 10", "hub 2", "Hub 1"].map { BrowsedService(name: $0, txt: [:]) })
        #expect(hubs.map(\.name) == ["Hub 1", "hub 2", "hub 10"])
    }

    @Test func `a policy denial means Local Network access is off`() {
        let denied = NWError.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))
        #expect(BonjourHubDiscovery.status(for: denied) == .localNetworkDenied)
        guard case .failed = BonjourHubDiscovery.status(for: .posix(.ENETDOWN)) else {
            Issue.record("other errors are failures")
            return
        }
    }

    @Test func `simulated discovery resolves until the hub leaves`() async throws {
        let endpoint = try #require(HubEndpoint(host: "10.0.0.2", port: 8765))
        let discovery = SimulatedHubDiscovery(addresses: ["studio": endpoint])
        let hub = DiscoveredHub(name: "studio")
        #expect(try await discovery.resolve(hub) == endpoint)
        discovery.move("studio", to: nil)
        await #expect(throws: HubDiscoveryError.notFound) { try await discovery.resolve(hub) }
    }

    @Test func `endpoint paths must be absolute`() {
        #expect(HubEndpoint(host: "hub", port: 1, path: "sync") == nil)
        #expect(HubEndpoint(host: "hub", port: 1)?.url.absoluteString == "ws://hub:1/sync")
    }
}
