import Foundation
import JBotContracts
import simd

public enum TrackingState: Sendable, Equatable {
    /// No saved room map is loaded.
    case noMap
    /// A map is loaded but the device has not matched its surroundings to it yet.
    case relocalizing
    case tracking
    /// Tracking degraded by fast motion, low light or few features.
    case limited
    /// Camera mode owns the camera, so ARKit is not running; the pose is the
    /// last one tracked and goes stale. Relocalizes when tracking resumes.
    case paused

    /// The contract has no paused state; `limited` is the closest, and every
    /// consumer that needs a trustworthy pose already requires `tracking`.
    public var contract: JBTrackingState {
        switch self {
        case .noMap: .noMap
        case .relocalizing: .relocalizing
        case .tracking: .tracking
        case .limited, .paused: .limited
        }
    }
}

/// The camera's field of view, in radians, along its own axes: x along the
/// sensor's long side, y along its short side.
public struct CameraLens: Sendable, Equatable {
    public var horizontalFieldOfView: Float
    public var verticalFieldOfView: Float

    public init(horizontalFieldOfView: Float, verticalFieldOfView: Float) {
        self.horizontalFieldOfView = horizontalFieldOfView
        self.verticalFieldOfView = verticalFieldOfView
    }

    /// From pinhole `intrinsics` in pixels of an image `imageSize` pixels large,
    /// as `ARCamera` reports them.
    public init(intrinsics: simd_float3x3, imageSize: CGSize) {
        horizontalFieldOfView = 2 * atan(Float(imageSize.width) / 2 / intrinsics[0][0])
        verticalFieldOfView = 2 * atan(Float(imageSize.height) / 2 / intrinsics[1][1])
    }

    /// Whether the two differ by less than `tolerance` radians on both axes;
    /// focus changes move ARKit's intrinsics by a hair every frame.
    public func isClose(to other: CameraLens, tolerance: Float = 0.002) -> Bool {
        abs(horizontalFieldOfView - other.horizontalFieldOfView) < tolerance
            && abs(verticalFieldOfView - other.verticalFieldOfView) < tolerance
    }
}

/// Device pose in the room map frame: right-handed metres, +Y up, gravity aligned.
/// `orientation` takes ARKit camera axes (+x along the sensor's long side, +y
/// up in landscape, looking along -z) to the room frame.
public struct DevicePose: Sendable, Equatable {
    public var position: SIMD3<Float>
    public var orientation: simd_quatf
    public var tracking: TrackingState
    public var capturedAt: Date
    /// Nil when the source does not know it.
    public var lens: CameraLens?
    public var roomID: UUID?

    public init(
        position: SIMD3<Float>,
        orientation: simd_quatf,
        tracking: TrackingState,
        capturedAt: Date,
        lens: CameraLens? = nil,
        roomID: UUID? = nil,
    ) {
        self.position = position
        self.orientation = orientation
        self.tracking = tracking
        self.capturedAt = capturedAt
        self.lens = lens
        self.roomID = roomID
    }

    /// Camera to room, as `ARCamera.transform` reports it.
    public var transform: simd_float4x4 {
        var transform = simd_float4x4(orientation)
        transform.columns.3 = SIMD4(position, 1)
        return transform
    }

    /// Unit vector on the floor plane, as (x, z), that the camera faces.
    public var planarHeading: SIMD2<Float> {
        let forward = orientation.act(SIMD3<Float>(0, 0, -1))
        let planar = SIMD2(forward.x, forward.z)
        let length = simd_length(planar)
        return length > 1e-4 ? planar / length : SIMD2(0, -1)
    }

    /// `capturedAtUnixNs` is `capturedAt` converted to the hub's time base, which
    /// this module does not know.
    public func contract(capturedAtUnixNs: UInt64) -> JBPhonePose {
        var position = JBVector3()
        position.x = self.position.x
        position.y = self.position.y
        position.z = self.position.z
        var orientation = JBQuaternion()
        orientation.x = self.orientation.imag.x
        orientation.y = self.orientation.imag.y
        orientation.z = self.orientation.imag.z
        orientation.w = self.orientation.real
        var pose = JBPose()
        pose.position = position
        pose.orientation = orientation
        var phonePose = JBPhonePose()
        phonePose.pose = pose
        phonePose.tracking = tracking.contract
        if tracking == .tracking, let roomID { phonePose.roomID = roomID.uuidString }
        phonePose.capturedAtUnixNs = capturedAtUnixNs
        return phonePose
    }
}
