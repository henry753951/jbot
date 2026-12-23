import Foundation
import Observation
import simd
import Synchronization

/// Stands in for `ARKitSpatialSession` in the simulator: poses follow
/// `SimulatedPoseSource`, relocalizing takes two seconds, scans produce a
/// sample room around the simulated path, and the camera shows still images.
@MainActor
@Observable
public final class SimulatedSpatialSession: SpatialSession {
    public let depth = DepthFeed()
    public let supportsDepth = true
    public var depthEnabled = false {
        didSet {
            guard oldValue != depthEnabled else { return }
            depth.reset()
            simulatedCamera.depthEnabled.withLock { $0 = depthEnabled }
        }
    }

    public private(set) var tracking = TrackingState.noMap
    public private(set) var relocalizingSince: Date?
    public let state = SessionState.running
    public let trackingIssue: TrackingIssue? = nil
    public let maps: RoomMapLibrary
    public let poseSource: any PoseSource
    public let cameraControl = SimulatedCameraControl()

    @ObservationIgnored private let reportedTracking: TrackingBox
    @ObservationIgnored private let simulatedCamera: SimulatedCamera
    @ObservationIgnored private var relocalization: Task<Void, Never>?
    @ObservationIgnored private var cameraTask: Task<Void, Never>?

    /// `cameraImages` are shown in turn as the camera image; none shows nothing.
    public init(maps: RoomMapLibrary, cameraImages: [URL] = []) {
        self.maps = maps
        let reportedTracking = TrackingBox()
        self.reportedTracking = reportedTracking
        let camera = SimulatedCamera(imageURLs: cameraImages)
        simulatedCamera = camera
        poseSource = TrackedPoseSource(
            base: SimulatedPoseSource(tracking: .noMap),
            tracking: reportedTracking,
            camera: camera,
        )
        cameraControl.onModeChange = { [weak self] mode in self?.cameraModeChanged(to: mode) }
    }

    public var camera: any CameraControl {
        cameraControl
    }

    public var scanUnavailableReason: String? {
        cameraControl.mode == .camera || cameraControl.isSwitchingMode
            ? String(localized: "Switch back to tracking to scan the room.") : nil
    }

    public func cameraFrames() -> AsyncStream<CameraFrame> {
        simulatedCamera.frames.stream()
    }

    var viewRotationAngle: Double? {
        get { simulatedCamera.viewRotationAngle }
        set { simulatedCamera.viewRotationAngle = newValue }
    }

    public func start() async {
        activate(maps.active)
        guard cameraTask == nil else { return }
        let latestPose = reportedTracking
        cameraTask = Task.detached { [simulatedCamera, poseSource] in
            await withDiscardingTaskGroup { group in
                group.addTask {
                    for await pose in poseSource.poses() {
                        latestPose.pose.withLock { $0 = pose }
                    }
                }
                group.addTask {
                    await simulatedCamera.run { latestPose.pose.withLock { $0 } }
                }
            }
        }
    }

    public func activate(_ map: RoomMapRecord?) {
        relocalization?.cancel()
        guard cameraControl.mode == .tracking else {
            maps.setActive(map)
            return
        }
        guard maps.setActive(map), map != nil else {
            report(.noMap)
            return
        }
        report(.relocalizing)
        relocalization = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            report(.tracking)
        }
    }

    public func makeScan() -> any RoomScan {
        SimulatedRoomScan(owner: self)
    }

    func beginScan() {
        relocalization?.cancel()
        simulatedCamera.frames.isPaused = true
        report(.noMap)
    }

    func endScan(saved: Bool) {
        simulatedCamera.frames.isPaused = false
        if saved {
            report(.tracking)
        } else {
            activate(maps.active)
        }
    }

    private func cameraModeChanged(to mode: CameraMode) {
        switch mode {
        case .camera:
            relocalization?.cancel()
            report(.paused)
        case .tracking:
            activate(maps.active)
        }
    }

    private func report(_ tracking: TrackingState) {
        self.tracking = tracking
        relocalizingSince = tracking == .relocalizing ? .now : nil
        reportedTracking.value.withLock { $0 = (tracking, tracking == .tracking ? maps.active?.id : nil) }
    }
}

private final class TrackingBox: Sendable {
    let value = Mutex<(TrackingState, UUID?)>((.noMap, nil))
    /// The newest pose, for the simulated camera's frames.
    let pose = Mutex<DevicePose?>(nil)
}

/// `base`'s path with the session's current tracking state.
private struct TrackedPoseSource: PoseSource {
    let base: SimulatedPoseSource
    let tracking: TrackingBox
    let camera: SimulatedCamera

    func poses() -> AsyncStream<DevicePose> {
        let base = base
        let tracking = tracking
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let relay = Task {
                for await var pose in base.poses() {
                    (pose.tracking, pose.roomID) = tracking.value.withLock { $0 }
                    // The synthetic path describes an upright camera. Apply the sensor roll
                    // that a physical device would report when the preview rotates.
                    let roll = Float(camera.viewRotationAngle ?? 90) * -.pi / 180
                    pose.orientation = pose.orientation * simd_quatf(angle: roll, axis: [0, 0, 1])
                    continuation.yield(pose)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in relay.cancel() }
        }
    }
}
