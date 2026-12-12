import Foundation
import JBotContracts
import JBotSync
import Testing

struct HubClockTests {
    private let second: UInt64 = 1_000_000_000

    @Test func `matches the local clock until synchronized`() {
        let clock = HubClock()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(!clock.isSynchronized)
        #expect(clock.hubTime(at: date) == 1_700_000_000 * second)
    }

    @Test func `offset comes from the round trip midpoint`() {
        var clock = HubClock()
        clock.record(sent: 100 * second, hub: 160 * second, received: 102 * second)
        #expect(clock.isSynchronized)
        #expect(clock.offsetNanoseconds == Int64(59 * second))
        #expect(clock.latestRoundTrip == .seconds(2))
    }

    @Test func `the fastest round trip wins`() {
        var clock = HubClock()
        clock.record(sent: 0, hub: 10_000_400, received: 800)
        clock.record(sent: 1000, hub: 10_001_050, received: 1100)
        clock.record(sent: 2000, hub: 10_003_000, received: 3000)
        #expect(clock.offsetNanoseconds == 10_000_000)
    }

    @Test func `best round trip is the fastest in the window`() {
        var clock = HubClock()
        #expect(clock.bestRoundTrip == nil)
        clock.record(sent: 0, hub: 400, received: 800)
        clock.record(sent: 1000, hub: 1050, received: 1100)
        clock.record(sent: 2000, hub: 2500, received: 3000)
        #expect(clock.bestRoundTrip == .nanoseconds(100))
    }

    @Test func `old round trips age out`() {
        var clock = HubClock()
        clock.record(sent: 0, hub: 5000, received: 10)
        for index in 1 ... 8 {
            let sent = UInt64(index) * second
            clock.record(sent: sent, hub: sent + 10000, received: sent + 100)
        }
        #expect(clock.offsetNanoseconds == 9950)
    }

    @Test func `ignores round trips that end before they start`() {
        var clock = HubClock()
        clock.record(sent: 10, hub: 99, received: 5)
        #expect(!clock.isSynchronized)
    }

    @Test func `converts dates both ways`() {
        var clock = HubClock()
        clock.record(sent: 100 * second, hub: 90 * second, received: 100 * second)
        let date = Date(timeIntervalSince1970: 1_700_000_000.25)
        let hubTime = clock.hubTime(at: date)
        #expect(hubTime.distance(to: 1_699_999_990_250_000_000).magnitude < 1000)
        #expect(abs(clock.date(atHubTime: hubTime).timeIntervalSince(date)) < 1e-6)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ClockSynchronizationTests {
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

    @Test func `estimates the hub offset and stamps publishes in hub time`() async throws {
        let hub = try await connectedHub(client, endpoint, transport)
        await hub.setClockOffset(.seconds(30))
        #expect(try await hub.nextFrame()?.hello.role == .phone)

        client.publish(Topics.spatialPhonePose, phonePose(x: 0))
        let firstPublish = try #require(try await hub.nextFrame()).publish
        let localNow = UInt64(Date.now.timeIntervalSince1970 * 1_000_000_000)
        #expect(firstPublish.sentAtUnixNs <= localNow)

        await waitUntil { client.clock.isSynchronized }
        #expect(abs(client.clock.offsetNanoseconds - 30_000_000_000) < 50_000_000)
        client.publish(Topics.spatialPhonePose, phonePose(x: 1))
        let publish = try #require(try await hub.nextFrame()).publish
        let expected = UInt64(Date.now.timeIntervalSince1970 * 1_000_000_000) + 30_000_000_000
        #expect(publish.sentAtUnixNs.distance(to: expected).magnitude < 100_000_000)
        client.disconnect()
    }
}
