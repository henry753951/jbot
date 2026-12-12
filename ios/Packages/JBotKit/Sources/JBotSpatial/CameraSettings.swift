import Foundation

/// Who owns the back camera. ARKit and AVCapture cannot share it (see
/// `docs/research/ios-spatial-imaging-apis.md`, 3.1), so there is one owner at
/// a time.
public enum CameraMode: String, Codable, Sendable {
    /// ARKit owns the camera: the pose is tracked, the robot may drive.
    case tracking
    /// AVCapture owns the camera for lens, zoom and full manual control; ARKit
    /// is paused, so the pose is not tracked until tracking resumes.
    case camera
}

public enum ExposureMode: String, Codable, Sendable {
    case auto
    /// A fixed short shutter with ISO following the scene, against motion blur
    /// while driving. Native on iOS 27; earlier, ISO is fixed once to match the
    /// brightness at the moment it is applied.
    case shutterPriority
}

public struct ExposureSettings: Codable, Equatable, Sendable {
    public var mode = ExposureMode.auto
    /// Exposure target bias in EV.
    public var bias: Float = 0
    /// Exposure duration in seconds for `shutterPriority`.
    public var shutter: Double = 1.0 / 500

    public init() {}
}

/// The iOS 26 temperature and tint presets.
public enum WhiteBalancePreset: String, Codable, Sendable, CaseIterable {
    case daylight
    case cloudy
    case shade
    case tungsten
    case fluorescent
}

public enum WhiteBalanceSetting: Codable, Equatable, Sendable {
    case auto
    /// Locked at whatever auto white balance had reached.
    case locked
    case preset(WhiteBalancePreset)
}

public enum FocusSetting: Codable, Equatable, Sendable {
    case auto
    /// `lensPosition` 0 (closest) ... 1 (furthest), as `AVCaptureDevice` uses.
    case locked(lensPosition: Float)
}

/// Exposure, white balance and focus, applied the same way to ARKit's
/// configurable capture device and to the camera-mode device.
public struct ImageTuning: Codable, Equatable, Sendable {
    public var exposure = ExposureSettings()
    public var whiteBalance = WhiteBalanceSetting.auto
    public var focus = FocusSetting.auto

    public init() {}
}

public struct TrackingCameraSettings: Codable, Equatable, Sendable {
    /// A `VideoFormatOption.id`; nil picks 1920 × 1440 at 60 fps.
    public var formatID: String?
    /// Only on formats that support it.
    public var hdr = false
    public var tuning = ImageTuning()

    public init() {}
}

public struct CaptureCameraSettings: Codable, Equatable, Sendable {
    /// A `LensOption.id`; nil picks the wide camera.
    public var lensID: String?
    /// A `VideoFormatOption.id` of the lens; nil picks 1920 × 1440 at the
    /// highest frame rate offered.
    public var formatID: String?
    public var tuning = ImageTuning()
    /// `.lowLatency` stabilisation where the format offers it, else none.
    public var stabilizes = true
    /// Zoom as shown to the user (1 = the wide camera), not the device's
    /// `videoZoomFactor`.
    public var zoom: Double = 1

    public init() {}
}

/// Camera settings for both modes, saved across launches. The app always
/// starts in tracking mode, so the robot never starts without a pose.
public struct CameraSettings: Codable, Equatable, Sendable {
    public var tracking = TrackingCameraSettings()
    public var capture = CaptureCameraSettings()

    public init() {}

    private static let key = "camera.settings"

    public static func saved(in defaults: UserDefaults = .standard) -> CameraSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(CameraSettings.self, from: data)
        else { return CameraSettings() }
        return settings
    }

    public func save(in defaults: UserDefaults = .standard) {
        // Plain value types; encoding cannot fail.
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
