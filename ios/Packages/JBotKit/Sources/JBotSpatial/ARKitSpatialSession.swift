import ARKit
import AVFoundation
import Observation
import os
import RoomPlan

/// Owns the back camera: the app's one `ARSession` (world tracking with a
/// gravity-aligned world at 60 fps, relocalization against the active room map,
/// RoomPlan scans on the same session) and, while ARKit is paused, camera
/// mode's `CaptureCamera`; and the pose and camera-frame streams of both.
@MainActor
@Observable
public final class ARKitSpatialSession: SpatialSession {
    public let depth = DepthFeed()
    public let supportsDepth = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    public var depthEnabled = false {
        didSet {
            guard oldValue != depthEnabled else { return }
            depth.reset()
            reconfigureTracking()
        }
    }

    public private(set) var state = SessionState.starting
    public private(set) var tracking = TrackingState.noMap
    public private(set) var trackingIssue: TrackingIssue?
    public private(set) var relocalizingSince: Date?
    public let maps: RoomMapLibrary
    public let poseSource: any PoseSource
    public let cameraControl = ARKitCameraControl()
    /// Set while a scan runs; camera mode waits for it to end.
    public private(set) var isScanning = false

    @ObservationIgnored let session = ARSession()
    @ObservationIgnored let bridge = ARSessionBridge()
    @ObservationIgnored let capture: CaptureCamera
    @ObservationIgnored private let lidarUnavailableReason: String?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var lensCheck: Task<Void, Never>?
    /// The world map saved on entering camera mode, to relocalize against on
    /// leaving it; nil when there was none or another map was activated meanwhile.
    @ObservationIgnored private var cameraModeWorldMap: Data?
    @ObservationIgnored private var pausedPoses: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "JBotSpatial", category: "Session")
    @ObservationIgnored private let relocalizationLogger = Logger(subsystem: "JBotSpatial", category: "Relocalization")

    /// Whether this device can run world tracking; false in the simulator.
    public static var isSupported: Bool {
        ARWorldTrackingConfiguration.isSupported
    }

    public init(maps: RoomMapLibrary) {
        self.maps = maps
        poseSource = ARKitPoseSource(broadcast: bridge.poses)
        capture = CaptureCamera(sink: bridge)
        lidarUnavailableReason = RoomCaptureSession.isSupported ? nil :
            String(localized: "Scanning a room needs an iPhone with a LiDAR scanner.")
        session.delegateQueue = DispatchQueue(label: "JBotSpatial.ARSession", qos: .userInteractive)
        session.delegate = bridge
        cameraControl.owner = self
    }

    public var camera: any CameraControl {
        cameraControl
    }

    public var scanUnavailableReason: String? {
        // A scan started mid-switch would run on a session camera mode is about to pause.
        lidarUnavailableReason ?? (cameraControl.mode == .camera || cameraControl.isSwitchingMode
            ? String(localized: "Switch back to tracking to scan the room.") : nil)
    }

    var cameraModeUnavailableReason: String? {
        switch state {
        case .unsupported, .cameraDenied: String(localized: "The camera is not available.")
        case .starting: String(localized: "The camera is starting.")
        case .running, .interrupted, .failed:
            isScanning ? String(localized: "Finish the room scan first.") : nil
        }
    }

    /// The newest camera frame each time the consumer asks for one; nothing is
    /// buffered beyond that. Frames are produced only while someone listens,
    /// in tracking and camera mode alike. See `CameraFrame` for how long a
    /// frame may be held.
    public func cameraFrames() -> AsyncStream<CameraFrame> {
        bridge.frames.stream()
    }

    public func start() async {
        guard eventsTask == nil else { return }
        eventsTask = Task { [bridge] in
            for await event in bridge.events {
                handle(event)
            }
        }
        guard Self.isSupported else {
            logger.error("World tracking is not supported on this device")
            state = .unsupported
            return
        }
        guard await hasCameraAccess() else {
            logger.notice("Camera access denied")
            state = .cameraDenied
            return
        }
        logVideoFormats()
        activate(maps.active)
        lensCheck = Task { [weak self] in
            await LensSmudgeMonitor.run(
                frames: { self?.cameraFrames() ?? AsyncStream { $0.finish() } },
                report: { self?.cameraControl.isLensSmudged = $0 },
            )
        }
    }

    public func activate(_ map: RoomMapRecord?) {
        guard state != .unsupported, state != .cameraDenied else {
            maps.setActive(map)
            return
        }
        guard cameraControl.mode == .tracking else {
            // ARKit is paused; leaving camera mode relocalizes against this map from disk.
            maps.setActive(map)
            cameraModeWorldMap = nil
            return
        }
        var worldMap: ARWorldMap?
        if let map {
            do {
                worldMap = try Self.unarchive(maps.worldMap(for: map))
            } catch {
                relocalizationLogger.error("Opening world map of \(map.id) failed: \(error.localizedDescription)")
                state = .failed(String(localized: "The map “\(map.name)” could not be opened. Scan the room again."))
                maps.suspendActiveMap()
                run(worldMap: nil)
                return
            }
        }
        guard maps.setActive(map) else {
            state = .failed(String(localized: "The map could not be opened. Scan the room again."))
            run(worldMap: nil)
            return
        }
        run(worldMap: worldMap)
    }

    public func makeScan() -> any RoomScan {
        ARKitRoomScan(owner: self)
    }

    private func run(worldMap: ARWorldMap?) {
        let configuration = trackingConfiguration()
        configuration.initialWorldMap = worldMap
        bridge.updateMap(roomID: maps.active?.id) { worldMap == nil ? $0.unloadMap() : $0.loadMap() }
        depth.reset()
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        cameraControl.trackingDidRun()
        state = .running
        if let map = maps.active {
            relocalizationLogger
                .info(
                    "Relocalizing against map \(map.id) (\(worldMap?.rawFeaturePoints.points.count ?? 0) feature points)",
                )
        } else {
            relocalizationLogger.info("Tracking without a map")
        }
    }

    /// Runs the new video format or HDR choice without resetting tracking:
    /// the world frame, and so the map frame, carries on. Before the map is
    /// found there is no such frame to keep, and ARKit would forget the map it
    /// is looking for, so relocalizing starts over with the new choice.
    func reconfigureTracking() {
        guard state == .running, cameraControl.mode == .tracking, !isScanning else { return }
        guard !bridge.isAwaitingMatch, tracking != .relocalizing else {
            activate(maps.active)
            return
        }
        session.run(trackingConfiguration())
        cameraControl.trackingDidRun()
        logger.info("Tracking reconfigured: \(self.describe(self.session.configuration))")
    }

    /// Keeps the current world map in memory, pauses ARKit and opens the
    /// camera-mode camera. The pose stream repeats the last pose as `.paused`
    /// meanwhile, so nothing mistakes it for a tracked one. On failure tracking
    /// resumes and the error is rethrown.
    func enterCameraMode(_ settings: CaptureCameraSettings) async throws -> CaptureConfiguration {
        let started = ContinuousClock.now
        // While relocalizing, the session's frame is not yet the map's: relocalizing
        // against its world map later would report a match in the wrong frame.
        let isInMapFrame = maps.active == nil || tracking == .tracking || tracking == .limited
        let activeMap = maps.active?.id
        let worldMap = isInMapFrame ? try? await archivedWorldMap() : nil
        // A map activated while archiving makes this world map stale.
        cameraModeWorldMap = maps.active?.id == activeMap ? worldMap : nil
        session.pause()
        relocalizationLogger.info("""
        Camera mode: ARKit paused, world map kept in memory \
        (\(self.cameraModeWorldMap?.count ?? 0) bytes) after \(ContinuousClock.now - started)
        """)
        tracking = .paused
        trackingIssue = nil
        relocalizingSince = nil
        pausedPoses = Task { [bridge] in
            while !Task.isCancelled {
                bridge.yieldPausedPose()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        do {
            let configuration = try await capture.start(settings)
            logger.info("Camera mode running \(ContinuousClock.now - started) after the switch began")
            return configuration
        } catch {
            pausedPoses?.cancel()
            resumeTracking()
            throw error
        }
    }

    /// Stops the camera-mode camera and runs ARKit again, relocalizing against
    /// the world map kept on entering camera mode, or the active map's.
    func leaveCameraMode() async {
        await capture.stop()
        pausedPoses?.cancel()
        pausedPoses = nil
        resumeTracking()
    }

    private func resumeTracking() {
        let kept = cameraModeWorldMap.flatMap { try? Self.unarchive($0) }
        cameraModeWorldMap = nil
        var worldMap = kept
        if worldMap == nil, let map = maps.active {
            worldMap = try? Self.unarchive(maps.worldMap(for: map))
        }
        relocalizationLogger.info("""
        Leaving camera mode; relocalizing against \
        \(kept != nil ? "the kept world map" : worldMap != nil ? "the active map from disk" : "nothing")
        """)
        let configuration = trackingConfiguration()
        configuration.initialWorldMap = worldMap
        let hasMap = maps.active != nil && worldMap != nil
        bridge.updateMap(roomID: maps.active?.id) { hasMap ? $0.loadMap() : $0.unloadMap() }
        depth.reset()
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        cameraControl.trackingDidRun()
        state = .running
        tracking = hasMap ? .relocalizing : .noMap
        relocalizingSince = hasMap ? .now : nil
    }

    private func handle(_ event: SessionEvent) {
        switch event {
        case let .tracking(tracking, issue):
            if tracking != self.tracking {
                relocalizationLogger
                    .info("Tracking \(String(describing: self.tracking)) -> \(String(describing: tracking))")
                if self.tracking == .relocalizing, tracking == .tracking, let relocalizingSince {
                    relocalizationLogger
                        .info(
                            "Relocalized after \(Date.now.timeIntervalSince(relocalizingSince), format: .fixed(precision: 1)) s",
                        )
                }
            }
            relocalizingSince = tracking == .relocalizing ? (relocalizingSince ?? .now) : nil
            self.tracking = tracking
            trackingIssue = issue
        case .interrupted:
            state = .interrupted
        case .interruptionEnded:
            state = .running
        case .cameraDenied:
            state = .cameraDenied
        case let .failed(message):
            state = .failed(message)
        }
    }

    private func hasCameraAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    private func logVideoFormats() {
        for format in ARWorldTrackingConfiguration.supportedVideoFormats {
            logger.debug("""
            Video format \(Int(format.imageResolution.width))x\(Int(format.imageResolution.height)) \
            @\(format.framesPerSecond) \(format.captureDeviceType.rawValue) HDR \(format.isVideoHDRSupported)
            """)
        }
        logger.info("Using \(self.describe(self.trackingConfiguration()))")
        if let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera {
            logger.info("Configurable capture device \(device.localizedName): \(DeviceTuning.describe(device))")
        } else {
            logger.notice("No configurable capture device; tracking-mode tuning is unavailable")
        }
    }

    private func describe(_ configuration: ARConfiguration?) -> String {
        guard let configuration else { return "no configuration" }
        let format = configuration.videoFormat
        return """
        \(Int(format.imageResolution.width))x\(Int(format.imageResolution.height))@\(format.framesPerSecond) \
        HDR \(configuration.videoHDRAllowed)
        """
    }

    var mappingStatus: MappingStatus {
        switch session.currentFrame?.worldMappingStatus {
        case .limited: .limited
        case .extending: .extending
        case .mapped: .mapped
        case .notAvailable, nil: .notAvailable
        @unknown default: .notAvailable
        }
    }

    /// Starts a fresh world for a new map. The scan reports `noMap` until it is
    /// saved.
    func beginScan() {
        precondition(!isScanning, "Only one scan may run at a time")
        isScanning = true
        bridge.frames.isPaused = true
        bridge.updateMap { $0.unloadMap() }
        depth.reset()
        session.run(scanConfiguration(), options: [.resetTracking, .removeExistingAnchors])
        cameraControl.trackingDidRun()
        state = .running
        relocalizationLogger.info("Scan started in a fresh world frame")
    }

    /// Called once RoomPlan has started, to record what it did to the session.
    func logScanSession(_ moment: String) {
        let configuration = session.configuration as? ARWorldTrackingConfiguration
        logger.info("""
        \(moment): delegate is bridge \(self.session.delegate === self.bridge), \
        reconstruction \(configuration?.sceneReconstruction.rawValue ?? 0), \
        semantics \(configuration?.frameSemantics.rawValue ?? 0), \
        \(Int(configuration?.videoFormat.imageResolution.width ?? 0))@\(configuration?.videoFormat.framesPerSecond ?? 0)
        """)
    }

    /// Ends a scan. A saved scan's world becomes the active map's frame without
    /// relocalizing; otherwise the previously active map is relocalized again.
    func endScan(saved: Bool) {
        guard isScanning else { return }
        isScanning = false
        bridge.frames.isPaused = false
        if session.delegate !== bridge {
            logger.notice("RoomPlan replaced the session delegate; restoring it")
            session.delegate = bridge
        }
        if saved {
            bridge.updateMap(roomID: maps.active?.id) { $0.adoptCurrentFrame() }
            // Same session, no reset: the world frame, and so the map frame, carries on.
            session.run(trackingConfiguration())
            cameraControl.trackingDidRun()
            relocalizationLogger.info("Scan saved; tracking in its frame")
        } else {
            relocalizationLogger.info("Scan abandoned")
            activate(maps.active)
        }
    }

    /// The current world map, archived. Throws when ARKit has no map yet.
    func archivedWorldMap() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            // Runs on the delegate queue; archives there so the map never crosses actors.
            session.getCurrentWorldMap { @Sendable worldMap, error in
                guard let worldMap else {
                    continuation.resume(throwing: error ?? ARError(.insufficientFeatures))
                    return
                }
                continuation.resume(with: Result {
                    try NSKeyedArchiver.archivedData(withRootObject: worldMap, requiringSecureCoding: true)
                })
            }
        }
    }

    private func trackingConfiguration() -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        cameraControl.configure(configuration)
        if depthEnabled, supportsDepth {
            configuration.frameSemantics.insert(.sceneDepth)
            if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
                configuration.sceneReconstruction = .mesh
            }
        }
        return configuration
    }

    /// Room scans also request classifications, which the live mesh does not need.
    private func scanConfiguration() -> ARWorldTrackingConfiguration {
        let configuration = trackingConfiguration()
        configuration.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            configuration.sceneReconstruction = .meshWithClassification
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            configuration.frameSemantics.insert(.sceneDepth)
        }
        return configuration
    }

    private static func unarchive(_ data: Data) throws -> ARWorldMap {
        guard let map = try NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data) else {
            throw ARError(.invalidWorldMap)
        }
        return map
    }
}
