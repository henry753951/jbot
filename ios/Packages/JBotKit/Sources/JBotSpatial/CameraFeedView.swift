import ARKit
import MetalKit
import os
import SwiftUI

/// The live camera image of an `ARKitSpatialSession`, aspect-filled and upright
/// in every interface orientation, with ARKit's coaching overlay while tracking
/// needs the user's help (starting up, relocalizing).
struct CameraFeedView: UIViewRepresentable {
    private let session: ARKitSpatialSession
    private let isActive: Bool

    /// Pass `isActive: false` while the feed is covered, e.g. during a scan, to
    /// stop rendering.
    init(session: ARKitSpatialSession, isActive: Bool) {
        self.session = session
        self.isActive = isActive
    }

    func makeUIView(context _: Context) -> CameraFeedUIView {
        CameraFeedUIView(owner: session)
    }

    func updateUIView(_ view: CameraFeedUIView, context _: Context) {
        view.isActive = isActive
    }
}

final class CameraFeedUIView: UIView, @MainActor ARCoachingOverlayViewDelegate {
    private let owner: ARKitSpatialSession
    private let metalView = MTKView()
    private let coachingOverlay = ARCoachingOverlayView()
    private let renderer: CameraRenderer?

    var isActive = true {
        didSet {
            guard isActive != oldValue else { return }
            metalView.isPaused = !isActive
            if isActive {
                attachViewLayer()
            }
        }
    }

    init(owner: ARKitSpatialSession) {
        self.owner = owner
        renderer = CameraRenderer(view: metalView, owner: owner) { [bridge = owner.bridge] angle in
            bridge.setViewRotationAngle(angle)
        }
        super.init(frame: .zero)
        backgroundColor = .black
        isAccessibilityElement = false
        metalView.frame = bounds
        metalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(metalView)
        coachingOverlay.session = owner.session
        coachingOverlay.goal = .tracking
        coachingOverlay.activatesAutomatically = true
        coachingOverlay.delegate = self
        coachingOverlay.frame = bounds
        coachingOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(coachingOverlay)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            attachViewLayer()
        }
    }

    /// The coaching overlay's Start Over: try matching the active map again
    /// rather than dropping it, which ARKit's default reset would do.
    func coachingOverlayViewDidRequestSessionReset(_: ARCoachingOverlayView) {
        owner.activate(owner.maps.active)
    }

    /// Lets ARKit derive `viewRotationAngle` from this view; RoomPlan's view
    /// may have claimed the session while scanning.
    private func attachViewLayer() {
        if #available(iOS 27, *) {
            owner.session.viewLayer = metalView.layer
        }
    }
}

/// Draws `ARFrame.capturedImage` through `YCbCrRenderer`, mapped with
/// ARKit's own display transform.
@MainActor
private final class CameraRenderer: NSObject, MTKViewDelegate {
    private let owner: ARKitSpatialSession
    private var session: ARSession { owner.session }
    private let renderer: YCbCrRenderer
    private let onRotationChange: (Double) -> Void
    private var reportedAngle: Double?
    private var checkedGeometryAngle: Double?

    init?(view: MTKView, owner: ARKitSpatialSession, onRotationChange: @escaping (Double) -> Void) {
        guard let renderer = YCbCrRenderer(view: view) else { return nil }
        self.owner = owner
        self.renderer = renderer
        self.onRotationChange = onRotationChange
        super.init()
        view.preferredFramesPerSecond = 60
        view.delegate = self
    }

    func mtkView(_: MTKView, drawableSizeWillChange _: CGSize) {}

    func draw(in view: MTKView) {
        guard let frame = session.currentFrame else { return }
        let viewport = view.bounds.size
        let (angle, transform) = displayTransform(frame, viewportSize: viewport, in: view)
        checkGeometry(transform, angle: angle, image: frame.capturedImage, viewport: viewport)
        let showMesh = owner.depthEnabled && !owner.isScanning && owner.state == .running &&
            (owner.tracking == .tracking || owner.tracking == .noMap) && !owner.camera.isSwitchingMode
        let feed: DepthFeed? = if showMesh, case .normal = frame.camera.trackingState { owner.depth } else { nil }
        renderer.draw(frame.capturedImage, viewToImage: transform.inverted(), in: view, feed: feed, frame: frame)
    }

    /// Maps normalized image coordinates to normalized view coordinates,
    /// aspect-filling the view for the current interface rotation.
    private func displayTransform(
        _ frame: ARFrame,
        viewportSize: CGSize,
        in view: UIView,
    ) -> (Double, CGAffineTransform) {
        let orientation = view.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait
        if #available(iOS 27, *) {
            let angle = session.viewRotationAngle ?? orientation.rotationAngle
            report(angle)
            return (angle, frame.displayTransform(viewRotationAngle: angle, viewportSize: viewportSize))
        }
        report(orientation.rotationAngle)
        return (orientation.rotationAngle, frame.displayTransform(for: orientation, viewportSize: viewportSize))
    }

    private func report(_ angle: Double) {
        guard angle != reportedAngle else { return }
        reportedAngle = angle
        onRotationChange(angle)
    }

    /// The detection overlay draws with `CameraViewGeometry`, not ARKit's
    /// transform; logs once per rotation how far apart the two are.
    private func checkGeometry(_ transform: CGAffineTransform, angle: Double, image: CVPixelBuffer, viewport: CGSize) {
        guard angle != checkedGeometryAngle, viewport.width > 0 else { return }
        checkedGeometryAngle = angle
        let geometry = CameraViewGeometry(
            viewRotationAngle: angle,
            sensorSize: CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image)),
            viewSize: viewport,
        )
        let probes = [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.9, y: 0.75)]
        let error = probes.map { sensor in
            let arkit = sensor.applying(transform)
            let ours = geometry.viewPoint(fromUpright: geometry.uprightPoint(fromSensor: sensor))
            return hypot(arkit.x * viewport.width - ours.x, arkit.y * viewport.height - ours.y)
        }.max() ?? 0
        Logger(subsystem: "JBotSpatial", category: "Session")
            .info(
                "Overlay geometry vs ARKit display transform at \(angle)°: \(error, format: .fixed(precision: 1)) pt apart",
            )
    }
}

extension UIInterfaceOrientation {
    /// `ARSession.viewRotationAngle`'s convention for an interface orientation.
    var rotationAngle: Double {
        switch self {
        case .landscapeRight: 0
        case .landscapeLeft: 180
        case .portraitUpsideDown: 270
        case .portrait, .unknown: 90
        @unknown default: 90
        }
    }
}

/// Draws a full-range 420 camera image into an `MTKView`: both YCbCr planes
/// are wrapped as textures without copying and converted to RGB in the
/// fragment shader.
@MainActor
final class YCbCrRenderer {
    private let commandQueue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private let textureCache: CVMetalTextureCache
    private let cameraWithDepth: (any MTLRenderPipelineState)?
    private lazy var mesh = DepthRenderer(device: commandQueue.device)
    private var wasShowingMesh = false
    /// Keeps the textures of frames the GPU may still read: one per drawable.
    private var texturesInFlight: [[CVMetalTexture]] = []

    init?(view: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shaderSource, options: nil)
        else { return nil }
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "cameraVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "cameraFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let cache, let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.commandQueue = commandQueue
        self.pipeline = pipeline
        descriptor.depthAttachmentPixelFormat = .depth32Float
        cameraWithDepth = try? device.makeRenderPipelineState(descriptor: descriptor)
        textureCache = cache
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
    }

    /// `viewToImage` maps normalized view coordinates (0...1, top-left
    /// origin) to normalized image coordinates.
    func draw(
        _ image: CVPixelBuffer,
        viewToImage: CGAffineTransform,
        in view: MTKView,
        feed: DepthFeed? = nil,
        frame: ARFrame? = nil,
    ) {
        guard let planes = textures(for: image),
              let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer()
        else { return }
        // One tile pass for camera and mesh. No full-screen colour reload.
        var cameraPipeline = pipeline
        var overlay: DepthRenderer?
        if let feed, let cameraWithDepth, let mesh {
            wasShowingMesh = true
            if mesh.update(feed: feed, frame: frame, imageToView: viewToImage.inverted()),
               mesh.attachDepth(to: descriptor, color: drawable.texture)
            {
                cameraPipeline = cameraWithDepth
                overlay = mesh
            }
        } else if wasShowingMesh {
            mesh?.reset()
            wasShowingMesh = false
        }
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        var matrix = Self.matrix(viewToImage)
        encoder.setRenderPipelineState(cameraPipeline)
        encoder.setVertexBytes(&matrix, length: MemoryLayout<simd_float3x3>.size, index: 0)
        encoder.setFragmentTexture(CVMetalTextureGetTexture(planes[0]), index: 0)
        encoder.setFragmentTexture(CVMetalTextureGetTexture(planes[1]), index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        var retained = planes
        if let overlay, let placeholder = CVMetalTextureGetTexture(planes[0]) {
            var depth: (any MTLTexture)?
            if let map = frame?.sceneDepth?.depthMap {
                var wrapped: CVMetalTexture?
                if CVMetalTextureCacheCreateTextureFromImage(
                    nil, textureCache, map, nil, .r32Float, CVPixelBufferGetWidth(map), CVPixelBufferGetHeight(map),
                    0, &wrapped,
                ) == kCVReturnSuccess, let wrapped {
                    retained.append(wrapped)
                    depth = CVMetalTextureGetTexture(wrapped)
                }
            }
            overlay.encode(
                into: encoder,
                color: drawable.texture,
                scale: view.contentScaleFactor,
                depth: depth,
                placeholder: placeholder,
                viewToImage: matrix,
            )
        }
        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
        texturesInFlight.append(retained)
        if texturesInFlight.count > 3 {
            texturesInFlight.removeFirst()
        }
    }

    private func textures(for image: CVPixelBuffer) -> [CVMetalTexture]? {
        guard CVPixelBufferGetPlaneCount(image) == 2,
              let luma = texture(image, plane: 0, format: .r8Unorm),
              let chroma = texture(image, plane: 1, format: .rg8Unorm)
        else { return nil }
        return [luma, chroma]
    }

    private func texture(_ image: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
        var texture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            nil,
            textureCache,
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

    private static func matrix(_ transform: CGAffineTransform) -> simd_float3x3 {
        simd_float3x3(
            SIMD3(Float(transform.a), Float(transform.b), 0),
            SIMD3(Float(transform.c), Float(transform.d), 0),
            SIMD3(Float(transform.tx), Float(transform.ty), 1),
        )
    }

    /// One triangle covers the view. Its view coordinates run 0...1 across the
    /// screen (top-left origin) and are mapped into the camera image.
    /// Full-range BT.601 YCbCr to RGB, as ARKit's captured image uses.
    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Varyings {
        float4 position [[position]];
        float2 imageCoordinate;
    };

    vertex Varyings cameraVertex(uint id [[vertex_id]], constant float3x3 &viewToImage [[buffer(0)]]) {
        float2 view = float2((id << 1) & 2, id & 2);
        Varyings out;
        out.position = float4(view.x * 2 - 1, 1 - view.y * 2, 0, 1);
        out.imageCoordinate = (viewToImage * float3(view, 1)).xy;
        return out;
    }

    fragment half4 cameraFragment(Varyings in [[stage_in]],
                                  texture2d<float> luma [[texture(0)]],
                                  texture2d<float> chroma [[texture(1)]]) {
        constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
        float4 ycbcr = float4(luma.sample(linearSampler, in.imageCoordinate).r,
                              chroma.sample(linearSampler, in.imageCoordinate).rg, 1);
        const float4x4 toRGB = float4x4(float4(1, 1, 1, 0),
                                        float4(0, -0.3441, 1.772, 0),
                                        float4(1.402, -0.7141, 0, 0),
                                        float4(-0.701, 0.5291, -0.886, 1));
        return half4(toRGB * ycbcr);
    }
    """
}
