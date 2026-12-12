import Foundation
import JBotContracts
import JBotSpatial
import JBotSync
import Observation
import os

/// Runs object detection on the camera as `perception/config` selects: off,
/// Core ML on the phone, or the inference service. Results from either
/// backend land in `latest`; on-device results are also published on
/// `perception/detections` so the dashboard sees them.
@MainActor
@Observable
public final class Perception {
    public private(set) var options = PerceptionOptions(nil)
    /// The newest result of the selected backend; cleared when it changes.
    public private(set) var latest: FrameDetections?
    public private(set) var stats: DetectionStats?
    public private(set) var isLoadingModel = false
    /// Why the on-device backend cannot run, if it cannot.
    public private(set) var onDeviceUnavailableReason: String?
    /// Format of frames published for the inference service.
    public var imageFormat: ImageFormat {
        didSet {
            UserDefaults.standard.set(imageFormat.rawValue, forKey: Self.imageFormatKey)
            restart()
        }
    }

    @ObservationIgnored private let sync: SyncClient
    @ObservationIgnored private let spatial: any SpatialSession
    @ObservationIgnored private let modelURL: URL?
    @ObservationIgnored private var model: YOLOModel?
    @ObservationIgnored private var pipeline: Task<Void, Never>?
    @ObservationIgnored private var recent = RecentResults()
    private var presence: JBPresence?
    private static let imageFormatKey = "perception.imageFormat"
    private static let serviceName = "inference"
    private let logger = Logger(subsystem: "JBotPerception", category: "Perception")

    /// `modelURL` is the compiled model (`.mlmodelc`); nil leaves the on-device
    /// backend unavailable.
    public init(sync: SyncClient, spatial: any SpatialSession, modelURL: URL?) {
        self.sync = sync
        self.spatial = spatial
        self.modelURL = modelURL
        imageFormat = UserDefaults.standard.string(forKey: Self.imageFormatKey).flatMap(ImageFormat.init) ?? .jpeg
        if modelURL == nil {
            onDeviceUnavailableReason = String(localized: "This build has no detection model.")
        }
    }

    /// Why the inference service cannot be selected, if it cannot.
    public var serverUnavailableReason: String? {
        guard sync.state == .connected else {
            return String(localized: "Connect to the robot to use the inference server.")
        }
        let hasService = presence?.peers.contains { $0.role == .service && $0.name == Self.serviceName } ?? false
        return hasService ? nil :
            String(localized: "No inference server is connected to the robot. Start it with just inference-dev.")
    }

    /// Follows the config and the hub's presence until cancelled.
    public func run() async {
        async let config: Void = followConfig()
        async let presence: Void = followPresence()
        _ = await (config, presence)
        pipeline?.cancel()
    }

    /// Publishes a config that selects `backend`, keeping the rest of it.
    public func select(_ backend: InferenceBackend) {
        sync.publish(
            Topics.perceptionConfig,
            PerceptionOptions.config(sync.latest(Topics.perceptionConfig), selecting: backend),
        )
    }

    private func followConfig() async {
        for await config in sync.subscribe(Topics.perceptionConfig) {
            let options = PerceptionOptions(config)
            guard options != self.options else { continue }
            self.options = options
            restart()
        }
    }

    private func followPresence() async {
        for await presence in sync.subscribe(Topics.hubPresence) {
            self.presence = presence
        }
    }

    private func restart() {
        pipeline?.cancel()
        latest = nil
        stats = nil
        recent = RecentResults()
        let options = options
        pipeline = Task { [weak self] in
            guard let detector = await self?.detector(for: options), !Task.isCancelled, let self else { return }
            logger.info("Detecting with \(String(describing: options.backend)) at up to \(options.maxFPS) fps")
            for await result in detector.detections(from: spatial.cameraFrames(), options: options) {
                show(result)
            }
        }
    }

    private func detector(for options: PerceptionOptions) async -> (any Detector)? {
        switch options.backend {
        case .off:
            nil
        case .remote:
            RemoteDetector(sync: sync, format: imageFormat)
        case .onDevice:
            await loadModel().map(OnDeviceDetector.init)
        }
    }

    private func loadModel() async -> YOLOModel? {
        if let model { return model }
        guard let modelURL else { return nil }
        isLoadingModel = true
        defer { isLoadingModel = false }
        do {
            let model = try await Task.detached(priority: .userInitiated) {
                try YOLOModel(compiledModelAt: modelURL)
            }.value
            self.model = model
            onDeviceUnavailableReason = nil
            return model
        } catch {
            logger.error("Loading the detection model failed: \(error)")
            onDeviceUnavailableReason = error.localizedDescription
            return nil
        }
    }

    private func show(_ result: FrameDetections) {
        latest = result
        stats = recent.add(result)
        if result.backend == .onDevice, sync.state == .connected {
            sync.publish(
                Topics.perceptionDetections,
                result.contract(capturedAtUnixNs: sync.clock.hubTime(at: result.capturedAt)),
            )
        }
    }
}

/// Rate and timing of recent results, for the overlay's readout.
public struct DetectionStats: Equatable, Sendable {
    public var framesPerSecond: Double
    /// Median time from capture to result on the phone.
    public var latency: Duration
    /// Median model execution time.
    public var inferenceTime: Duration
}

private struct RecentResults {
    private static let window = 20
    private var results: [FrameDetections] = []

    mutating func add(_ result: FrameDetections) -> DetectionStats? {
        results.append(result)
        if results.count > Self.window {
            results.removeFirst()
        }
        guard let first = results.first, results.count > 1 else { return nil }
        let span = result.receivedAt.timeIntervalSince(first.receivedAt)
        return DetectionStats(
            framesPerSecond: span > 0 ? Double(results.count - 1) / span : 0,
            latency: Self.median(results.map(\.latency)),
            inferenceTime: Self.median(results.map(\.inferenceTime)),
        )
    }

    private static func median(_ values: [Duration]) -> Duration {
        values.sorted()[values.count / 2]
    }
}
