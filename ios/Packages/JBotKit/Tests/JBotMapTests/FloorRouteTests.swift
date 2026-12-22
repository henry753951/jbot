import Foundation
import JBotContracts
@testable import JBotMap
import JBotSpatial
import simd
import Testing

struct FloorRouteTests {
    private func preview(_ points: [SIMD2<Float>]) -> JBRoutePreview {
        var message = JBRoutePreview()
        message.roomID = "studio"
        message.path = points.map { point in
            var vector = JBVector3()
            vector.x = point.x
            vector.z = point.y
            return vector
        }
        return message
    }

    private func route(_ message: JBRoutePreview) -> FloorRoute? {
        FloorRoute(message, roomID: "studio", bounds: MapBounds(lower: [-4, -4], upper: [4, 4]), floorHeight: 1)
    }

    private let pose = DevicePose(
        position: [0, 2, 0],
        orientation: simd_quatf(angle: 0, axis: [0, 1, 0]),
        tracking: .tracking,
        capturedAt: .now,
        lens: CameraLens(
            horizontalFieldOfView: .pi / 2,
            verticalFieldOfView: .pi / 2,
        ),
    )

    private func geometry(_ angle: Double) -> CameraViewGeometry {
        CameraViewGeometry(
            viewRotationAngle: angle,
            sensorSize: CGSize(width: 100, height: 100),
            viewSize: CGSize(width: 200, height: 150),
        )
    }

    @Test func `clear, mismatched rooms, invalid or excessive path data hide the preview`() {
        var other = preview([[0, 0], [1, 1]])
        other.roomID = "other"
        #expect(route(other) == nil)
        #expect(route(preview([])) == nil)
        #expect(route(preview([[0, 0], [.nan, 1]])) == nil)
        #expect(route(preview([[0, 0], [5, 1]])) == nil)
        #expect(route(preview(Array(repeating: .zero, count: 513))) == nil)
    }

    @Test func `floor elevation, aspect fill and portrait rotation align the path`() throws {
        let landscape = try #require(FloorProjection(pose: pose, floor: 1, geometry: geometry(0)))
        let near = landscape.project([1, -2])
        #expect(abs(near.y / near.z - 125) < 0.01)
        #expect(abs(near.x / near.z - 150) < 0.01)
        let portrait = try #require(FloorProjection(pose: pose, floor: 1, geometry: geometry(90)))
        let rotated = portrait.project([1, -2])
        #expect(abs(rotated.x / rotated.z - 50) < 0.01)
        #expect(abs(rotated.y / rotated.z - 125) < 0.01)
        let fade = try #require(portrait.fade)
        #expect(fade.0.x > fade.1.x)
    }

    @Test func `camera clips crossings and suppresses segments behind it or without tracking`() throws {
        let lens = try #require(FloorProjection(pose: pose, floor: 1, geometry: geometry(0)))
        let behind = lens.project([0, 2])
        #expect(FloorProjection.clip(behind, lens.project([0, 1])) == nil)
        let crossing = try #require(FloorProjection.clip(behind, lens.project([0, -2])))
        #expect(crossing.0.y.isFinite && crossing.0.y > 150)
        var limited = pose
        limited.tracking = .limited
        #expect(FloorProjection(pose: limited, floor: 1, geometry: geometry(0)) == nil)
        limited.tracking = .tracking
        limited.lens = nil
        #expect(FloorProjection(pose: limited, floor: 1, geometry: geometry(0)) == nil)
    }

    @Test func `vehicle width narrows with perspective, with blocked overriding unknown`() throws {
        var message = preview([[0, -1], [0, -2], [0, -3], [0, -4]])
        #expect(route(message)?.width == 0.18)
        message.bodyWidthM = 0.24
        message.unknownSegments = [1, 2]
        message.blockedSegments = [2]
        let ribbon = try #require(route(message))
        #expect(ribbon.panels.map(\.condition) == [.clear, .unknown, .blocked])
        let lens = try #require(FloorProjection(pose: pose, floor: 1, geometry: geometry(0)))
        let corners = ribbon.panels[0].corners.map(lens.project)
        func x(_ i: Int) -> Float { corners[i].x / corners[i].z }
        #expect(abs(x(1) - x(0) - 24) < 0.01)
        #expect(abs(x(2) - x(3) - 12) < 0.01)
        #expect(!ribbon.arrows.isEmpty)
    }

    @Test func `tight pivots and duplicate points keep bounded corners and original segment indices`() throws {
        var message = preview([[0, 0], [1, 0], [1, 0], [0, 0.01]])
        message.blockedSegments = [2]
        let ribbon = try #require(route(message))
        #expect(ribbon.panels.map(\.condition) == [.clear, .blocked])
        for corner in ribbon.panels[0].corners.suffix(2) {
            #expect(simd_distance(corner, [1, 0]) < 0.1)
        }
    }
}
