import ARKit
import JBotContracts

/// Axial distances in metres, sampled in sensor order. Zero means unknown.
public struct DepthGrid: Sendable {
    public var roomID: UUID?
    var frameTime: TimeInterval?
    /// About one ray per 5 cm cell at 3 m.
    public static let columns = 65
    public static let rows = 49
    public let distances: [Float]
    public let sensorSize: CGSize
    public let angle: Double
    let intrinsics: simd_float3x3
    let transform: simd_float4x4

    public static func point(_ index: Int) -> CGPoint {
        CGPoint(
            x: (CGFloat(index % columns) + 0.5) / CGFloat(columns),
            y: (CGFloat(index / columns) + 0.5) / CGFloat(rows),
        )
    }

    func cells() -> Set<UInt32> {
        var result = Set<UInt32>()
        for (i, d) in distances.enumerated() where d > 0 {
            let world = unproject(Self.point(i), distance: d)
            if let cell = Self.pack(world) { result.insert(cell) }
        }
        return result
    }

    func unproject(_ p: CGPoint, distance d: Float) -> SIMD4<Float> {
        let x = (Float(p.x * sensorSize.width) - intrinsics[2].x) / intrinsics[0].x
        let y = (intrinsics[2].y - Float(p.y * sensorSize.height)) / intrinsics[1].y
        return transform * SIMD4<Float>(x * d, y * d, -d, 1)
    }

    /// Approximate visible surface at the detection centre using median axial
    /// depth in the inner half of the upright box to limit background spill.
    public func position(in box: CGRect) -> JBVector3? {
        guard box.width > 0, box.height > 0, box.minX >= 0, box.maxX <= 1.00001,
              box.minY >= 0, box.maxY <= 1.00001 else { return nil }
        let orientation = CameraFrame.orientation(forViewRotationAngle: angle)
        let inner = box.insetBy(dx: box.width / 4, dy: box.height / 4)
        var samples: [Float] = []
        for (i, distance) in distances.enumerated() where distance > 0 {
            let point = CameraViewGeometry.uprightPoint(fromSensor: Self.point(i), orientation: orientation)
            if inner.contains(point) { samples.append(distance) }
        }
        guard samples.count >= 3 else { return nil }
        samples.sort()
        let center = CameraViewGeometry.sensorPoint(
            fromUpright: CGPoint(x: box.midX, y: box.midY),
            orientation: orientation,
        )
        let world = unproject(center, distance: samples[samples.count / 2])
        guard world.x.isFinite, world.y.isFinite, world.z.isFinite else { return nil }
        var result = JBVector3()
        result.x = world.x
        result.y = world.y
        result.z = world.z
        return result
    }

    static func center(_ key: UInt32) -> SIMD4<Float> {
        SIMD4(
            (Float(key & 2047) - 1023.5) / 20,
            (Float((key >> 11) & 1023) - 511.5) / 20,
            (Float(key >> 21) - 1023.5) / 20,
            1,
        )
    }

    /// Only a measured ray through the old cell can contradict it. A nearer
    /// return occludes it, and a missing or adjacent sample proves nothing.
    func seesBeyond(_ point: SIMD4<Float>) -> Bool {
        let d = -point.z
        guard d >= 0.2, d < 5 else { return false }
        let size = SIMD2(Float(sensorSize.width), Float(sensorSize.height))
        let focal = SIMD2(intrinsics[0].x, intrinsics[1].y)
        let principal = SIMD2(intrinsics[2].x, intrinsics[2].y)
        let bins = SIMD2(Float(Self.columns), Float(Self.rows))
        let pixel = (SIMD2(point.x, -point.y) * focal / d + principal) * bins / size
        // At close range several rays can pass through the same voxel.
        let step = size / bins * d / focal
        let radius = SIMD2<Float>(repeating: 0.044) / step
        let lo = ceil(pixel - radius - 0.5)
        let hi = floor(pixel + radius - 0.5)
        guard lo.x < bins.x, lo.y < bins.y, hi.x >= 0, hi.y >= 0,
              lo.x <= hi.x, lo.y <= hi.y else { return false }
        for y in Int(max(0, lo.y)) ... Int(min(bins.y - 1, hi.y)) {
            for x in Int(max(0, lo.x)) ... Int(min(bins.x - 1, hi.x)) {
                guard distances[y * Self.columns + x] > d + 0.10 else { continue }
                let offset = (SIMD2(Float(x), Float(y)) + 0.5 - pixel) * step
                let delta = transform * SIMD4<Float>(offset.x, -offset.y, 0, 0)
                if max(abs(delta.x), abs(delta.y), abs(delta.z)) <= 0.02501 { return true }
            }
        }
        return false
    }

    static func pack(_ point: SIMD4<Float>) -> UInt32? {
        let p = floor(point * 20) + SIMD4<Float>(1024, 512, 1024, 0)
        guard (0 ..< 2048).contains(p.x), (0 ..< 1024).contains(p.y), (0 ..< 2048).contains(p.z) else { return nil }
        return UInt32(p.x) | (UInt32(p.y) << 11) | (UInt32(p.z) << 21)
    }
}

public extension ARKitSpatialSession {
    func sampleDepth() -> DepthGrid? {
        guard depthEnabled, !isScanning, state == .running, camera.mode == .tracking,
              !camera.isSwitchingMode, tracking == .noMap || tracking == .tracking,
              let frame = session.currentFrame, case .normal = frame.camera.trackingState else { return nil }
        return DepthGrid.sample(frame, angle: bridge.viewRotationAngle ?? 90, roomID: maps.active?.id)
    }
}

extension DepthGrid {
    static func sample(_ frame: ARFrame, angle: Double, roomID: UUID?) -> DepthGrid? {
        guard let depth = frame.sceneDepth else { return nil }
        let buffer = depth.depthMap
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let confidence = depth.confidenceMap
        if let confidence, CVPixelBufferLockBaseAddress(confidence, .readOnly) != kCVReturnSuccess { return nil }
        defer { if let confidence { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) } }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let confidenceData = confidence.flatMap { CVPixelBufferGetBaseAddress($0) }
        let confidenceStride = confidence.map { CVPixelBufferGetBytesPerRow($0) } ?? 0
        if let confidence,
           CVPixelBufferGetWidth(confidence) != width || CVPixelBufferGetHeight(confidence) != height { return nil }
        let values = (0 ..< DepthGrid.columns * DepthGrid.rows).map { i -> Float in
            let p = DepthGrid.point(i)
            let x = Int(p.x * CGFloat(width)), y = Int(p.y * CGFloat(height))
            if let confidenceData,
               confidenceData.load(fromByteOffset: y * confidenceStride + x, as: UInt8.self) == 0 { return 0 }
            let value = base.load(fromByteOffset: y * stride + x * MemoryLayout<Float>.stride, as: Float.self)
            return (0.2 ... 5).contains(value) ? value : 0
        }
        return DepthGrid(
            roomID: roomID,
            frameTime: frame.timestamp,
            distances: values,
            sensorSize: frame.camera.imageResolution,
            angle: angle,
            intrinsics: frame.camera.intrinsics,
            transform: frame.camera.transform,
        )
    }
}

public extension SimulatedSpatialSession {
    func sampleDepth() -> DepthGrid? {
        guard depthEnabled, camera.mode == .tracking, tracking == .noMap || tracking == .tracking else { return nil }
        return DepthGrid.simulated(
            angle: viewRotationAngle ?? 90,
            transform: matrix_identity_float4x4,
            roomID: maps.active?.id,
        )
    }
}

extension DepthGrid {
    static func simulated(angle: Double, transform: simd_float4x4, roomID: UUID?) -> DepthGrid {
        let values = (0 ..< DepthGrid.columns * DepthGrid.rows).map { i -> Float in
            let p = DepthGrid.point(i)
            return abs(p.x - 0.5) < 0.15 && p.y > 0.35 ? 1.1 : Float(3.2 - p.x * 1.7)
        }
        return DepthGrid(
            roomID: roomID,
            distances: values,
            sensorSize: SimulatedCamera.sensorSize,
            angle: angle,
            intrinsics: SimulatedCamera.intrinsics,
            transform: transform,
        )
    }
}
