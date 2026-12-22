import Foundation
import JBotContracts
@testable import JBotSpatial
import RoomPlan
import simd
import Testing

struct RoomMapBuilderTests {
    let id = UUID()
    let scannedAt = Date(timeIntervalSince1970: 1_700_000_000.5)

    private func transform(yaw: Float, at position: SIMD3<Float>, scale: Float = 1) -> simd_float4x4 {
        var transform = simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)))
        transform.columns.0 *= scale
        transform.columns.1 *= scale
        transform.columns.2 *= scale
        transform.columns.3 = SIMD4(position, 1)
        return transform
    }

    @Test func `metadata is carried over`() {
        let map = RoomMapBuilder.roomMap(id: id, name: "Kitchen", scannedAt: scannedAt, elements: [])
        #expect(map.id == id.uuidString)
        #expect(map.name == "Kitchen")
        #expect(map.scannedAtUnixNs == 1_700_000_000_500_000_000)
        #expect(map.surfaces.isEmpty && map.objects.isEmpty)
    }

    @Test func `surfaces keep kind, centre and size in the world frame`() throws {
        let wall = RoomMapBuilder.Element(
            kind: .surface(.wall),
            transform: transform(yaw: .pi / 2, at: [2, 1.25, -0.5]),
            dimensions: [3.2, 2.5, 0],
        )
        let map = RoomMapBuilder.roomMap(id: id, name: "", scannedAt: scannedAt, elements: [wall])
        let surface = try #require(map.surfaces.first)
        #expect(surface.kind == .wall)
        #expect(surface.pose.simdPosition == SIMD3(2, 1.25, -0.5))
        #expect(surface.size.simd == SIMD3(3.2, 2.5, 0))
        // The wall's width axis (local +x) turns to -z with a quarter turn about +y.
        let widthAxis = surface.pose.simdOrientation.act(SIMD3(1, 0, 0))
        #expect(simd_distance(widthAxis, SIMD3(0, 0, -1)) < 1e-5)
    }

    @Test func `polygon corners are rotated and translated into world coordinates`() throws {
        var floor = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        floor.columns.3 = [3, 1, -2, 1]
        let element = RoomMapBuilder.Element(
            kind: .surface(.floor),
            transform: floor,
            dimensions: [4, 2, 0],
            polygonCorners: [[-2, -1, 0], [2, -1, 0], [0, 1, 0]],
        )
        let map = RoomMapBuilder.roomMap(id: id, name: "", scannedAt: scannedAt, elements: [element])
        let floorSurface = try #require(map.surfaces.first)
        let expected: [SIMD3<Float>] = [[1, 1, -1], [5, 1, -1], [3, 1, -3]]
        #expect(floorSurface.polygon.count == expected.count)
        for (point, target) in zip(floorSurface.polygon, expected) {
            #expect(simd_distance(point.simd, target) < 1e-5)
        }
    }

    @Test func `objects keep category, centre and size`() throws {
        let sofa = RoomMapBuilder.Element(
            kind: .object("sofa"),
            transform: transform(yaw: .pi, at: [-1, 0.4, 1]),
            dimensions: [2, 0.8, 0.9],
        )
        let map = RoomMapBuilder.roomMap(id: id, name: "", scannedAt: scannedAt, elements: [sofa])
        let object = try #require(map.objects.first)
        #expect(map.surfaces.isEmpty)
        #expect(object.category == "sofa")
        #expect(object.pose.simdPosition == SIMD3(-1, 0.4, 1))
        #expect(object.size.simd == SIMD3(2, 0.8, 0.9))
        let forward = object.pose.simdOrientation.act(SIMD3(0, 0, 1))
        #expect(simd_distance(forward, SIMD3(0, 0, -1)) < 1e-5)
    }

    @Test func `orientation is a unit rotation even if the transform carries scale`() {
        let element = RoomMapBuilder.Element(
            kind: .object("table"),
            transform: transform(yaw: 0.7, at: .zero, scale: 1.5),
            dimensions: [1, 1, 1],
        )
        let pose = RoomMapBuilder.roomMap(id: id, name: "", scannedAt: scannedAt, elements: [element]).objects[0].pose
        let rotation = pose.simdOrientation
        #expect(abs(simd_length(rotation.vector) - 1) < 1e-5)
        #expect(abs(rotation.angle - 0.7) < 1e-5)
    }

    @Test func `every RoomPlan surface category maps to its contract kind`() {
        #expect(RoomMapBuilder.surfaceKind(.wall) == .wall)
        #expect(RoomMapBuilder.surfaceKind(.door(isOpen: true)) == .door)
        #expect(RoomMapBuilder.surfaceKind(.door(isOpen: false)) == .door)
        #expect(RoomMapBuilder.surfaceKind(.window) == .window)
        #expect(RoomMapBuilder.surfaceKind(.opening) == .opening)
        #expect(RoomMapBuilder.surfaceKind(.floor) == .floor)
    }

    @Test func `object categories are distinct lower snake case names`() {
        let names = CapturedRoom.Object.Category.allCases.map(RoomMapBuilder.categoryName)
        #expect(Set(names).count == names.count)
        #expect(!names.contains("unknown"))
        for name in names {
            #expect(name.allSatisfy { $0.isLowercase || $0 == "_" }, "\(name)")
        }
        #expect(RoomMapBuilder.categoryName(.washerDryer) == "washer_dryer")
    }
}
