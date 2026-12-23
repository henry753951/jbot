import ARKit
import MetalKit
import os

/// Geometry can be older than the camera image. The projection and occlusion
/// depth always belong to the image in this command buffer.
@MainActor
final class DepthRenderer {
    private struct Patch {
        let vertices: any MTLBuffer
        let offset: Int
        let indices: any MTLBuffer
        let count: Int
        let layout: SIMD2<UInt32>
        let transform: simd_float4x4
        let bounds: MeshBounds

        init?(_ anchor: ARMeshAnchor) {
            let vertices = anchor.geometry.vertices
            let faces = anchor.geometry.faces
            guard vertices.format == .float3, faces.indexCountPerPrimitive == 3,
                  faces.bytesPerIndex == 2 || faces.bytesPerIndex == 4, faces.count > 0 else { return nil }
            self.vertices = vertices.buffer
            offset = vertices.offset
            indices = faces.buffer
            count = faces.count * 3
            layout = SIMD2(UInt32(vertices.stride), UInt32(faces.bytesPerIndex))
            transform = anchor.transform
            bounds = MeshBounds(
                vertices: vertices.buffer.contents() + vertices.offset,
                count: vertices.count,
                stride: vertices.stride,
            )
        }

        init?(grid: DepthGrid, device: any MTLDevice) {
            let mesh = DepthMesh(grid: grid)
            let index = mesh.triangles.flatMap { [UInt16($0.x), UInt16($0.y), UInt16($0.z)] }
            let stride = MemoryLayout<SIMD3<Float>>.stride
            guard !index.isEmpty,
                  let positions = device.makeBuffer(bytes: mesh.vertices, length: mesh.vertices.count * stride),
                  let faces = device.makeBuffer(bytes: index, length: index.count * 2) else { return nil }
            vertices = positions
            offset = 0
            indices = faces
            count = index.count
            layout = SIMD2(UInt32(stride), 2)
            transform = matrix_identity_float4x4
            bounds = MeshBounds(vertices: positions.contents(), count: mesh.vertices.count, stride: stride)
        }
    }

    private let device: any MTLDevice
    private let pipeline: any MTLRenderPipelineState
    private let test: any MTLDepthStencilState
    private var depthTarget: (any MTLTexture)?
    private var patches: [Patch] = []
    private var anchors = MeshPatchHistory<Patch>()
    private var refreshed = -Double.infinity
    private var revision: UInt64?
    private var epoch: Int?
    private var began: Double?
    private var clipFromWorld = matrix_identity_float4x4

    init?(device: any MTLDevice) {
        self.device = device
        let state = MTLDepthStencilDescriptor()
        state.depthCompareFunction = .less
        state.isDepthWriteEnabled = true
        guard let test = device.makeDepthStencilState(descriptor: state) else { return nil }
        self.test = test
        do {
            let library = try device.makeLibrary(source: DepthShader.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "meshVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "meshFragment")
            descriptor.depthAttachmentPixelFormat = .depth32Float
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            Logger(subsystem: "JBotSpatial", category: "Depth").error("Mesh pipeline: \(error.localizedDescription)")
            return nil
        }
    }

    func update(feed: DepthFeed, frame: ARFrame?, imageToView: CGAffineTransform) -> Bool {
        if epoch != feed.epoch {
            epoch = feed.epoch
            anchors = MeshPatchHistory()
            patches = []
            refreshed = -.infinity
            began = nil
            revision = nil
        }
        if let frame, ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            // Never replace a missing native mesh with a screen-aligned depth grid.
            if frame.timestamp - refreshed >= 0.2 {
                let current = frame.anchors.compactMap { anchor -> (UUID, Patch)? in
                    guard let mesh = anchor as? ARMeshAnchor, let patch = Patch(mesh) else { return nil }
                    return (mesh.identifier, patch)
                }
                patches = anchors.update(current, at: frame.timestamp)
                refreshed = frame.timestamp
            }
        } else {
            guard let grid = feed.grid else { return false }
            if revision != feed.revision {
                patches = Patch(grid: grid, device: device).map { [$0] } ?? []
                revision = feed.revision
            }
        }
        guard !patches.isEmpty else { return false }
        if let camera = frame?.camera {
            clipFromWorld = DepthMesh.clipFromCamera(
                intrinsics: camera.intrinsics, imageSize: camera.imageResolution, imageToView: imageToView,
            ) * simd_inverse(camera.transform)
        } else if let grid = feed.grid {
            clipFromWorld = DepthMesh.clipFromCamera(
                intrinsics: grid.intrinsics, imageSize: grid.sensorSize, imageToView: imageToView,
            ) * simd_inverse(grid.transform)
        } else { return false }
        return true
    }

    func reset() {
        anchors = MeshPatchHistory()
        patches = []
        depthTarget = nil
        epoch = nil
    }

    func attachDepth(to pass: MTLRenderPassDescriptor, color: any MTLTexture) -> Bool {
        if depthTarget?.width != color.width || depthTarget?.height != color.height {
            let texture = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .depth32Float, width: color.width, height: color.height, mipmapped: false,
            )
            texture.usage = .renderTarget
            texture.storageMode = .memoryless
            depthTarget = device.makeTexture(descriptor: texture)
        }
        guard let depthTarget else { return false }
        pass.depthAttachment.texture = depthTarget
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        return true
    }

    func encode(
        into encoder: any MTLRenderCommandEncoder, color: any MTLTexture, scale: CGFloat,
        depth: (any MTLTexture)?, placeholder: any MTLTexture, viewToImage: simd_float3x3,
    ) {
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(test)
        let now = CACurrentMediaTime()
        let start = began ?? now
        began = start
        let sweep = UIAccessibility.isReduceMotionEnabled ? 1 : min(1, (now - start) / 1.25)
        var style = SIMD4<Float>(
            Float(scale),
            Float(sweep),
            UIAccessibility.isReduceTransparencyEnabled ? 1 : 0,
            depth == nil ? 0 : 1,
        )
        var sensor = viewToImage * simd_float3x3(diagonal: SIMD3(1 / Float(color.width), 1 / Float(color.height), 1))
        encoder.setFragmentBytes(&style, length: MemoryLayout.size(ofValue: style), index: 0)
        encoder.setFragmentBytes(&sensor, length: MemoryLayout.size(ofValue: sensor), index: 1)
        encoder.setFragmentTexture(depth ?? placeholder, index: 0)
        for patch in patches {
            // The mesh covers everywhere the phone has been; the screen shows a small part.
            var transform = clipFromWorld * patch.transform
            guard patch.bounds.mayBeVisible(clipFromLocal: transform) else { continue }
            var layout = patch.layout
            encoder.setVertexBuffer(patch.vertices, offset: patch.offset, index: 0)
            encoder.setVertexBuffer(patch.indices, offset: 0, index: 1)
            encoder.setVertexBytes(&transform, length: MemoryLayout.size(ofValue: transform), index: 2)
            encoder.setVertexBytes(&layout, length: MemoryLayout.size(ofValue: layout), index: 3)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: patch.count)
        }
    }
}

/// Bridge one missed 5 Hz observation for display only. Preserve order when
/// ARKit reorders anchors so overlapping translucent faces do not alternate.
struct MeshPatchHistory<Patch> {
    private var order: [UUID] = []
    private var entries: [UUID: (patch: Patch, timestamp: Double)] = [:]

    mutating func update(_ current: [(UUID, Patch)], at time: Double) -> [Patch] {
        for (id, patch) in current {
            if entries.updateValue((patch, time), forKey: id) == nil { order.append(id) }
        }
        order.removeAll { id in
            guard let entry = entries[id], time - entry.timestamp >= 0.36 else { return false }
            entries[id] = nil
            return true
        }
        return order.compactMap { entries[$0]?.patch }
    }
}
