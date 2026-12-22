import MetalKit
import SwiftUI

/// A session whose frames `FrameFeedView` can show: camera mode and the
/// simulator, where no ARKit view draws the camera.
@MainActor
protocol FrameFeedSource: AnyObject {
    func cameraFrames() -> AsyncStream<CameraFrame>
    /// The interface rotation the feed shows frames at, stamped on new frames.
    func setViewRotationAngle(_ angle: Double)
}

/// Shows a session's `cameraFrames()` aspect-filled and upright, laid out by
/// `CameraViewGeometry` like the detection overlay. A tap reports the point
/// of the upright image under the finger.
struct FrameFeedView: UIViewRepresentable {
    let source: any FrameFeedSource
    let isActive: Bool
    let onTap: ((CGPoint) -> Void)?

    func makeUIView(context _: Context) -> FrameFeedUIView {
        FrameFeedUIView(source: source)
    }

    func updateUIView(_ view: FrameFeedUIView, context _: Context) {
        view.isActive = isActive
        view.onTap = onTap
    }
}

final class FrameFeedUIView: UIView, MTKViewDelegate {
    private let source: any FrameFeedSource
    private let metalView = MTKView()
    private let renderer: YCbCrRenderer?
    private var shownFrame: CameraFrame?
    private var feed: Task<Void, Never>?
    private var reportedAngle: Double?
    var onTap: ((CGPoint) -> Void)?

    var isActive = true {
        didSet {
            guard isActive != oldValue else { return }
            isActive ? startFeed() : stopFeed()
        }
    }

    init(source: any FrameFeedSource) {
        self.source = source
        renderer = YCbCrRenderer(view: metalView)
        super.init(frame: .zero)
        backgroundColor = .black
        isAccessibilityElement = false
        metalView.frame = bounds
        metalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Draws when a frame arrives, not on a timer.
        metalView.isPaused = true
        metalView.enableSetNeedsDisplay = true
        metalView.delegate = self
        addSubview(metalView)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, isActive {
            startFeed()
        } else {
            stopFeed()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportRotation()
    }

    func mtkView(_: MTKView, drawableSizeWillChange _: CGSize) {}

    func draw(in view: MTKView) {
        guard let shownFrame, let geometry = geometry(for: shownFrame) else { return }
        shownFrame.image.withUnsafeBuffer { image in
            let simulator = source as? SimulatedSpatialSession
            renderer?.draw(
                image,
                viewToImage: geometry.viewToSensor,
                in: view,
                feed: simulator?.depthEnabled == true ? simulator?.depth : nil,
            )
        }
    }

    private func startFeed() {
        guard feed == nil, window != nil else { return }
        reportRotation()
        let frames = source.cameraFrames()
        feed = Task { [weak self] in
            for await frame in frames {
                guard let self else { return }
                shownFrame = frame
                metalView.setNeedsDisplay()
            }
        }
    }

    private func stopFeed() {
        feed?.cancel()
        feed = nil
        // Hands the camera's buffer back to its pool.
        shownFrame = nil
    }

    private func geometry(for frame: CameraFrame) -> CameraViewGeometry? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        return CameraViewGeometry(
            viewRotationAngle: frame.viewRotationAngle ?? rotationAngle,
            sensorSize: frame.imageSize,
            viewSize: bounds.size,
        )
    }

    private var rotationAngle: Double {
        (window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait).rotationAngle
    }

    private func reportRotation() {
        let angle = rotationAngle
        guard angle != reportedAngle, window != nil else { return }
        reportedAngle = angle
        source.setViewRotationAngle(angle)
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard let onTap, let shownFrame, let geometry = geometry(for: shownFrame) else { return }
        let point = geometry.uprightPoint(fromView: recognizer.location(in: self))
        guard (0 ... 1).contains(point.x), (0 ... 1).contains(point.y) else { return }
        onTap(point)
    }
}

/// The live camera of a spatial session: ARKit's own view while tracking, the
/// frame feed in camera mode and in the simulator. In camera mode a tap
/// focuses and meters there.
public struct SpatialCameraView: View {
    private let spatial: any SpatialSession
    private let isActive: Bool

    /// Pass `isActive: false` while the feed is covered, e.g. during a scan, to
    /// stop rendering.
    public init(spatial: any SpatialSession, isActive: Bool) {
        self.spatial = spatial
        self.isActive = isActive
    }

    public var body: some View {
        Group {
            if let session = spatial as? ARKitSpatialSession, session.camera.mode == .tracking {
                CameraFeedView(session: session, isActive: isActive)
            } else if let source = spatial as? any FrameFeedSource {
                FrameFeedView(source: source, isActive: isActive, onTap: focus)
            }
        }
        .accessibilityHidden(true)
    }

    private var focus: ((CGPoint) -> Void)? {
        spatial.camera.mode == .camera ? { spatial.camera.focus(atUpright: $0) } : nil
    }
}

extension ARKitSpatialSession: FrameFeedSource {
    func setViewRotationAngle(_ angle: Double) {
        bridge.setViewRotationAngle(angle)
    }
}

extension SimulatedSpatialSession: FrameFeedSource {
    func setViewRotationAngle(_ angle: Double) {
        viewRotationAngle = angle
    }
}
