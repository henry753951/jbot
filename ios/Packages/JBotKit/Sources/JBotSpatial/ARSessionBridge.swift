import ARKit
import os
import Synchronization

/// Poses from the ARKit session's camera frames, at the camera's frame rate.
public struct ARKitPoseSource: PoseSource {
    let broadcast: Broadcast<DevicePose>

    public func poses() -> AsyncStream<DevicePose> {
        broadcast.stream()
    }
}

/// Changes the main actor needs to hear about, in the order ARKit reported them.
enum SessionEvent: Sendable {
    case tracking(TrackingState, TrackingIssue?)
    case interrupted
    case interruptionEnded
    case cameraDenied
    case failed(String)
}

/// The `ARSession` delegate. ARKit calls it on the session's delegate queue;
/// it copies what it needs out of each frame without retaining the frame, fans
/// poses and camera frames out, and forwards state changes to the main actor
/// as `events`. Camera mode's frames come through it too, so frame ids and
/// the frame stream carry on across modes.
final class ARSessionBridge: NSObject, ARSessionDelegate, CaptureFrameSink, Sendable {
    let poses = Broadcast<DevicePose>()
    let frames = Broadcast<CameraFrame>()
    let events: AsyncStream<SessionEvent>

    private struct State {
        var machine = TrackingStateMachine()
        var roomID: UUID?
        var reported: (TrackingState, TrackingIssue?)?
        var viewRotationAngle: Double?
        var hasLoggedFirstFrame = false
        var lastFrameID: UInt64 = 0
        /// The last tracked pose, kept for camera mode's frames and heartbeat.
        var lastPose: DevicePose?
    }

    private let state = Mutex(State())
    private let eventSink: AsyncStream<SessionEvent>.Continuation
    private let logger = Logger(subsystem: "JBotSpatial", category: "Session")

    override init() {
        (events, eventSink) = AsyncStream.makeStream(of: SessionEvent.self)
        super.init()
    }

    /// Updates map state before the session runs with a new configuration;
    /// the next frame reports its tracking state afresh.
    func updateMap(roomID: UUID? = nil, _ change: (inout TrackingStateMachine) -> Void) {
        state.withLock {
            change(&$0.machine)
            $0.roomID = roomID
            $0.reported = nil
        }
    }

    var isAwaitingMatch: Bool {
        state.withLock(\.machine.isAwaitingMatch)
    }

    var viewRotationAngle: Double? {
        state.withLock(\.viewRotationAngle)
    }

    /// The last tracked pose, marked paused, while camera mode owns the
    /// camera. It keeps its capture time: it is that old.
    func yieldPausedPose() {
        guard var pose = state.withLock(\.lastPose) else { return }
        pose.tracking = .paused
        poses.yield(pose)
    }

    func yieldCaptureFrame(_ image: CVReadOnlyPixelBuffer, intrinsics: simd_float3x3?, capturedAt: Date) {
        guard frames.hasSubscribers else { return }
        let (id, angle, pose) = state.withLock { state in
            state.lastFrameID += 1
            return (state.lastFrameID, state.viewRotationAngle, state.lastPose)
        }
        frames.yield(CameraFrame(
            id: id,
            image: image,
            intrinsics: intrinsics,
            cameraTransform: pose?.transform ?? matrix_identity_float4x4,
            tracking: .paused,
            capturedAt: capturedAt,
            viewRotationAngle: angle,
        ))
    }

    func setViewRotationAngle(_ angle: Double?) {
        state.withLock { $0.viewRotationAngle = angle }
    }

    func session(_: ARSession, didUpdate frame: ARFrame) {
        let camera = frame.camera
        let uptime = ProcessInfo.processInfo.systemUptime
        // ARFrame.timestamp counts seconds of system uptime.
        let capturedAt = Date(timeIntervalSinceNow: frame.timestamp - uptime)
        let transform = camera.transform
        let lens = CameraLens(intrinsics: camera.intrinsics, imageSize: camera.imageResolution)
        let (pose, change, angle, isFirstFrame, frameID) = state.withLock { state in
            let tracking = state.machine.update(camera.trackingState)
            let issue = TrackingStateMachine.issue(camera.trackingState)
            let isChange = state.reported.map { $0 != (tracking, issue) } ?? true
            if isChange {
                state.reported = (tracking, issue)
            }
            let isFirstFrame = !state.hasLoggedFirstFrame
            state.hasLoggedFirstFrame = true
            state.lastFrameID += 1
            let pose = DevicePose(
                position: SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z),
                orientation: simd_quatf(transform),
                tracking: tracking,
                capturedAt: capturedAt,
                lens: lens,
                roomID: tracking == .tracking ? state.roomID : nil,
            )
            state.lastPose = pose
            return (
                pose,
                isChange ? SessionEvent.tracking(tracking, issue) : nil,
                state.viewRotationAngle,
                isFirstFrame,
                state.lastFrameID,
            )
        }
        if isFirstFrame {
            logFirstFrame(frame, age: uptime - frame.timestamp)
        }
        poses.yield(pose)
        if frames.hasSubscribers {
            frames.yield(CameraFrame(
                id: frameID,
                image: CVReadOnlyPixelBuffer(unsafeBuffer: frame.capturedImage),
                intrinsics: camera.intrinsics,
                cameraTransform: transform,
                tracking: pose.tracking,
                capturedAt: capturedAt,
                viewRotationAngle: angle,
                depth: pose.roomID.flatMap { DepthGrid.sample(frame, angle: angle ?? 90, roomID: $0) },
            ))
        }
        if let change {
            eventSink.yield(change)
        }
    }

    func session(_: ARSession, didFailWithError error: any Error) {
        logger.error("Session failed: \(error.localizedDescription)")
        if (error as? ARError)?.code == .cameraUnauthorized {
            eventSink.yield(.cameraDenied)
        } else {
            eventSink.yield(.failed(error.localizedDescription))
        }
    }

    func sessionWasInterrupted(_: ARSession) {
        logger.notice("Session interrupted")
        eventSink.yield(.interrupted)
    }

    func sessionInterruptionEnded(_: ARSession) {
        logger.notice("Session interruption ended; relocalizing to the pre-interruption map")
        eventSink.yield(.interruptionEnded)
    }

    /// Keeps the world frame across interruptions, so poses stay in the room
    /// map frame once ARKit re-matches its in-memory map.
    func sessionShouldAttemptRelocalization(_: ARSession) -> Bool {
        true
    }

    private func logFirstFrame(_ frame: ARFrame, age: TimeInterval) {
        let image = frame.capturedImage
        let format = CVPixelBufferGetPixelFormatType(image)
        let fourCC = String(bytes: withUnsafeBytes(of: format.bigEndian) { Array($0) }, encoding: .ascii) ?? "\(format)"
        logger.info("""
        First frame: \(CVPixelBufferGetWidth(image))x\(CVPixelBufferGetHeight(image)) '\(fourCC)', \
        IOSurface \(CVPixelBufferGetIOSurface(image) != nil), \
        age at delivery \(Int(age * 1000)) ms (timestamp \(frame.timestamp), uptime clock check)
        """)
    }
}
