import JBotContracts
import JBotSpatial
import JBotSync
import Observation

/// Keeps `spatial/room_map` on the hub equal to the active map: publishes when
/// a map is saved, activated, renamed or deactivated (an empty map), and again
/// after every reconnect.
enum RoomMapPublisher {
    @MainActor
    static func run(from maps: RoomMapLibrary, to sync: SyncClient) async {
        async let library: Void = publishLibrary(from: maps, to: sync)
        await publishActive(from: maps, to: sync)
        await library
    }

    @MainActor
    private static func publishLibrary(from maps: RoomMapLibrary, to sync: SyncClient) async {
        let updates = Observations { @MainActor in
            (maps.records, sync.state == .connected)
        }
        for await (records, connected) in updates {
            guard connected, let snapshot = await maps.snapshot(),
                  !Task.isCancelled, sync.state == .connected, records == maps.records else { continue }
            sync.publish(Topics.spatialRoomLibrary, snapshot)
        }
    }

    @MainActor
    private static func publishActive(from maps: RoomMapLibrary, to sync: SyncClient) async {
        var published: JBRoomMap?
        let updates = Observations { @MainActor in
            (maps.activeLayout ?? JBRoomMap(), sync.state == .connected)
        }
        for await (map, isConnected) in updates {
            guard isConnected else {
                published = nil
                continue
            }
            guard map != published else { continue }
            sync.publish(Topics.spatialRoomMap, map)
            published = map
        }
    }
}
