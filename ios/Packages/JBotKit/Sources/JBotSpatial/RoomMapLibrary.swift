import Foundation
import JBotContracts
import Observation
import os

/// The saved room maps and which one is active. The active choice persists
/// across launches; `SpatialSession.activate(_:)` changes it and relocalizes.
@MainActor
@Observable
public final class RoomMapLibrary {
    /// Newest first.
    public private(set) var records: [RoomMapRecord] = []
    public private(set) var active: RoomMapRecord?
    /// Layout of `active`, named after it, in the frame poses are reported in
    /// once relocalized.
    public private(set) var activeLayout: JBRoomMap?

    @ObservationIgnored private let store: RoomMapStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let logger = Logger(subsystem: "JBotSpatial", category: "Maps")
    private static let activeKey = "spatial.activeRoomMap"

    public init(store: RoomMapStore = .standard(), defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        do {
            records = try store.records()
        } catch {
            logger.error("Listing room maps failed: \(error.localizedDescription)")
        }
        let activeID = defaults.string(forKey: Self.activeKey).flatMap(UUID.init(uuidString:))
        if let map = records.first(where: { $0.id == activeID }) { setActive(map) }
    }

    /// A partial snapshot would delete valid maps from the hub. Leave its previous
    /// library in place if any saved record or layout is unreadable.
    public func snapshot() async -> JBRoomLibrary? {
        do {
            return try await store.snapshot(of: records)
        } catch {
            logger.error("Reading room library failed: \(error.localizedDescription)")
            return nil
        }
    }

    public func rename(_ map: RoomMapRecord, to name: String) throws {
        let renamed = try store.rename(map.id, to: name)
        records = records.map { $0.id == map.id ? renamed : $0 }
        if active?.id == map.id {
            active = renamed
            activeLayout?.name = renamed.name
        }
        logger.info("Renamed map \(map.id) to \(name, privacy: .private)")
    }

    func delete(_ map: RoomMapRecord) throws {
        precondition(active?.id != map.id, "Deactivate a map before deleting it")
        try store.delete(map.id)
        records.removeAll { $0.id == map.id }
        if defaults.string(forKey: Self.activeKey) == map.id.uuidString {
            defaults.removeObject(forKey: Self.activeKey)
        }
        logger.info("Deleted map \(map.id)")
    }

    /// Makes `map` active; returns false and stays without a map when its
    /// layout cannot be read.
    @discardableResult
    func setActive(_ map: RoomMapRecord?) -> Bool {
        guard let map else {
            // Session startup can pass nil after an unsuccessful restore.
            if active != nil { defaults.removeObject(forKey: Self.activeKey) }
            suspendActiveMap()
            return true
        }
        do {
            try activate(map, layout: store.layout(for: map.id))
            return true
        } catch {
            logger.error("Reading layout of map \(map.id) failed: \(error.localizedDescription)")
            suspendActiveMap()
            return false
        }
    }

    /// A failed read must not erase the user's choice for the next launch.
    func suspendActiveMap() {
        active = nil
        activeLayout = nil
    }

    private func activate(_ map: RoomMapRecord, layout: JBRoomMap) {
        var named = layout
        named.name = map.name
        active = map
        activeLayout = named
        defaults.set(map.id.uuidString, forKey: Self.activeKey)
    }

    func worldMap(for map: RoomMapRecord) throws -> Data {
        try store.worldMap(for: map.id)
    }

    /// Saves a new map off the main actor and makes it active.
    func add(_ record: RoomMapRecord, worldMap: Data, layout: JBRoomMap, room: Data?) async throws {
        guard layout.id == record.id.uuidString else { throw RoomMapStore.StoreError.invalidLayout(record.id) }
        try await Self.write(record, worldMap: worldMap, layout: layout, room: room, to: store)
        records.insert(record, at: 0)
        activate(record, layout: layout)
        logger.info("Saved map \(record.id): world map \(worldMap.count) bytes, \(layout.surfaces.count) surfaces")
    }

    @concurrent
    private nonisolated static func write(
        _ record: RoomMapRecord,
        worldMap: Data,
        layout: JBRoomMap,
        room: Data?,
        to store: RoomMapStore,
    ) async throws {
        try store.save(record, worldMap: worldMap, layout: layout, room: room)
    }
}
