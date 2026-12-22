import JBotContracts

/// Where detection runs, as `perception/config` selects it.
public enum InferenceBackend: Equatable, Sendable, CaseIterable {
    case off
    case onDevice
    case remote

    /// Unset and unknown values mean off.
    public init(_ backend: JBInferenceBackend) {
        switch backend {
        case .onDevice: self = .onDevice
        case .remote: self = .remote
        case .off, .unspecified, .UNRECOGNIZED: self = .off
        }
    }

    public var contract: JBInferenceBackend {
        switch self {
        case .off: .off
        case .onDevice: .onDevice
        case .remote: .remote
        }
    }
}

/// `perception/config` with its zero values replaced by the defaults the
/// inference service uses (`default_config` in `inference/`), plus the phone's
/// own limits.
public struct PerceptionOptions: Equatable, Sendable {
    public static let defaultModel = "yolo26n"
    public static let defaultConfidence: Float = 0.4
    public static let defaultMaxSide = 640
    public static let defaultQuality = 0.7
    /// Limit remote image encoding independently from local inference.
    public static let phoneMaxFPS = 15.0
    public static let localMaxFPS = 30.0

    public var backend: InferenceBackend
    public var model: String
    public var confidenceThreshold: Float
    /// Frames per second the phone runs inference on or publishes.
    public var maxFPS: Double
    /// Longest side of published frames, in pixels.
    public var frameMaxSide: Int
    /// JPEG/HEIC quality in (0, 1].
    public var frameQuality: Double

    public init(_ config: JBPerceptionConfig?) {
        let config = config ?? JBPerceptionConfig()
        backend = InferenceBackend(config.backend)
        model = config.model.isEmpty ? Self.defaultModel : config.model
        confidenceThreshold = config.confidenceThreshold > 0 && config.confidenceThreshold < 1
            ? config.confidenceThreshold : Self.defaultConfidence
        if backend == .onDevice {
            maxFPS = config.onDeviceMaxFps == 0 ? 20 : min(Double(config.onDeviceMaxFps), Self.localMaxFPS)
        } else {
            maxFPS = config.maxFps == 0 ? Self.phoneMaxFPS : min(Double(config.maxFps), Self.phoneMaxFPS)
        }
        frameMaxSide = config.frameMaxSide == 0 ? Self.defaultMaxSide : Int(config.frameMaxSide)
        frameQuality = config.frameQuality > 0 && config.frameQuality <= 1
            ? Double(config.frameQuality) : Self.defaultQuality
    }

    /// The config to publish to switch to `backend`: `current` with only the
    /// backend changed, or the service's defaults when the hub has none yet.
    public static func config(
        _ current: JBPerceptionConfig?,
        selecting backend: InferenceBackend,
    ) -> JBPerceptionConfig {
        var config = current ?? defaultConfig
        config.backend = backend.contract
        return config
    }

    static var defaultConfig: JBPerceptionConfig {
        var config = JBPerceptionConfig()
        config.model = defaultModel
        config.confidenceThreshold = defaultConfidence
        config.maxFps = 10
        config.frameMaxSide = UInt32(defaultMaxSide)
        config.frameQuality = Float(defaultQuality)
        return config
    }
}
