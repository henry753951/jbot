import Foundation
@testable import JBotMap
import JBotSpatial
import simd
import Testing

struct CameraFrustumTests {
    /// An iPhone wide camera: 67° by 53°.
    private let frustum = CameraFrustum(lens: CameraLens(
        intrinsics: simd_float3x3(diagonal: SIMD3(1450, 1450, 1)),
        imageSize: CGSize(width: 1920, height: 1440),
    ))

    private func pose(at position: SIMD3<Float>, _ orientation: simd_quatf) -> DevicePose {
        DevicePose(position: position, orientation: orientation, tracking: .tracking, capturedAt: .now)
    }

    @Test func `map updates ignore timestamp jitter but preserve movement and tracking changes`() {
        let shown = pose(at: .zero, simd_quatf(angle: 0, axis: [0, 1, 0]))
        var next = shown
        next.capturedAt.addTimeInterval(1)
        next.position.x = 0.001
        #expect(shown.matchesMapPose(next))
        next.position.x = 0.004
        #expect(!shown.matchesMapPose(next))
        next.position = .zero
        next.tracking = .limited
        #expect(!shown.matchesMapPose(next))
        next.tracking = .tracking
        next.lens = frustum.lens
        #expect(!shown.matchesMapPose(next))
        next.lens = nil
        next.orientation = simd_quatf(angle: 0.02, axis: [0, 1, 0])
        #expect(!shown.matchesMapPose(next))
    }

    private func center(_ points: [SIMD3<Float>]) -> SIMD3<Float> {
        points.reduce(.zero, +) / Float(points.count)
    }

    @Test func `an unturned camera looks along -z with its long side on x`() {
        let section = frustum.section(at: 3, pose: pose(at: [0, 1, 0], simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)))
        #expect(section.allSatisfy { abs($0.z + 3) < 1e-5 })
        #expect(simd_distance(center(section), SIMD3(0, 1, -3)) < 1e-5)
        let width = section[0].x - section[1].x
        let height = section[0].y - section[3].y
        #expect(abs(width - 2 * 3 * tan(frustum.lens.horizontalFieldOfView / 2)) < 1e-4)
        #expect(width / height > 1.3 && width / height < 1.4)
    }

    @Test func `the glyph follows position, yaw, pitch and roll`() {
        let yawed = pose(at: [1, 0.3, 2], simd_quatf(angle: .pi / 2, axis: [0, 1, 0]))
        #expect(simd_distance(center(frustum.section(at: 2, pose: yawed)), SIMD3(-1, 0.3, 2)) < 1e-5)

        let pitched = pose(at: [0, 1, 0], simd_quatf(angle: -.pi / 6, axis: [1, 0, 0]))
        let down = center(frustum.section(at: 2, pose: pitched))
        #expect(abs(down.y - (1 - 2 * sin(Float.pi / 6))) < 1e-5)

        // Rolled a quarter turn left, the top edge (camera +y) points to -x.
        let rolled = pose(at: .zero, simd_quatf(angle: .pi / 2, axis: [0, 0, 1]))
        let section = frustum.section(at: 1, pose: rolled)
        let topEdge = (section[0] + section[1]) / 2
        let bottomEdge = (section[2] + section[3]) / 2
        #expect(topEdge.x < bottomEdge.x - 0.5)
        #expect(abs(topEdge.y - bottomEdge.y) < 1e-5)
    }

    @Test func `a camera pitched toward the floor points the glyph at the spot it looks at`() {
        let height: Float = 0.25
        let pitch: Float = .pi / 5
        let pitched = pose(at: [0.5, height, -1], simd_quatf(angle: -pitch, axis: [1, 0, 0]))
        let lookedAt = SIMD3<Float>(0.5, 0, -1 - height / tan(pitch))
        let axis = center(frustum.section(at: 0.36, pose: pitched)) - pitched.position
        let toFloor = lookedAt - pitched.position
        #expect(simd_length(simd_cross(simd_normalize(axis), simd_normalize(toFloor))) < 1e-5)
        #expect(simd_dot(axis, toFloor) > 0)
    }

    @Test func `the 2D cone spans the horizontal view in landscape, the vertical in portrait`() {
        let landscape = pose(at: .zero, simd_quatf(angle: 0.4, axis: [0, 1, 0]))
        #expect(abs(frustum.planarHalfSpread(pose: landscape) - frustum.lens.horizontalFieldOfView / 2) < 1e-4)
        let portrait = pose(at: .zero, simd_quatf(angle: .pi / 2, axis: [0, 0, 1]))
        #expect(abs(frustum.planarHalfSpread(pose: portrait) - frustum.lens.verticalFieldOfView / 2) < 1e-4)
    }

    @Test func `a pose without a lens uses the fallback`() {
        #expect(CameraFrustum(lens: nil).lens == CameraFrustum.fallbackLens)
    }
}
