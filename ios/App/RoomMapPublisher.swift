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
