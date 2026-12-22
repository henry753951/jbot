import Foundation
import JBotContracts
import RoomPlan
import SwiftProtobuf

public struct RoomMapRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public let createdAt: Date

    public init(id: UUID, name: String, createdAt: Date) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

/// Saved room maps on disk, one directory per map:
///
/// - `map.json`: the `RoomMapRecord`
/// - `worldmap.arexperience`: the archived `ARWorldMap`, for relocalization
/// - `layout.pb`: the contract `RoomMap` built from the scan, in the world map's frame
/// - `room.json`: the RoomPlan `CapturedRoom`, when the map came from RoomPlan
///
/// A map's files are written to a staging directory and moved into place in one
/// step, so a map is either complete or absent.
public struct RoomMapStore: Sendable {
    public enum StoreError: Error, Equatable {
        case notFound(UUID)
        case incompleteLibrary
        case invalidLayout(UUID)
    }

    public let directory: URL

    private static let recordFile = "map.json"
    private static let worldMapFile = "worldmap.arexperience"
    private static let layoutFile = "layout.pb"
    private static let roomFile = "room.json"
    private static let stagingPrefix = ".staging-"

    public init(directory: URL) {
        self.directory = directory
    }

    /// `Application Support/RoomMaps`.
    public static func standard() -> RoomMapStore {
        RoomMapStore(directory: URL.applicationSupportDirectory.appending(
            path: "RoomMaps",
            directoryHint: .isDirectory,
        ))
    }

    /// All complete maps, newest first.
    public func records() throws -> [RoomMapRecord] {
        try mapDirectories()
            .compactMap { try? record(at: $0) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private func mapDirectories() throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { UUID(uuidString: $0.lastPathComponent) != nil }
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    @concurrent
    func snapshot(of records: [RoomMapRecord]) async throws -> JBRoomLibrary {
        let directories = try mapDirectories()
        guard Set(directories.map(\.lastPathComponent)) == Set(records.map(\.id.uuidString)) else {
            throw StoreError.incompleteLibrary
        }
        var library = JBRoomLibrary()
        library.maps = try records.map { record in
            var map = try layout(for: record.id)
            map.name = record.name
            return map
        }
        return library
    }

    public func save(_ record: RoomMapRecord, worldMap: Data, layout: JBRoomMap, room: Data?) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let staging = directory.appending(path: Self.stagingPrefix + UUID().uuidString, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            try JSONEncoder().encode(record).write(to: staging.appending(path: Self.recordFile))
            try worldMap.write(to: staging.appending(path: Self.worldMapFile))
            try (layout.serializedBytes() as Data).write(to: staging.appending(path: Self.layoutFile))
            if let room {
                try room.write(to: staging.appending(path: Self.roomFile))
            }
            try fileManager.moveItem(at: staging, to: mapDirectory(record.id))
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    public func worldMap(for id: UUID) throws -> Data {
        try Data(contentsOf: existingMapDirectory(id).appending(path: Self.worldMapFile))
    }

    public func layout(for id: UUID) throws -> JBRoomMap {
        let directory = try existingMapDirectory(id)
        let data = try Data(contentsOf: directory.appending(path: Self.layoutFile))
        var layout = try JBRoomMap(serializedBytes: data)
        guard layout.id == id.uuidString else { throw StoreError.invalidLayout(id) }
        // Older layouts lack both fields. The optional local capture can restore
        // them without changing the scan timestamp or reordering annotation keys.
        guard layout.sections.isEmpty,
              layout.surfaces.allSatisfy(\.polygon.isEmpty),
              let capture = try? Data(contentsOf: directory.appending(path: Self.roomFile)),
              let room = try? JSONDecoder().decode(CapturedRoom.self, from: capture) else { return layout }
        layout.sections = room.sections.map { RoomMapBuilder.section($0.label, center: $0.center) }
        let floors = layout.surfaces.indices.filter { layout.surfaces[$0].kind == .floor }
        if floors.count == room.floors.count {
            for (index, floor) in zip(floors, room.floors) {
                layout.surfaces[index].polygon = RoomMapBuilder.polygon(floor.polygonCorners, in: floor.transform)
            }
        }
        return layout
    }

    public func rename(_ id: UUID, to name: String) throws -> RoomMapRecord {
        let directory = try existingMapDirectory(id)
        var record = try record(at: directory)
        record.name = name
        try JSONEncoder().encode(record).write(to: directory.appending(path: Self.recordFile), options: .atomic)
        return record
    }

    public func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: existingMapDirectory(id))
    }

    private func mapDirectory(_ id: UUID) -> URL {
        directory.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private func existingMapDirectory(_ id: UUID) throws -> URL {
        let url = mapDirectory(id)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw StoreError.notFound(id)
        }
        return url
    }

    private func record(at directory: URL) throws -> RoomMapRecord {
        let data = try Data(contentsOf: directory.appending(path: Self.recordFile))
        let record = try JSONDecoder().decode(RoomMapRecord.self, from: data)
        guard directory.lastPathComponent == record.id.uuidString else { throw StoreError.incompleteLibrary }
        return record
    }
}
