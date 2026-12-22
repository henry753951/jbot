import Foundation
@testable import JBotSpatial
import simd
import Testing

struct DepthMeshTests {
    @Test func `one missing anchor sample is tolerated and returning patches replace the old geometry`() {
        var history = MeshPatchHistory<Int>()
        let a = UUID(), b = UUID()
        #expect(history.update([(a, 1), (b, 2)], at: 1) == [1, 2])
        #expect(history.update([(b, 3)], at: 1.21) == [1, 3])
        #expect(history.update([(b, 4), (a, 5)], at: 1.42) == [5, 4])
        #expect(history.update([], at: 1.64) == [5, 4])
        #expect(history.update([], at: 1.84).isEmpty)
    }

    private func plane(
        x: Float = 0,
        depth: (Int) -> Float = { _ in 1 },
    ) -> DepthGrid {
        var transform = matrix_identity_float4x4
        transform.columns.3.x = x
        return DepthGrid(
            roomID: nil,
            distances: (0 ..< DepthGrid.rows * DepthGrid.columns).map(depth),
            sensorSize: CGSize(width: 660, height: 500),
            angle: 0,
            intrinsics: simd_float3x3(columns: ([500, 0, 0], [0, 500, 0], [330, 250, 1])),
            transform: transform,
        )
    }

    @Test func `measured depth stays aligned with the world vertices`() {
        let grid = plane(x: 0.2) { 1 + Float($0 % DepthGrid.columns) * 0.01 }
        let mesh = DepthMesh(grid: grid)
        #expect(mesh.distances == grid.distances)
        #expect(mesh.vertices.map { -$0.z } == grid.distances)
        #expect(mesh.triangles.count == 2 * (DepthGrid.columns - 1) * (DepthGrid.rows - 1))
        #expect(mesh.triangles.allSatisfy { face in
            let a = mesh.vertices[face.x], b = mesh.vertices[face.y], c = mesh.vertices[face.z]
            return simd_dot(simd_cross(b - a, c - a), SIMD3<Float>(0.2, 0, 0) - a) > 0
        })
    }

    @Test(arguments: [true, false])
    func `the smaller depth jump determines the shared diagonal`(main: Bool) throws {
        let width = DepthGrid.columns
        let corner = main ? 1 : 0
        let mesh = DepthMesh(grid: plane { i in
            guard i == 0 || i == 1 || i == width || i == width + 1 else { return 0 }
            return i == corner ? 1.06 : 1
        })
        try #require(mesh.triangles.count == 2)
        let faces = mesh.triangles.map { Set([$0.x, $0.y, $0.z]) }
        let diagonal: Set<Int> = main ? [0, width + 1] : [1, width]
        #expect(faces[0].intersection(faces[1]) == diagonal)
    }

    @Test(arguments: [Float.zero, .nan, .infinity, 2])
    func `an unknown or isolated deep sample removes only the four incident triangles`(depth: Float) {
        let center = DepthGrid.columns * DepthGrid.rows / 2
        let mesh = DepthMesh(grid: plane { $0 == center ? depth : 1 })
        #expect(mesh.triangles.count == 2 * (DepthGrid.columns - 1) * (DepthGrid.rows - 1) - 4)
        #expect(!mesh.triangles.contains { $0.x == center || $0.y == center || $0.z == center })
    }

    @Test func `triangles never connect foreground to background`() {
        let mesh = DepthMesh(grid: plane { $0 % DepthGrid.columns < DepthGrid.columns / 2 ? 1 : 2 })
        let depths = Set(mesh.triangles.map { mesh.vertices[$0.x].z })
        #expect(depths == [-1, -2])
        #expect(mesh.triangles.allSatisfy { face in
            let z = mesh.vertices[face.x].z
            return mesh.vertices[face.y].z == z && mesh.vertices[face.z].z == z
        })
    }

    @Test(arguments: [false, true])
    func `Metal projection matches the camera crop with an off-centre principal point`(portrait: Bool) {
        let image = CGSize(width: 660, height: 500)
        let view = portrait ? CGSize(width: 390, height: 844) : CGSize(width: 844, height: 390)
        let geometry = CameraViewGeometry(viewRotationAngle: portrait ? 90 : 0, sensorSize: image, viewSize: view)
        let frame = geometry.imageFrame
        let scaleX = frame.width / view.width, scaleY = frame.height / view.height
        let tx = frame.minX / view.width, ty = frame.minY / view.height
        let crop = portrait
            ? CGAffineTransform(a: 0, b: scaleY, c: -scaleX, d: 0, tx: tx + scaleX, ty: ty)
            : CGAffineTransform(a: scaleX, b: 0, c: 0, d: scaleY, tx: tx, ty: ty)
        let intrinsics = simd_float3x3(columns: ([530, 0, 0], [0, 540, 0], [337, 235, 1]))
        let matrix = DepthMesh.clipFromCamera(intrinsics: intrinsics, imageSize: image, imageToView: crop)
        for pixel in [CGPoint(x: 337, y: 235), CGPoint(x: 205, y: 122), CGPoint(x: 541, y: 316)] {
            let sensor = CGPoint(x: pixel.x / image.width, y: pixel.y / image.height)
            let expected = geometry.viewPoint(fromUpright: geometry.uprightPoint(fromSensor: sensor))
            let x = Float(pixel.x - 337) / 530, y = Float(235 - pixel.y) / 540
            let clip = matrix * SIMD4<Float>(x * 2, y * 2, -2, 1)
            let actual = CGPoint(
                x: CGFloat(1 + clip.x / clip.w) * view.width / 2,
                y: CGFloat(1 - clip.y / clip.w) * view.height / 2,
            )
            #expect(abs(actual.x - expected.x) < 0.001)
            #expect(abs(actual.y - expected.y) < 0.001)
        }
    }

    @Test func `Metal depth spans zero to one and rejects points behind the camera`() {
        let grid = plane()
        let matrix = DepthMesh.clipFromCamera(
            intrinsics: grid.intrinsics,
            imageSize: grid.sensorSize,
            imageToView: .identity,
        )
        let near = matrix * SIMD4<Float>(0, 0, -0.05, 1)
        let far = matrix * SIMD4<Float>(0, 0, -6, 1)
        #expect(near.w == 0.05)
        #expect(far.w == 6)
        #expect(abs(near.z / near.w) < 0.00001)
        #expect(abs(far.z / far.w - 1) < 0.00001)
        #expect((matrix * SIMD4<Float>(0, 0, 1, 1)).w < 0)
        #expect((matrix * SIMD4<Float>(0, 0, -0.03, 1)).z < 0)
        let beyond = matrix * SIMD4<Float>(0, 0, -7, 1)
        #expect(beyond.z > beyond.w)
    }

    @Test func `invalid camera dimensions clip the draw without nonfinite coordinates`() {
        let matrix = DepthMesh.clipFromCamera(intrinsics: plane().intrinsics, imageSize: .zero, imageToView: .identity)
        let point = matrix * SIMD4<Float>(0, 0, -1, 1)
        #expect(point.z.isFinite && point.z < 0)
        #expect(point.w > 0)
    }
}
