import Foundation
import JBotContracts
@testable import JBotSpatial
import Testing

struct RoomMapStoreTests {
    let store = RoomMapStore(directory: .temporaryDirectory.appending(path: "RoomMapStoreTests-\(UUID().uuidString)"))

    private func layout(id: UUID, walls: Int) -> JBRoomMap {
        var map = JBRoomMap()
        map.id = id.uuidString
        for _ in 0 ..< walls {
            var wall = JBRoomSurface()
            wall.kind = .wall
            wall.size.x = 2
            map.surfaces.append(wall)
        }
        return map
    }

    @Test func `an empty store lists no maps`() throws {
        #expect(try store.records().isEmpty)
    }

    @Test func `a saved map reads back whole`() throws {
        let record = RoomMapRecord(id: UUID(), name: "Office", createdAt: Date(timeIntervalSince1970: 1000))
        let worldMap = Data((0 ..< 4096).map { UInt8($0 % 251) })
        try store.save(record, worldMap: worldMap, layout: layout(id: record.id, walls: 3), room: Data("{}".utf8))
        #expect(try store.records() == [record])
        #expect(try store.worldMap(for: record.id) == worldMap)
        #expect(try store.layout(for: record.id) == layout(id: record.id, walls: 3))
    }

    @Test func `maps list newest first and ignore unfinished writes`() throws {
        let older = RoomMapRecord(id: UUID(), name: "A", createdAt: Date(timeIntervalSince1970: 1))
        let newer = RoomMapRecord(id: UUID(), name: "B", createdAt: Date(timeIntervalSince1970: 2))
        try store.save(older, worldMap: Data([1]), layout: JBRoomMap(), room: nil)
        try store.save(newer, worldMap: Data([2]), layout: JBRoomMap(), room: nil)
        try FileManager.default.createDirectory(
            at: store.directory.appending(path: ".staging-\(UUID().uuidString)"),
            withIntermediateDirectories: false,
        )
        #expect(try store.records() == [newer, older])
    }

    @Test func `rename changes only the name`() throws {
        let record = RoomMapRecord(id: UUID(), name: "Old", createdAt: .now)
        try store.save(record, worldMap: Data([7]), layout: JBRoomMap(), room: nil)
        let renamed = try store.rename(record.id, to: "New")
        #expect(renamed.name == "New")
        #expect(renamed.id == record.id && renamed.createdAt == record.createdAt)
        #expect(try store.records() == [renamed])
        #expect(try store.worldMap(for: record.id) == Data([7]))
    }

    @Test func `delete removes every file of the map`() throws {
        let record = RoomMapRecord(id: UUID(), name: "Gone", createdAt: .now)
        try store.save(record, worldMap: Data([1]), layout: JBRoomMap(), room: nil)
        try store.delete(record.id)
        #expect(try store.records().isEmpty)
        #expect(throws: RoomMapStore.StoreError.notFound(record.id)) { try store.worldMap(for: record.id) }
    }

    @MainActor
    @Test func `the library restores the active map across launches`() async throws {
        let defaults = try #require(UserDefaults(suiteName: "RoomMapStoreTests-\(UUID().uuidString)"))
        let library = RoomMapLibrary(store: store, defaults: defaults)
        let record = RoomMapRecord(id: UUID(), name: "Lab", createdAt: .now)
        try await library.add(record, worldMap: Data([1]), layout: layout(id: record.id, walls: 4), room: nil)
        #expect(library.active == record)
        #expect(library.activeLayout?.surfaces.count == 4)

        let relaunched = RoomMapLibrary(store: store, defaults: defaults)
        #expect(relaunched.active == record)
        #expect(relaunched.activeLayout?.name == "Lab")

        try relaunched.rename(record, to: "Workshop")
        #expect(relaunched.activeLayout?.name == "Workshop")
        relaunched.setActive(nil)
        #expect(RoomMapLibrary(store: store, defaults: defaults).active == nil)
    }
}
