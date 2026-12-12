import RealityKit
import simd

/// Triangles in the room map frame, accumulated from simple shapes so each
/// layer of the 3D map is one mesh and one draw call.
struct MeshData {
    private(set) var positions: [SIMD3<Float>] = []
    private(set) var normals: [SIMD3<Float>] = []
    private(set) var indices: [UInt32] = []
    /// Only shapes that are textured add these; a mesh uses them when every vertex has one.
    private(set) var textureCoordinates: [SIMD2<Float>] = []

    var isEmpty: Bool {
        indices.isEmpty
    }

    /// The six faces of `box`, wound counter-clockwise seen from outside.
    mutating func addBox(_ box: OrientedBox) {
        let half = box.size / 2
        let axes: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            ([1, 0, 0], [0, 1, 0], [0, 0, 1]),
            ([-1, 0, 0], [0, 0, 1], [0, 1, 0]),
            ([0, 1, 0], [0, 0, 1], [1, 0, 0]),
            ([0, -1, 0], [1, 0, 0], [0, 0, 1]),
            ([0, 0, 1], [1, 0, 0], [0, 1, 0]),
            ([0, 0, -1], [0, 1, 0], [1, 0, 0]),
        ]
        for (normal, u, v) in axes {
            let center = normal * half
            let corners = [
                center - u * half - v * half,
                center + u * half - v * half,
                center + u * half + v * half,
                center - u * half + v * half,
            ]
            addQuad(corners.map { box.center + box.rotation.act($0) }, normal: box.rotation.act(normal))
        }
    }

    /// A square bar of `width` from `start` to `end`, overlapping by half a width at each end so corners close.
    mutating func addBar(from start: SIMD3<Float>, to end: SIMD3<Float>, width: Float) {
        let length = simd_distance(start, end)
        guard length > 1e-5 else { return }
        addBox(OrientedBox(
            center: (start + end) / 2,
            rotation: simd_quatf(from: SIMD3(1, 0, 0), to: (end - start) / length),
            size: SIMD3(length + width, width, width),
        ))
    }

    /// A flat polygon facing up at `height`; `points` are (x, z) and convex.
    mutating func addFloorPolygon(_ points: [SIMD2<Float>], height: Float) {
        guard points.count >= 3 else { return }
        let base = UInt32(positions.count)
        for point in points {
            positions.append(SIMD3(point.x, height, point.y))
            normals.append(SIMD3(0, 1, 0))
        }
        // Wind the fan so its front faces up whichever way the points run.
        let first = SIMD3(points[1].x - points[0].x, 0, points[1].y - points[0].y)
        let second = SIMD3(points[2].x - points[0].x, 0, points[2].y - points[0].y)
        let facesUp = simd_cross(first, second).y > 0
        for index in 1 ..< UInt32(points.count - 1) {
            indices += facesUp ? [base, base + index, base + index + 1] : [base, base + index + 1, base + index]
        }
    }

    /// A flat band of `width` along `points`, (x, z), at `height`.
    mutating func addFloorBand(along points: [SIMD2<Float>], width: Float, height: Float) {
        for (start, end) in zip(points, points.dropFirst()) {
            let direction = end - start
            let length = simd_length(direction)
            guard length > 1e-5 else { continue }
            let side = SIMD2(-direction.y, direction.x) / length * width / 2
            let along = direction / length * width / 2
            addFloorPolygon(
                [start - side - along, end - side + along, end + side + along, start + side - along],
                height: height,
            )
        }
    }

    /// A flat band of `width` along the polyline `points`, (x, z), at `height`,
    /// sharing vertices at the joints so a translucent band never overlaps itself there.
    mutating func addFloorStrip(along points: [SIMD2<Float>], width: Float, height: Float) {
        guard points.count >= 2 else { return }
        let base = UInt32(positions.count)
        for (index, point) in points.enumerated() {
            let direction = points[min(index + 1, points.count - 1)] - points[max(index - 1, 0)]
            let length = simd_length(direction)
            let unit = length > 1e-6 ? direction / length : SIMD2(1, 0)
            let side = SIMD2(-unit.y, unit.x) * width / 2
            positions += [point - side, point + side].map { SIMD3($0.x, height, $0.y) }
            normals += [SIMD3(0, 1, 0), SIMD3(0, 1, 0)]
        }
        for index in 0 ..< UInt32(points.count - 1) {
            let first = base + 2 * index
            indices += [first, first + 1, first + 3, first, first + 3, first + 2]
        }
    }

    /// A textured rectangle facing up at `height`: `size` along the unit floor
    /// direction `along` and across it, with the texture spanning it once.
    mutating func addFloorRectangle(center: SIMD2<Float>, along: SIMD2<Float>, size: SIMD2<Float>, height: Float) {
        let across = SIMD2(-along.y, along.x)
        let u = along * size.x / 2
        let v = across * size.y / 2
        let base = UInt32(positions.count)
        for (corner, uv) in [
            (-u - v, SIMD2<Float>(0, 0)),
            (u - v, SIMD2(1, 0)),
            (u + v, SIMD2(1, 1)),
            (-u + v, SIMD2(0, 1)),
        ] {
            let point = center + corner
            positions.append(SIMD3(point.x, height, point.y))
            normals.append(SIMD3(0, 1, 0))
            textureCoordinates.append(uv)
        }
        // Wound to face up.
        indices += [base, base + 2, base + 1, base, base + 3, base + 2]
    }

    /// Lines every metre across `region`, at `height`.
    mutating func addGrid(covering region: MapBounds, lineWidth: Float, height: Float) {
        let lower = region.lower.rounded(.down)
        let upper = region.upper.rounded(.up)
        for x in stride(from: lower.x, through: upper.x, by: 1) {
            addFloorBand(along: [SIMD2(x, lower.y), SIMD2(x, upper.y)], width: lineWidth, height: height)
        }
        for z in stride(from: lower.y, through: upper.y, by: 1) {
            addFloorBand(along: [SIMD2(lower.x, z), SIMD2(upper.x, z)], width: lineWidth, height: height)
        }
    }

    private mutating func addQuad(_ corners: [SIMD3<Float>], normal: SIMD3<Float>) {
        let base = UInt32(positions.count)
        positions += corners
        normals += Array(repeating: normal, count: 4)
        indices += [base, base + 1, base + 2, base, base + 2, base + 3]
    }

    /// A flat convex polygon through `corners`, facing the side they wind
    /// counter-clockwise around.
    mutating func addFace(_ corners: [SIMD3<Float>]) {
        guard corners.count >= 3 else { return }
        let normal = simd_normalize(simd_cross(corners[1] - corners[0], corners[2] - corners[0]))
        let base = UInt32(positions.count)
        positions += corners
        normals += Array(repeating: normal, count: corners.count)
        for index in 1 ..< UInt32(corners.count - 1) {
            indices += [base, base + index, base + index + 1]
        }
    }

    @MainActor
    func resource() throws -> MeshResource {
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        if textureCoordinates.count == positions.count {
            descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(textureCoordinates)
        }
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}
