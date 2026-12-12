import CoreGraphics
import Foundation
import Observation

public struct VideoFormatOption: Identifiable, Hashable, Sendable {
    /// Stable across launches, e.g. "1920x1440@60".
    public let id: String
    public let width: Int
    public let height: Int
    public let framesPerSecond: Int
    public let supportsHDR: Bool

    public init(width: Int, height: Int, framesPerSecond: Int, supportsHDR: Bool) {
        id = "\(width)x\(height)@\(framesPerSecond)"
        self.width = width
        self.height = height
        self.framesPerSecond = framesPerSecond
        self.supportsHDR = supportsHDR
    }

    public var title: String {
        "\(width) × \(height) · \(framesPerSecond) fps"
    }
}

public struct LensOption: Identifiable, Hashable, Sendable {
    /// The capture device type, e.g. `AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue`.
    public let id: String
    /// Short label for a lens pill: "0.5×", "1×", "5×", or the virtual device's name.
    public let title: String
    /// A virtual device switches between its lenses as it zooms.
    public let isVirtual: Bool

    public init(id: String, title: String, isVirtual: Bool) {
        self.id = id
        self.title = title
        self.isVirtual = isVirtual
    }
}

public enum ShutterPrioritySupport: Equatable, Sendable {
    /// iOS 27 exposure priority: fixed duration, automatic ISO.
    case native
    /// ISO computed once to keep the current brightness, then fixed.
    case fixedISO
    case unavailable
}

/// What one capture device can do, for the controls that tune it.
public struct TuningCapabilities: Equatable, Sendable {
    /// EV.
    public var exposureBias: ClosedRange<Float>
    /// Seconds.
    public var shutter: ClosedRange<Double>
    public var shutterPriority: ShutterPrioritySupport
    public var lockedWhiteBalance: Bool
    public var lockedFocus: Bool

    public init(
        exposureBias: ClosedRange<Float>,
        shutter: ClosedRange<Double>,
        shutterPriority: ShutterPrioritySupport,
        lockedWhiteBalance: Bool,
        lockedFocus: Bool,
    ) {
        self.exposureBias = exposureBias
        self.shutter = shutter
        self.shutterPriority = shutterPriority
        self.lockedWhiteBalance = lockedWhiteBalance
        self.lockedFocus = lockedFocus
    }
}

public struct CameraCapabilities: Equatable, Sendable {
    /// ARKit's world-tracking formats on the back camera.
    public var trackingFormats: [VideoFormatOption] = []
    /// Nil when ARKit offers no configurable capture device (no ultra-wide camera).
    public var trackingTuning: TuningCapabilities?
    /// Back cameras for camera mode, widest first.
    public var lenses: [LensOption] = []
    /// Formats of the selected lens.
    public var captureFormats: [VideoFormatOption] = []
    /// Of the selected lens; nil until camera mode has opened it.
    public var captureTuning: TuningCapabilities?
    /// Zoom as shown to the user, for the selected lens.
    public var zoom: ClosedRange<Double> = 1 ... 1
    public var supportsLowLatencyStabilization = false

    public init() {}
}

/// The back camera's owner and its settings: the mode switch, lenses, formats
/// and image tuning. `ARKitCameraControl` on devices, `SimulatedCameraControl`
/// in the simulator. Reached through `SpatialSession.camera`.
@MainActor
public protocol CameraControl: AnyObject, Observable {
    var mode: CameraMode { get }
    /// Set while the mode changes: the world map is saved or tracking restarts.
    var isSwitchingMode: Bool { get }
    /// Why the mode cannot change now; nil when it can.
    var modeUnavailableReason: String? { get }
    var capabilities: CameraCapabilities { get }
    /// Changes apply to the camera at once and are saved for the next launch.
    var settings: CameraSettings { get set }
    /// What could not be applied as asked, for the user; nil when everything was.
    var tuningNote: String? { get }
    /// Set when the newest lens check found the lens smudged.
    var isLensSmudged: Bool { get }

    func setMode(_ mode: CameraMode) async
    /// Focuses and meters at a normalized point of the image as shown upright;
    /// camera mode only.
    func focus(atUpright point: CGPoint)
}
