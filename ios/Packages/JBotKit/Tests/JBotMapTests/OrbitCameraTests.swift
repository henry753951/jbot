import CoreGraphics
import Foundation
@testable import JBotMap
import JBotSpatial
import simd
import Testing

struct OrbitCameraTests {
    private let lens = MapLens(size: CGSize(width: 390, height: 520))
    private let room = RoomExtent(lower: SIMD3(-2.2, -0.9, -1.6), upper: SIMD3(2.2, 1.6, 1.6))

    private func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
        hypot(first.x - second.x, first.y - second.y)
    }

    @Test func `looking straight down matches the 2D map point for point`() throws {
        let bounds = try #require(MapBounds([SIMD2(-2.2, -1.6), SIMD2(2.2, 1.6)]))
        let viewport = MapViewport(
            fitting: bounds,
            in: lens.size,
            margin: MapFit.margin,
            minimumSpan: MapFit.minimumSpan,
        )
        let camera = OrbitCamera.topDown(matching: viewport, floorHeight: -0.9, lens: lens)
        for point in [SIMD2<Float>(0, 0), SIMD2(-2.2, -1.6), SIMD2(2.2, 1.6), SIMD2(1.3, -0.4)] {
            let projected = try #require(camera.project(SIMD3(point.x, -0.9, point.y), lens: lens))
            #expect(distance(projected, viewport.point(for: point)) < 0.01)
        }
    }

    @Test func `the 3D marker sits where the 2D marker sits`() throws {
        let pose = DevicePose(
            position: SIMD3(1.1, 0.15, -0.7),
            orientation: simd_quatf(angle: 0.8, axis: SIMD3(0, 1, 0)),
            tracking: .tracking,
            capturedAt: .now,
        )
        let position = SIMD2(pose.position.x, pose.position.z)
        let viewport = MapViewport(framing: nil, trail: [SIMD2(-1, 0.5)], position: position, in: lens.size)
        let camera = OrbitCamera.topDown(matching: viewport, floorHeight: 0, lens: lens)
        let marker = try #require(camera.project(SIMD3(pose.position.x, 0, pose.position.z), lens: lens))
        #expect(distance(marker, viewport.point(for: position)) < 0.01)
    }

    @Test func `with no turn, +x is right and -z is up the screen, as in 2D`() throws {
        let camera = OrbitCamera(target: .zero, yaw: 0, pitch: OrbitCamera.overviewPitch, distance: 6)
        let center = try #require(camera.project(.zero, lens: lens))
        let right = try #require(camera.project(SIMD3(1, 0, 0), lens: lens))
        let ahead = try #require(camera.project(SIMD3(0, 0, -1), lens: lens))
        #expect(right.x > center.x + 1 && abs(right.y - center.y) < 1e-3)
        #expect(ahead.y < center.y - 1 && abs(ahead.x - center.x) < 1e-3)
    }

    @Test(arguments: [Float(0), 0.7, -2.4, .pi])
    func `fitting shows every corner of the room, as close as it can`(yaw: Float) throws {
        let inset: Float = 16
        let camera = OrbitCamera.fitting(room, yaw: yaw, lens: lens, inset: inset)
        let points = try room.corners.map { try #require(camera.project($0, lens: lens)) }
        let tolerance: CGFloat = 0.01
        let low = CGFloat(inset) - tolerance
        for point in points {
            #expect(point.x >= low && point.x <= lens.size.width - low)
            #expect(point.y >= low && point.y <= lens.size.height - low)
        }
        let margins = points.flatMap { [$0.x, lens.size.width - $0.x, $0.y, lens.size.height - $0.y] }
        #expect(abs((margins.min() ?? 0) - CGFloat(inset)) < 0.05)
    }

    @Test(arguments: [SIMD2<Float>(0, -1), SIMD2(1, 0), SIMD2(-0.6, 0.8), SIMD2(0.28, 0.96)])
    func `following the heading looks the way the device faces`(heading: SIMD2<Float>) {
        let camera = OrbitCamera(target: .zero, yaw: OrbitCamera.yaw(facing: heading), pitch: 0.6, distance: 4)
        let forward = simd_normalize(SIMD2(camera.forward.x, camera.forward.z))
        #expect(simd_distance(forward, heading) < 1e-5)
    }

    @Test func `the marker's yaw turns -z onto the pose heading`() {
        let pose = DevicePose(
            position: .zero,
            orientation: simd_quatf(angle: 2.1, axis: SIMD3(0, 1, 0)),
            tracking: .tracking,
            capturedAt: .now,
        )
        let marker = simd_quatf(angle: OrbitCamera.yaw(facing: pose.planarHeading), axis: SIMD3(0, 1, 0))
        let forward = marker.act(SIMD3(0, 0, -1))
        #expect(simd_distance(SIMD2(forward.x, forward.z), pose.planarHeading) < 1e-5)
    }

    @Test func `limits keep the eye above the floor and the target near the room`() {
        let limits = OrbitLimits(extent: room, floorHeight: room.lower.y)
        let wild = OrbitCamera(target: SIMD3(40, room.lower.y, -40), yaw: 1, pitch: -0.5, distance: 500)
        let clamped = wild.clamped(to: limits)
        #expect(clamped.eye.y >= room.lower.y + limits.clearance - 1e-4)
        #expect(clamped.distance == limits.distance.upperBound)
        #expect(clamped.target.x <= room.upper.x + 1 && clamped.target.z >= room.lower.z - 1)
        let close = OrbitCamera(target: room.center, yaw: 0, pitch: 3, distance: 0.1).clamped(to: limits)
        #expect(close.pitch == .pi / 2)
        #expect(close.distance == limits.distance.lowerBound)
    }

    @Test func `a low orbit near the floor tilts up instead of going under it`() {
        let limits = OrbitLimits(extent: room, floorHeight: room.lower.y)
        var camera = OrbitCamera(target: SIMD3(0, room.lower.y, 0), yaw: 0, pitch: 0.5, distance: 1)
        camera.orbit(by: CGSize(width: 0, height: -1000))
        camera = camera.clamped(to: limits)
        #expect(camera.eye.y >= room.lower.y + limits.clearance - 1e-4)
    }

    @Test func `a two-finger drag moves the floor under the fingers`() throws {
        var camera = OrbitCamera(target: .zero, yaw: 0.9, pitch: .pi / 2, distance: 5)
        let before = try #require(camera.project(.zero, lens: lens))
        camera.pan(by: CGSize(width: 24, height: -10), lens: lens)
        let after = try #require(camera.project(.zero, lens: lens))
        #expect(abs(after.x - before.x - 24) < 0.01)
        #expect(abs(after.y - before.y + 10) < 0.01)
    }

    @Test func `easing turns the short way round`() {
        let start = OrbitCamera(target: .zero, yaw: 3, pitch: 1, distance: 4)
        let goal = OrbitCamera(target: SIMD3(2, 0, 0), yaw: -3, pitch: 1, distance: 4)
        let halfway = start.approaching(goal, fraction: 0.5)
        #expect(abs(abs(halfway.yaw) - .pi) < 1e-4)
        #expect(simd_distance(halfway.target, SIMD3(1, 0, 0)) < 1e-5)
        #expect(start.approaching(goal, fraction: 1).isClose(to: goal))
    }

    @Test func `smoothing settles in the time given`() {
        #expect(OrbitCamera.smoothingFraction(elapsed: 0) == 0)
        #expect(OrbitCamera.smoothingFraction(elapsed: 1 / 60) < OrbitCamera.smoothingFraction(elapsed: 1 / 30))
        #expect(OrbitCamera.smoothingFraction(elapsed: 0.35, settle: 0.35) > 0.98)
    }
}
