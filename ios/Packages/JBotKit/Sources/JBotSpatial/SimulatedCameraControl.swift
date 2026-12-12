import CoreGraphics
import Observation

/// `CameraControl` for the simulator and previews: an iPhone 16 Pro's
/// lenses and formats, settings that are kept but change nothing, and a mode
/// switch that pauses the simulated tracking like the real one.
@MainActor
@Observable
public final class SimulatedCameraControl: CameraControl {
    public private(set) var mode = CameraMode.tracking
    public private(set) var isSwitchingMode = false
    public let modeUnavailableReason: String? = nil
    public private(set) var capabilities: CameraCapabilities
    public let tuningNote: String? = nil
    public let isLensSmudged = false
    public var settings: CameraSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
        }
    }

    @ObservationIgnored var onModeChange: ((CameraMode) -> Void)?

    public init(settings: CameraSettings = .saved()) {
        self.settings = settings
        let tuning = TuningCapabilities(
            exposureBias: -8 ... 8,
            shutter: 1.0 / 8000 ... 1.0 / 30,
            shutterPriority: .native,
            lockedWhiteBalance: true,
            lockedFocus: true,
        )
        capabilities = CameraCapabilities()
        capabilities.trackingFormats = [
            VideoFormatOption(width: 1920, height: 1440, framesPerSecond: 60, supportsHDR: false),
            VideoFormatOption(width: 1920, height: 1080, framesPerSecond: 60, supportsHDR: false),
            VideoFormatOption(width: 1280, height: 720, framesPerSecond: 60, supportsHDR: false),
            VideoFormatOption(width: 3840, height: 2880, framesPerSecond: 30, supportsHDR: true),
            VideoFormatOption(width: 3840, height: 2160, framesPerSecond: 30, supportsHDR: true),
        ]
        capabilities.trackingTuning = tuning
        capabilities.lenses = [
            LensOption(id: "AVCaptureDeviceTypeBuiltInUltraWideCamera", title: ".5×", isVirtual: false),
            LensOption(id: "AVCaptureDeviceTypeBuiltInWideAngleCamera", title: "1×", isVirtual: false),
            LensOption(id: "AVCaptureDeviceTypeBuiltInTelephotoCamera", title: "5×", isVirtual: false),
            LensOption(id: "AVCaptureDeviceTypeBuiltInTripleCamera", title: "Auto", isVirtual: true),
        ]
        capabilities.captureFormats = [
            VideoFormatOption(width: 3840, height: 2160, framesPerSecond: 60, supportsHDR: true),
            VideoFormatOption(width: 1920, height: 1440, framesPerSecond: 60, supportsHDR: false),
            VideoFormatOption(width: 1920, height: 1080, framesPerSecond: 120, supportsHDR: false),
            VideoFormatOption(width: 1280, height: 720, framesPerSecond: 240, supportsHDR: false),
        ]
        capabilities.captureTuning = tuning
        capabilities.zoom = 1 ... 10
        capabilities.supportsLowLatencyStabilization = true
    }

    public func setMode(_ newMode: CameraMode) async {
        guard newMode != mode, !isSwitchingMode else { return }
        isSwitchingMode = true
        try? await Task.sleep(for: .milliseconds(400))
        mode = newMode
        isSwitchingMode = false
        onModeChange?(newMode)
    }

    public func focus(atUpright _: CGPoint) {}
}
