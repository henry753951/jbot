import simd

/// Axis-aligned box around a mesh patch, in the patch's own frame.
struct MeshBounds {
    private let lower: SIMD3<Float>
    private let upper: SIMD3<Float>

    /// `vertices` holds `count` packed `float3` positions, `stride` bytes apart.
    init(vertices: UnsafeRawPointer, count: Int, stride: Int) {
        var lower = SIMD3<Float>(repeating: .infinity)
        var upper = -lower
        for offset in Swift.stride(from: 0, to: count * stride, by: stride) {
            let point = SIMD3(
                vertices.loadUnaligned(fromByteOffset: offset, as: Float.self),
                vertices.loadUnaligned(fromByteOffset: offset + 4, as: Float.self),
                vertices.loadUnaligned(fromByteOffset: offset + 8, as: Float.self),
            )
            lower = simd_min(lower, point)
            upper = simd_max(upper, point)
        }
        self.lower = lower
        self.upper = upper
    }

    /// False only when the whole box lies outside one side of Metal's clip
    /// volume, so nothing on screen is ever dropped.
    func mayBeVisible(clipFromLocal: simd_float4x4) -> Bool {
        var below = SIMD3<Int32>(repeating: 0)
        var above = SIMD3<Int32>(repeating: 0)
        for corner in 0 ..< 8 {
            let clip = clipFromLocal * SIMD4(
                corner & 1 == 0 ? lower.x : upper.x,
                corner & 2 == 0 ? lower.y : upper.y,
                corner & 4 == 0 ? lower.z : upper.z,
                1,
            )
            let point = SIMD3(clip.x, clip.y, clip.z)
            below.replace(with: below &+ 1, where: point .< SIMD3(-clip.w, -clip.w, 0))
            above.replace(with: above &+ 1, where: point .> SIMD3(repeating: clip.w))
        }
        return !any(below .== 8) && !any(above .== 8)
    }
}
