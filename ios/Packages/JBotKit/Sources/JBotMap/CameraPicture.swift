import CoreVideo
import JBotSpatial
import Metal
import RealityKit

/// A small live copy of the camera image as a RealityKit texture, for the
/// picture on the camera glyph. Each frame stays on the GPU: its YCbCr planes
/// are wrapped without copying and one compute pass converts and downscales
/// them into the texture, which RealityKit shows from then on.
///
/// Texture pixel (0, 0) is the image's top-left in the sensor's own
/// orientation, so it lines up with the glyph, which is built in camera axes.
@MainActor
final class CameraPicture {
    /// 4:3 like ARKit's video formats, and plenty for a picture a few
    /// centimetres across on screen.
    static let size = (width: 256, height: 192)

    let resource: TextureResource
    private let texture: LowLevelTexture
    private let commandQueue: any MTLCommandQueue
    private let pipeline: any MTLComputePipelineState
    private let textureCache: CVMetalTextureCache

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
              let function = library.makeFunction(name: "downscaleCamera"),
              let pipeline = try? device.makeComputePipelineState(function: function)
        else { return nil }
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        let descriptor = LowLevelTexture.Descriptor(
            pixelFormat: .bgra8Unorm,
            width: Self.size.width,
            height: Self.size.height,
            textureUsage: [.shaderRead, .shaderWrite],
        )
        guard let cache,
              let texture = try? LowLevelTexture(descriptor: descriptor),
              let resource = try? TextureResource(from: texture)
        else { return nil }
        self.commandQueue = commandQueue
        self.pipeline = pipeline
        self.texture = texture
        self.resource = resource
        textureCache = cache
    }

    /// Draws `frame` into the texture. The frame's buffer is held only until
    /// the GPU has read it.
    func show(_ frame: CameraFrame) {
        guard let planes = frame.image.withUnsafeBuffer({ Self.planes(of: $0, cache: textureCache) }),
              let luma = CVMetalTextureGetTexture(planes.luma),
              let chroma = CVMetalTextureGetTexture(planes.chroma),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder()
        else { return }
        let target = texture.replace(using: commandBuffer)
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(luma, index: 0)
        encoder.setTexture(chroma, index: 1)
        encoder.setTexture(target, index: 2)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        encoder.dispatchThreads(
            MTLSize(width: Self.size.width, height: Self.size.height, depth: 1),
            threadsPerThreadgroup: group,
        )
        encoder.endEncoding()
        commandBuffer.addCompletedHandler { _ in
            withExtendedLifetime(planes) {}
        }
        commandBuffer.commit()
    }

    private static func planes(of image: CVPixelBuffer, cache: CVMetalTextureCache) -> Planes? {
        guard CVPixelBufferGetPlaneCount(image) == 2,
              let luma = texture(image, plane: 0, format: .r8Unorm, cache: cache),
              let chroma = texture(image, plane: 1, format: .rg8Unorm, cache: cache)
        else { return nil }
        return Planes(luma: luma, chroma: chroma)
    }

    private static func texture(
        _ image: CVPixelBuffer,
        plane: Int,
        format: MTLPixelFormat,
        cache: CVMetalTextureCache,
    ) -> CVMetalTexture? {
        var texture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            nil,
            cache,
            image,
            nil,
            format,
            CVPixelBufferGetWidthOfPlane(image, plane),
            CVPixelBufferGetHeightOfPlane(image, plane),
            plane,
            &texture,
        )
        return status == kCVReturnSuccess ? texture : nil
    }

    /// Keeps the camera buffer alive while the GPU reads it, then lets it go
    /// back to ARKit's small capture pool. Unchecked because CoreVideo types are
    /// not marked Sendable; it is immutable and the completion handler only
    /// drops the last reference.
    private final class Planes: @unchecked Sendable {
        let luma: CVMetalTexture
        let chroma: CVMetalTexture

        init(luma: CVMetalTexture, chroma: CVMetalTexture) {
            self.luma = luma
            self.chroma = chroma
        }
    }

    /// Full-range BT.601 YCbCr to RGB, as ARKit's captured image uses, sampled
    /// at the centre of each output pixel.
    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    kernel void downscaleCamera(texture2d<float, access::sample> luma [[texture(0)]],
                                texture2d<float, access::sample> chroma [[texture(1)]],
                                texture2d<float, access::write> target [[texture(2)]],
                                uint2 id [[thread_position_in_grid]]) {
        if (id.x >= target.get_width() || id.y >= target.get_height()) { return; }
        constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
        float2 coordinate = (float2(id) + 0.5) / float2(target.get_width(), target.get_height());
        float4 ycbcr = float4(luma.sample(linearSampler, coordinate).r,
                              chroma.sample(linearSampler, coordinate).rg, 1);
        const float4x4 toRGB = float4x4(float4(1, 1, 1, 0),
                                        float4(0, -0.3441, 1.772, 0),
                                        float4(1.402, -0.7141, 0, 0),
                                        float4(-0.701, 0.5291, -0.886, 1));
        target.write(float4((toRGB * ycbcr).rgb, 1), id);
    }
    """
}
