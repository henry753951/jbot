import Foundation
@testable import JBotSpatial
import simd
import Testing

struct MeshBoundsTests {
    /// A 1 m cube of loose vertices centred on `center`; the camera looks down −Z.
    private func isVisible(cubeAt center: SIMD3<Float>, size: Float = 1) -> Bool {
        var corners: [Float] = []
        for corner in 0 ..< 8 {
            for axis in 0 ..< 3 {
                let side: Float = corner & (1 << axis) == 0 ? -0.5 : 0.5
                corners.append(center[axis] + side * size)
            }
        }
        let bounds = corners.withUnsafeBytes {
            MeshBounds(vertices: $0.baseAddress!, count: 8, stride: 12)
        }
        return bounds.mayBeVisible(clipFromLocal: DepthMesh.clipFromCamera(
            intrinsics: simd_float3x3(columns: ([500, 0, 0], [0, 500, 0], [330, 250, 1])),
            imageSize: CGSize(width: 660, height: 500),
            imageToView: .identity,
        ))
    }

    @Test(arguments: [
        SIMD3<Float>(0, 0, 2), // behind
        SIMD3<Float>(6, 0, -2), SIMD3<Float>(-6, 0, -2),
        SIMD3<Float>(0, 6, -2), SIMD3<Float>(0, -6, -2),
        SIMD3<Float>(0, 0, -9), // past the 6 m the shader draws
    ])
    func `a patch wholly off screen is skipped`(center: SIMD3<Float>) {
        #expect(!isVisible(cubeAt: center))
    }

    @Test(arguments: [
        SIMD3<Float>(0, 0, -2),
        SIMD3<Float>(1.6, 0, -2), // straddles the right edge
        SIMD3<Float>(0, 0, -6.3), // straddles the far limit
    ])
    func `a patch partly on screen is drawn`(center: SIMD3<Float>) {
        #expect(isVisible(cubeAt: center))
    }

    @Test func `a patch around the camera is drawn though every corner is off screen`() {
        #expect(isVisible(cubeAt: .zero, size: 4))
    }
}
