import JBotContracts
import JBotSync
import Observation
import Testing

/// Connects `client` to `endpoint` and returns the hub side once connected.
@MainActor
func connectedHub(
    _ client: SyncClient,
    _ endpoint: HubEndpoint,
    _ transport: InMemoryTransport,
) async throws -> HubPeer {
    client.connect(to: endpoint)
    var peers = transport.peers.makeAsyncIterator()
    let hub = try #require(await peers.next())
    await waitUntil { client.state == .connected }
    return hub
}

/// Suspends until `condition` holds, re-checking whenever observed state changes.
@MainActor
func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
    for await satisfied in Observations(condition) where satisfied {
        return
    }
}

func driveParams(maxDuty: Float) -> JBDriveParams {
    var params = JBDriveParams()
    params.maxDuty = maxDuty
    params.trackWidthM = 0.12
    params.commandTimeoutMs = 500
    return params
}

func phonePose(x: Float) -> JBPhonePose {
    var pose = JBPhonePose()
    pose.tracking = .tracking
    pose.pose.position.x = x
    return pose
}
