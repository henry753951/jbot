import ARKit
import Observation
import os

/// `CameraControl` on devices. In tracking mode settings go to ARKit's
/// configuration and its configurable capture device; in camera mode to
/// `CaptureCamera`. Mode changes go through the owning session, which pauses
/// and resumes ARKit around camera mode.
@MainActor
@Observable
public final class ARKitCameraControl: CameraControl {
    public private(set) var mode = CameraMode.tracking
    public private(set) var isSwitchingMode = false
    public private(set) var capabilities = CameraCapabilities()
    public private(set) var tuningNote: String?
    public internal(set) var isLensSmudged = false
    public var settings: CameraSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            apply(changedFrom: oldValue)
        }
    }

    public var modeUnavailableReason: String? {
        owner?.cameraModeUnavailableReason
    }

    @ObservationIgnored weak var owner: ARKitSpatialSession?
    @ObservationIgnored private var captureApply: Task<Void, Never>?
    @ObservationIgnored private var needsCaptureApply = false
    @ObservationIgnored private var trackingReapply: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "JBotSpatial", category: "Camera")

    /// ARKit sets up the capture device after `run(_:)` returns; tuning applied
    /// before then may be overwritten.
    private static let settleAfterRun = Duration.milliseconds(500)

    init() {
        settings = .saved()
        capabilities.trackingFormats = ARWorldTrackingConfiguration.supportedVideoFormats
            .filter { $0.captureDevicePosition == .back }
            .map(\.option)
            .reduce(into: []) { formats, option in
                if !formats.contains(option) { formats.append(option) }
            }
        capabilities.lenses = CaptureCamera.lenses()
        if let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera {
            capabilities.trackingTuning = DeviceTuning.capabilities(of: device)
        }
    }

    public func setMode(_ newMode: CameraMode) async {
        guard newMode != mode, !isSwitchingMode, modeUnavailableReason == nil, let owner else { return }
        isSwitchingMode = true
        defer { isSwitchingMode = false }
        switch newMode {
        case .camera:
            do {
                try await adopt(owner.enterCameraMode(settings.capture))
                mode = .camera
            } catch {
                logger.error("Camera mode failed to start: \(error)")
                tuningNote = String(localized: "Camera mode could not open the camera.")
            }
        case .tracking:
            await owner.leaveCameraMode()
            mode = .tracking
            capabilities.captureTuning = nil
            tuningNote = nil
        }
    }

    public func focus(atUpright point: CGPoint) {
        guard mode == .camera, let owner else { return }
        let orientation = CameraFrame.orientation(forViewRotationAngle: owner.bridge.viewRotationAngle ?? 90)
        let sensorPoint = CameraViewGeometry.sensorPoint(fromUpright: point, orientation: orientation)
        Task { await owner.capture.focus(at: sensorPoint) }
    }

    /// The tracking configuration's video format and HDR for the settings.
    func configure(_ configuration: ARWorldTrackingConfiguration) {
        let formats = ARWorldTrackingConfiguration.supportedVideoFormats.filter { $0.captureDevicePosition == .back }
        let chosen = formats.first { $0.option.id == settings.tracking.formatID } ?? Self.defaultTrackingFormat(formats)
        if let chosen {
            configuration.videoFormat = chosen
            configuration.videoHDRAllowed = settings.tracking.hdr && chosen.isVideoHDRSupported
        }
        configuration.isAutoFocusEnabled = settings.tracking.tuning.focus == .auto
    }

    /// Called after every `run(_:)` of tracking mode: logs whether the
    /// capture device kept the tuning across the run, then applies it again.
    func trackingDidRun() {
        trackingReapply?.cancel()
        trackingReapply = Task {
            try? await Task.sleep(for: Self.settleAfterRun)
            guard !Task.isCancelled, mode == .tracking,
                  let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera
            else { return }
            logger.info("After run, before re-applying: \(DeviceTuning.describe(device))")
            applyTrackingTuning()
        }
    }

    private func apply(changedFrom old: CameraSettings) {
        switch mode {
        case .tracking:
            if settings.tracking.formatID != old.tracking.formatID || settings.tracking.hdr != old.tracking.hdr
                || (settings.tracking.tuning.focus == .auto) != (old.tracking.tuning.focus == .auto)
            {
                owner?.reconfigureTracking()
            } else if settings.tracking.tuning != old.tracking.tuning {
                applyTrackingTuning()
            }
        case .camera:
            guard settings.capture != old.capture else { return }
            scheduleCaptureApply()
        }
    }

    private func applyTrackingTuning() {
        guard let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera else { return }
        tuningNote = DeviceTuning.apply(settings.tracking.tuning, to: device)
        capabilities.trackingTuning = DeviceTuning.capabilities(of: device)
        logger.info("Tracking tuning applied: \(DeviceTuning.describe(device))")
    }

    /// Slider drags change settings many times a second; applies the newest
    /// once the previous apply has finished.
    private func scheduleCaptureApply() {
        needsCaptureApply = true
        guard captureApply == nil, let owner else { return }
        captureApply = Task {
            while needsCaptureApply, mode == .camera {
                needsCaptureApply = false
                do {
                    try await adopt(owner.capture.apply(settings.capture))
                } catch {
                    logger.error("Applying camera settings failed: \(error)")
                }
            }
            captureApply = nil
        }
    }

    private func adopt(_ configuration: CaptureConfiguration) {
        capabilities.captureFormats = configuration.formats
        capabilities.captureTuning = configuration.tuning
        capabilities.zoom = configuration.zoom
        capabilities.supportsLowLatencyStabilization = configuration.supportsLowLatencyStabilization
        tuningNote = configuration.tuningNote
    }

    /// 1920 × 1440 at 60 fps: the pose rate equals the frame rate, and 4K
    /// formats run at 30.
    static func defaultTrackingFormat(_ formats: [ARConfiguration.VideoFormat]) -> ARConfiguration.VideoFormat? {
        let candidates = formats.filter { $0.framesPerSecond == 60 }
        return candidates.first { $0.imageResolution == CGSize(width: 1920, height: 1440) } ?? candidates.first
    }
}

extension ARConfiguration.VideoFormat {
    var option: VideoFormatOption {
        VideoFormatOption(
            width: Int(imageResolution.width),
            height: Int(imageResolution.height),
            framesPerSecond: framesPerSecond,
            supportsHDR: isVideoHDRSupported,
        )
    }
}
