import JBotContracts
@testable import JBotMap
import JBotSpatial
import simd
import Testing

struct RoomGeometryTests {
    @Test func picking() {
        let box = OrientedBox(center: .zero, rotation: simd_quatf(angle: 0, axis: [0, 1, 0]), size: [2, 1, 2])
        #expect(box.hitDistance(from: [0, 0, 3], along: [0, 0, -1]) == 2)
        #expect(box.hitDistance(from: [0, 1, 3], along: [0, 0, -1]) == nil)
        #expect(box.hitDistance(from: [0, 0, 3], along: [0, 0, 1]) == nil)
    }

    private func surface(_ kind: JBSurfaceKind, at position: SIMD3<Float>, yaw: Float = 0, size: SIMD3<Float>)
        -> JBRoomSurface
    {
        var surface = JBRoomSurface()
        surface.kind = kind
        surface.pose = pose(position, rotation: simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)))
        surface.size = vector(size)
        return surface
    }

    private func pose(_ position: SIMD3<Float>, rotation: simd_quatf) -> JBPose {
        var pose = JBPose()
        pose.position = vector(position)
        pose.orientation.x = rotation.imag.x
        pose.orientation.y = rotation.imag.y
        pose.orientation.z = rotation.imag.z
        pose.orientation.w = rotation.real
        return pose
    }

    private func vector(_ value: SIMD3<Float>) -> JBVector3 {
        var vector = JBVector3()
        vector.x = value.x
        vector.y = value.y
        vector.z = value.z
        return vector
    }

    private func map(_ surfaces: [JBRoomSurface]) -> JBRoomMap {
        var map = JBRoomMap()
        map.surfaces = surfaces
        return map
    }

    /// The wall-plane rectangle a piece covers, as (u, v) from `wallCenter`.
    private func rect(of piece: OrientedBox, wallCenter: SIMD3<Float>, rotation: simd_quatf) -> WallRect {
        let center = rotation.inverse.act(piece.center - wallCenter)
        let half = SIMD2(piece.size.x, piece.size.y) / 2
        return WallRect(lower: SIMD2(center.x, center.y) - half, upper: SIMD2(center.x, center.y) + half)
    }

    @Test func `a wall without openings is one slab on its floor plan segment`() throws {
        let wall = surface(.wall, at: [2, 1.25, 0], yaw: -.pi / 2, size: [3, 2.5, 0])
        let geometry = RoomGeometry(map([wall]))
        let piece = try #require(geometry.wallPieces.first)
        #expect(geometry.wallPieces.count == 1)
        #expect(simd_distance(piece.center, SIMD3(2, 1.25, 0)) < 1e-5)
        #expect(simd_distance(piece.size, SIMD3(3, 2.5, RoomGeometry.wallThickness)) < 1e-5)
        // The slab's bottom edge projects onto the 2D wall line.
        let segment = try #require(geometry.plan.walls.first)
        let halfWidth = piece.rotation.act(SIMD3(piece.size.x / 2, 0, 0))
        let ends = [piece.center - halfWidth, piece.center + halfWidth].map { SIMD2($0.x, $0.z) }
        #expect(simd_distance(ends[0], segment.start) < 1e-5)
        #expect(simd_distance(ends[1], segment.end) < 1e-5)
    }

    @Test func `a door cuts its wall, leaving the rest of the wall around it`() {
        let wall = surface(.wall, at: [0, 1.25, -1.6], size: [4, 2.5, 0])
        // Turned to face the other way, as RoomPlan often reports doors.
        let door = surface(.door, at: [1, 1, -1.6], yaw: .pi, size: [0.9, 2, 0])
        let geometry = RoomGeometry(map([wall, door]))
        let rotation = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
        let pieces = geometry.wallPieces.map { rect(of: $0, wallCenter: [0, 1.25, -1.6], rotation: rotation) }
        let hole = WallRect(lower: SIMD2(0.55, -1.25), upper: SIMD2(1.45, 0.75))
        #expect(abs(pieces.map(\.area).reduce(0, +) - (4 * 2.5 - hole.area)) < 1e-4)
        #expect(pieces.allSatisfy { $0.clipped(to: hole) == nil })
        #expect(pieces.count == 3)
        #expect(geometry.panels.map(\.kind) == [.door])
    }

    @Test func `solids cover the wall exactly once around every hole`() {
        let wall = WallRect(lower: SIMD2(-2, -1.25), upper: SIMD2(2, 1.25))
        let holes = [
            WallRect(lower: SIMD2(-1.6, -0.2), upper: SIMD2(-0.4, 1)),
            WallRect(lower: SIMD2(0.5, -1.25), upper: SIMD2(1.4, 0.75)),
            // Reaches past the wall's end; only the part on the wall counts.
            WallRect(lower: SIMD2(1.8, -0.5), upper: SIMD2(2.5, 0.5)),
        ]
        let solids = WallCutter.solids(of: wall, minus: holes)
        let holeArea = holes.compactMap { $0.clipped(to: wall) }.map(\.area).reduce(0, +)
        #expect(abs(solids.map(\.area).reduce(0, +) - (wall.area - holeArea)) < 1e-4)
        for solid in solids {
            #expect(holes.allSatisfy { $0.clipped(to: solid) == nil })
            #expect(solid.clipped(to: wall) == solid)
        }
        for (index, solid) in solids.enumerated() {
            #expect(solids[(index + 1)...].allSatisfy { $0.clipped(to: solid) == nil })
        }
    }

    @Test func `the outline breaks where a door meets the floor`() {
        let wall = WallRect(lower: SIMD2(-2, -1.25), upper: SIMD2(2, 1.25))
        let door = WallRect(lower: SIMD2(0.5, -1.25), upper: SIMD2(1.5, 0.75))
        let sides = WallCutter.outline(of: wall, holes: [door])
        let bottom = sides.filter { $0.start.y == -1.25 && $0.end.y == -1.25 }
        #expect(bottom.count == 2)
        #expect(bottom.allSatisfy { max($0.start.x, $0.end.x) <= 0.5 || min($0.start.x, $0.end.x) >= 1.5 })
        // Wall ends, top, two bottom pieces, and the door's sides and lintel.
        #expect(sides.count == 2 + 1 + 2 + 3)
    }

    @Test func `an opening away from every wall stands on its own`() {
        let wall = surface(.wall, at: [0, 1.25, -1.6], size: [4, 2.5, 0])
        let window = surface(.window, at: [0, 1.4, 1.6], size: [1.2, 1.2, 0])
        let geometry = RoomGeometry(map([wall, window]))
        #expect(geometry.wallPieces.count == 1)
        #expect(geometry.panels.count == 1)
        // The wall's four sides and the window's own outline.
        #expect(geometry.edges.count == 4 + 4)
    }

    @Test func `the extent runs from the floor to the top of the tallest wall`() throws {
        var floor = surface(.floor, at: [0, -0.9, 0], size: [4, 3, 0])
        floor.pose = pose([0, -0.9, 0], rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        let wall = surface(.wall, at: [0, 0.35, -1.5], size: [4, 2.5, 0])
        let geometry = RoomGeometry(map([floor, wall]))
        let extent = try #require(geometry.extent)
        #expect(geometry.floorHeight == -0.9)
        #expect(abs(extent.lower.y - -0.9) < 1e-5)
        #expect(abs(extent.upper.y - 1.6) < 1e-5)
        #expect(simd_distance(SIMD2(extent.lower.x, extent.lower.z), SIMD2(-2, -1.5)) < 1e-5)
    }

    @Test func `an empty layout has no extent and stands on the origin`() {
        let geometry = RoomGeometry(JBRoomMap())
        #expect(geometry.extent == nil)
        #expect(geometry.floorHeight == 0)
        #expect(geometry.wallPieces.isEmpty && geometry.edges.isEmpty)
    }

    @Test func `objects are grouped the way the dashboard colours them`() {
        var map = JBRoomMap()
        map.objects = ["sofa", "chair", "table", "storage", "bed", "oven", "television"].map { category in
            var object = JBRoomObject()
            object.category = category
            object.pose = pose(.zero, rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
            object.size = vector(SIMD3(1, 1, 1))
            return object
        }
        let kinds = RoomGeometry(map).objects.map(\.kind)
        #expect(kinds == [.seating, .seating, .table, .storage, .bed, .fixture, .other])
    }
}
