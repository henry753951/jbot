import Foundation
import JBotContracts
import RoomPlan
import simd

/// Builds the contract `RoomMap` from a RoomPlan scan.
///
/// Frames: RoomPlan reports every element's `transform` in the world frame of
/// the `ARSession` it captured on. The scan and the saved `ARWorldMap` share
/// that session, and relocalizing restores its frame, so element poses carry
/// over unchanged. Each element is centred on its transform; RoomPlan's
/// `dimensions` are width (local x), height (local y) and depth (local z), in
/// metres, which is the contract's `size` convention.
public enum RoomMapBuilder {
    public struct Element: Sendable {
        public enum Kind: Equatable, Sendable {
            case surface(JBSurfaceKind)
            /// A RoomPlan object category in lower snake case.
            case object(String)
        }

        public var kind: Kind
        public var transform: simd_float4x4
        public var dimensions: SIMD3<Float>

        /// Ordered corners in the surface's local plane.
        public var polygonCorners: [SIMD3<Float>]

        public init(
            kind: Kind,
            transform: simd_float4x4,
            dimensions: SIMD3<Float>,
            polygonCorners: [SIMD3<Float>] = [],
        ) {
            self.polygonCorners = polygonCorners
            self.kind = kind
            self.transform = transform
            self.dimensions = dimensions
        }
    }

    public static func roomMap(id: UUID, name: String, scannedAt: Date, elements: [Element]) -> JBRoomMap {
        var map = JBRoomMap()
        map.id = id.uuidString
        map.name = name
        map.scannedAtUnixNs = UInt64(max(0, scannedAt.timeIntervalSince1970 * 1_000_000_000))
        for element in elements {
            switch element.kind {
            case let .surface(kind):
                var surface = JBRoomSurface()
                surface.kind = kind
                surface.pose = pose(element.transform)
                surface.size = vector(element.dimensions)
                surface.polygon = polygon(element.polygonCorners, in: element.transform)
                map.surfaces.append(surface)
            case let .object(category):
                var object = JBRoomObject()
                object.category = category
                object.pose = pose(element.transform)
                object.size = vector(element.dimensions)
                map.objects.append(object)
            }
        }
        return map
    }

    public static func roomMap(from room: CapturedRoom, id: UUID, name: String, scannedAt: Date) -> JBRoomMap {
        let surfaces = (room.walls + room.doors + room.windows + room.openings + room.floors).map {
            let kind = surfaceKind($0.category)
            return Element(
                kind: .surface(kind),
                transform: $0.transform,
                dimensions: $0.dimensions,
                polygonCorners: kind == .floor ? $0.polygonCorners : [],
            )
        }
        let objects = room.objects.map {
            Element(kind: .object(categoryName($0.category)), transform: $0.transform, dimensions: $0.dimensions)
        }
        var map = roomMap(id: id, name: name, scannedAt: scannedAt, elements: surfaces + objects)
        map.sections = room.sections.map { section($0.label, center: $0.center) }
        return map
    }

    static func polygon(_ corners: [SIMD3<Float>], in transform: simd_float4x4) -> [JBVector3] {
        corners.map { corner in
            let world = transform * SIMD4(corner, 1)
            return vector(SIMD3(world.x, world.y, world.z))
        }
    }

    static func section(_ label: CapturedRoom.Section.Label, center: SIMD3<Float>) -> JBRoomSection {
        var section = JBRoomSection()
        section.label = switch label {
        case .livingRoom: "living_room"
        case .diningRoom: "dining_room"
        case .bedroom: "bedroom"
        case .bathroom: "bathroom"
        case .kitchen: "kitchen"
        case .unidentified: "unidentified"
        @unknown default: "unidentified"
        }
        section.center = vector(center)
        return section
    }

    public static func surfaceKind(_ category: CapturedRoom.Surface.Category) -> JBSurfaceKind {
        switch category {
        case .wall: .wall
        case .door: .door
        case .window: .window
        case .opening: .opening
        case .floor: .floor
        @unknown default: .unspecified
        }
    }

    public static func categoryName(_ category: CapturedRoom.Object.Category) -> String {
        switch category {
        case .storage: "storage"
        case .refrigerator: "refrigerator"
        case .stove: "stove"
        case .bed: "bed"
        case .sink: "sink"
        case .washerDryer: "washer_dryer"
        case .toilet: "toilet"
        case .bathtub: "bathtub"
        case .oven: "oven"
        case .dishwasher: "dishwasher"
        case .table: "table"
        case .sofa: "sofa"
        case .chair: "chair"
        case .fireplace: "fireplace"
        case .television: "television"
        case .stairs: "stairs"
        @unknown default: "unknown"
        }
    }

    /// The rigid part of `transform`. Scale, which RoomPlan transforms should
    /// not carry, is divided out so the quaternion stays a pure rotation.
    static func pose(_ transform: simd_float4x4) -> JBPose {
        let columns = [transform.columns.0, transform.columns.1, transform.columns.2].map {
            simd_normalize(SIMD3($0.x, $0.y, $0.z))
        }
        let rotation = simd_quatf(simd_float3x3(columns[0], columns[1], columns[2])).normalized
        var orientation = JBQuaternion()
        orientation.x = rotation.imag.x
        orientation.y = rotation.imag.y
        orientation.z = rotation.imag.z
        orientation.w = rotation.real
        var pose = JBPose()
        pose.position = vector(SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z))
        pose.orientation = orientation
        return pose
    }

    private static func vector(_ value: SIMD3<Float>) -> JBVector3 {
        var vector = JBVector3()
        vector.x = value.x
        vector.y = value.y
        vector.z = value.z
        return vector
    }
}

public extension JBPose {
    var simdPosition: SIMD3<Float> {
        SIMD3(position.x, position.y, position.z)
    }

    var simdOrientation: simd_quatf {
        simd_quatf(ix: orientation.x, iy: orientation.y, iz: orientation.z, r: orientation.w)
    }
}

public extension JBVector3 {
    var simd: SIMD3<Float> {
        SIMD3(x, y, z)
    }
}
