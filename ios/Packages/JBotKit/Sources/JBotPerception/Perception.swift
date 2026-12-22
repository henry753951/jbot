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
            if options.backend == .remote, oldValue != imageFormat { restart() }
        }
    }

    @ObservationIgnored private let sync: SyncClient
    @ObservationIgnored private let spatial: any SpatialSession
    @ObservationIgnored private let modelURL: URL?
    @ObservationIgnored private var modelLoad: Task<Result<YOLOModel, any Error>, Never>?
    @ObservationIgnored private var pipeline: Task<Void, Never>?
    /// Whether the running pipeline publishes frames for the inference service.
    @ObservationIgnored private var isServingRemote = false
    @ObservationIgnored private var recent = RecentResults()
    @ObservationIgnored private var locations = LocationPublisher()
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
            return String(localized: "Connect to the hub to use server detection.")
        }
        let hasService = presence?.peers.contains { $0.role == .service && $0.name == Self.serviceName } ?? false
        return hasService ? nil :
            String(localized: "The inference server is offline.")
    }

    /// Follows the config and the hub's presence until cancelled.
    public func run() async {
        async let config: Void = followConfig()
        async let presence: Void = followPresence()
        async let server: Void = followServerAvailability()
        _ = await (config, presence, server)
        pipeline?.cancel()
    }

    /// Publishes a config that selects `backend`, keeping the rest of it.
    public func select(_ backend: InferenceBackend) {
        sync.publish(
            Topics.perceptionConfig,
            PerceptionOptions.config(sync.latest(Topics.perceptionConfig), selecting: backend),
        )
    }

    public func adjust(_ change: (inout JBPerceptionConfig) -> Void) {
        var config = sync.latest(Topics.perceptionConfig) ?? PerceptionOptions.defaultConfig
        change(&config)
        sync.publish(Topics.perceptionConfig, config)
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

    /// Frames for a service that is gone only cost encoding, battery and heat;
    /// the server pipeline runs only while the service is there.
    private func followServerAvailability() async {
        for await isAvailable in Observations({ [unowned self] in serverUnavailableReason == nil }) {
            if options.backend == .remote, isAvailable != isServingRemote {
                restart()
            }
        }
    }

    private func restart() {
        pipeline?.cancel()
        latest = nil
        stats = nil
        recent = RecentResults()
        let options = options
        isServingRemote = options.backend == .remote && serverUnavailableReason == nil
        pipeline = Task { [weak self] in
            guard let detector = await self?.detector(for: options), !Task.isCancelled, let self else { return }
            logger.info("Detecting with \(String(describing: options.backend)) at up to \(options.maxFPS) fps")
            for await result in detector.detections(from: spatial.cameraFrames(), options: options) {
                // A result already buffered when the backend changed is stale.
                guard !Task.isCancelled else { break }
                show(result)
            }
        }
    }

    private func detector(for options: PerceptionOptions) async -> (any Detector)? {
        switch options.backend {
        case .off:
            nil
        case .remote:
            isServingRemote ? RemoteDetector(sync: sync, format: imageFormat) : nil
        case .onDevice:
            await loadModel().map(OnDeviceDetector.init)
        }
    }

    /// Loads the model once, however often the backend is switched while it loads.
    private func loadModel() async -> YOLOModel? {
        guard let modelURL else { return nil }
        let load = modelLoad ?? Task.detached(priority: .userInitiated) {
            Result { try YOLOModel(compiledModelAt: modelURL) }
        }
        modelLoad = load
        isLoadingModel = true
        let result = await load.value
        isLoadingModel = false
        switch result {
        case let .success(model):
            onDeviceUnavailableReason = nil
            return model
        case let .failure(error):
            logger.error("Loading the detection model failed: \(error)")
            onDeviceUnavailableReason = error.localizedDescription
            return nil
        }
    }

    private func show(_ result: FrameDetections) {
        latest = result
        if let updated = recent.add(result) { stats = updated }
        guard sync.state == .connected else { return }
        let timestamp = sync.clock.hubTime(at: result.capturedAt)
        if result.backend == .onDevice {
            sync.publish(Topics.perceptionDetections, result.contract(capturedAtUnixNs: timestamp))
        }
        guard spatial.depthEnabled, spatial.tracking == .tracking, spatial.state == .running,
              spatial.camera.mode == .tracking, !spatial.camera.isSwitchingMode,
              let roomID = spatial.maps.active?.id,
              let located = locations.next(result, in: roomID, capturedAtUnixNs: timestamp) else { return }
        sync.publish(Topics.perceptionLocatedDetections, located)
    }
}

/// Rate-limit by send time, even if remote replies arrive in a burst.
struct LocationPublisher {
    private var last: (frameID: UInt64, sent: ContinuousClock.Instant)?

    mutating func next(
        _ result: FrameDetections, in roomID: UUID, capturedAtUnixNs: UInt64,
        now: ContinuousClock.Instant = .now, date: Date = .now,
    ) -> JBDetections? {
        if let last, result.frameID <= last.frameID || now - last.sent < .milliseconds(334) { return nil }
        guard (0 ... 1).contains(date.timeIntervalSince(result.capturedAt)),
              let located = result.located(in: roomID, capturedAtUnixNs: capturedAtUnixNs) else { return nil }
        last = (result.frameID, now)
        return located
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
    private var lastReport = Date.distantPast

    mutating func add(_ result: FrameDetections) -> DetectionStats? {
        results.append(result)
        if results.count > Self.window {
            results.removeFirst()
        }
        guard let first = results.first, results.count > 1,
              result.receivedAt.timeIntervalSince(lastReport) >= 0.25 else { return nil }
        lastReport = result.receivedAt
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
