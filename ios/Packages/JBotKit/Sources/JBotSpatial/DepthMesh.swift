import Foundation
import simd

/// A single depth sample reconstructed in world metres. Vertex indices
/// match DepthGrid.distances. Missing samples are never referenced by faces.
public struct DepthMesh: Sendable {
    public let vertices: [SIMD3<Float>]
    public let triangles: [SIMD3<Int>]
    /// Original axial depth in metres at each vertex, before reprojection.
    public let distances: [Float]

    public init(grid: DepthGrid) {
        let width = DepthGrid.columns
        let count = width * DepthGrid.rows
        let depth = grid.distances
        guard depth.count == count, grid.hasValidLens else {
            vertices = []
            triangles = []
            distances = []
            return
        }
        var points = [SIMD3<Float>](repeating: .zero, count: count)
        var valid = [Bool](repeating: false, count: count)
        for i in depth.indices where (0.2 ... 5).contains(depth[i]) {
            let p = grid.unproject(DepthGrid.point(i), distance: depth[i])
            guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { continue }
            points[i] = SIMD3(p.x, p.y, p.z)
            valid[i] = true
        }
        vertices = points
        distances = depth

        var faces: [SIMD3<Int>] = []
        faces.reserveCapacity((width - 1) * (DepthGrid.rows - 1) * 2)
        func append(_ i: Int, _ j: Int, _ k: Int) {
            guard valid[i], valid[j], valid[k] else { return }
            let low = min(depth[i], depth[j], depth[k])
            let high = max(depth[i], depth[j], depth[k])
            guard high - low < max(0.12, low * 0.1) else { return }
            faces.append(SIMD3(i, j, k))
        }

        // Split along the more continuous diagonal. Testing each half on
        // its own preserves measured surfaces around isolated gaps.
        for a in 0 ..< count - width where a % width != width - 1 {
            let b = a + 1, d = a + width, c = d + 1
            let ac = valid[a] && valid[c] ? abs(depth[a] - depth[c]) : Float.infinity
            let bd = valid[b] && valid[d] ? abs(depth[b] - depth[d]) : Float.infinity
            if ac <= bd {
                append(a, d, c)
                append(a, c, b)
            } else {
                append(a, d, b)
                append(b, d, c)
            }
        }
        triangles = faces
    }

    /// ARKit looks down −Z. Apply its normalized, top-left display transform
    /// before converting to Metal's y-up clip space. Keep w = −z so the GPU
    /// clips triangles at the near plane before perspective division.
    static func clipFromCamera(
        intrinsics: simd_float3x3,
        imageSize: CGSize,
        imageToView: CGAffineTransform,
    ) -> simd_float4x4 {
        let width = Float(imageSize.width), height = Float(imageSize.height)
        let fx = intrinsics[0].x / width, fy = intrinsics[1].y / height
        let cx = intrinsics[2].x / width, cy = intrinsics[2].y / height
        let a = Float(imageToView.a), b = Float(imageToView.b)
        let c = Float(imageToView.c), d = Float(imageToView.d)
        let u = a * cx + c * cy + Float(imageToView.tx)
        let v = b * cx + d * cy + Float(imageToView.ty)
        guard fx.isFinite, fy.isFinite, fx > 0, fy > 0, u.isFinite, v.isFinite else {
            // Reject the whole draw while the camera is being configured.
            return simd_float4x4(columns: (.zero, .zero, .zero, SIMD4(0, 0, -1, 1)))
        }
        let near: Float = 0.05, far: Float = 6
        let depth = far / (far - near)
        return simd_float4x4(columns: (
            SIMD4(2 * a * fx, -2 * b * fx, 0, 0),
            SIMD4(-2 * c * fy, 2 * d * fy, 0, 0),
            SIMD4(1 - 2 * u, 2 * v - 1, -depth, -1),
            SIMD4(0, 0, -near * depth, 0),
        ))
    }
}

private extension DepthGrid {
    var hasValidLens: Bool {
        sensorSize.width.isFinite && sensorSize.height.isFinite && sensorSize.width > 0 && sensorSize.height > 0 &&
            intrinsics[0].x.isFinite && intrinsics[1].y.isFinite && intrinsics[0].x > 0 && intrinsics[1].y > 0 &&
            intrinsics[2].x.isFinite && intrinsics[2].y.isFinite
    }
}
