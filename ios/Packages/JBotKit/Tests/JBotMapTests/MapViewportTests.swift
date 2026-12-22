import CoreGraphics
import JBotContracts
@testable import JBotMap
import simd
import Testing

struct MapViewportTests {
    @Test func `a room fills the view with its margin, centred`() throws {
        let bounds = try #require(MapBounds([SIMD2(-2, -1), SIMD2(2, 1)]))
        let viewport = MapViewport(fitting: bounds, in: CGSize(width: 500, height: 300), margin: 0.5, minimumSpan: 1)
        // 5 m across 500 pt is the tighter fit; 3 m tall at 100 pt/m is 300 pt.
        #expect(viewport.scale == 100)
        #expect(viewport.point(for: SIMD2(0, 0)) == CGPoint(x: 250, y: 150))
        #expect(viewport.point(for: SIMD2(2.5, 1.5)) == CGPoint(x: 500, y: 300))
    }

    @Test func `the tighter axis decides the scale and the other is centred`() throws {
        let bounds = try #require(MapBounds([SIMD2(0, 0), SIMD2(4, 1)]))
        let viewport = MapViewport(fitting: bounds, in: CGSize(width: 200, height: 200), margin: 0, minimumSpan: 0)
        #expect(viewport.scale == 50)
        #expect(viewport.point(for: SIMD2(0, 0.5)) == CGPoint(x: 0, y: 100))
    }

    @Test func `small rooms show at least the minimum span`() throws {
        let bounds = try #require(MapBounds([SIMD2(1, 1), SIMD2(1.2, 1.2)]))
        let viewport = MapViewport(fitting: bounds, in: CGSize(width: 400, height: 400), margin: 0.1, minimumSpan: 4)
        #expect(viewport.scale == 100)
        #expect(simd_distance(viewport.center, SIMD2(1.1, 1.1)) < 1e-6)
    }

    @Test func `no bounds shows the minimum span around the origin`() {
        let viewport = MapViewport(fitting: nil, in: CGSize(width: 100, height: 200), margin: 1, minimumSpan: 4)
        #expect(viewport.scale == 25)
        #expect(viewport.point(for: .zero) == CGPoint(x: 50, y: 100))
    }

    @Test func `live position extends both axes of the trail without a plan`() {
        let view = MapViewport(
            framing: nil,
            trail: [[1, 0], [3, 4]],
            position: [-3, 6],
            in: CGSize(width: 350, height: 350),
        )
        #expect(view.center == [0, 3])
        #expect(view.scale == 50)
    }

    @Test func `world(at:) inverts point(for:)`() throws {
        let bounds = try #require(MapBounds([SIMD2(-3, 2), SIMD2(1, 5)]))
        let viewport = MapViewport(fitting: bounds, in: CGSize(width: 390, height: 260), margin: 0.5, minimumSpan: 4)
        for world in [SIMD2<Float>(-3, 2), SIMD2(0.25, 4.5), SIMD2(10, -7)] {
            #expect(simd_distance(viewport.world(at: viewport.point(for: world)), world) < 1e-4)
        }
    }
}

struct RoomFloorPlanTests {
    private func pose(_ position: SIMD3<Float>, yaw: Float) -> JBPose {
        let rotation = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        var pose = JBPose()
        pose.position.x = position.x
        pose.position.y = position.y
        pose.position.z = position.z
        pose.orientation.x = rotation.imag.x
        pose.orientation.y = rotation.imag.y
        pose.orientation.z = rotation.imag.z
        pose.orientation.w = rotation.real
        return pose
    }

    private func size(_ x: Float, _ y: Float, _ z: Float) -> JBVector3 {
        var size = JBVector3()
        size.x = x
        size.y = y
        size.z = z
        return size
    }

    @Test func `walls project to floor segments across their width`() throws {
        var wall = JBRoomSurface()
        wall.kind = .wall
        wall.pose = pose([2, 1.25, 0], yaw: -.pi / 2)
        wall.size = size(3, 2.5, 0)
        var map = JBRoomMap()
        map.surfaces = [wall]
        let plan = RoomFloorPlan(map)
        let segment = try #require(plan.walls.first)
        let ends = [segment.start, segment.end].sorted { $0.y < $1.y }
        #expect(simd_distance(ends[0], SIMD2(2, -1.5)) < 1e-5)
        #expect(simd_distance(ends[1], SIMD2(2, 1.5)) < 1e-5)
        let bounds = try #require(plan.bounds)
        #expect(simd_distance(bounds.lower, SIMD2(2, -1.5)) < 1e-5)
    }

    @Test func `openings are kept apart from walls`() {
        var map = JBRoomMap()
        for kind in [JBSurfaceKind.door, .window, .opening] {
            var surface = JBRoomSurface()
            surface.kind = kind
            surface.pose = pose(.zero, yaw: 0)
            surface.size = size(1, 2, 0)
            map.surfaces.append(surface)
        }
        let plan = RoomFloorPlan(map)
        #expect(plan.walls.isEmpty)
        #expect(plan.doors.count == 1 && plan.windows.count == 1 && plan.openings.count == 1)
    }

    @Test func `objects project to their rotated footprint`() throws {
        var table = JBRoomObject()
        table.category = "table"
        table.pose = pose([1, 0.4, 1], yaw: .pi / 2)
        table.size = size(2, 0.8, 1)
        var map = JBRoomMap()
        map.objects = [table]
        let plan = RoomFloorPlan(map)
        let footprint = try #require(plan.objects.first)
        let bounds = try #require(MapBounds(footprint))
        // A quarter turn swaps the 2 m width onto z.
        #expect(simd_distance(bounds.lower, SIMD2(0.5, 0)) < 1e-5)
        #expect(simd_distance(bounds.upper, SIMD2(1.5, 2)) < 1e-5)
    }

    @Test func `an empty layout has no bounds`() {
        #expect(RoomFloorPlan(JBRoomMap()).bounds == nil)
    }
}
