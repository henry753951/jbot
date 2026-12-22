import Foundation
import JBotSpatial
import simd

public extension DevicePose {
    /// A display-only comparison. Use the last displayed pose as the reference so slow movement accumulates.
    func matchesMapPose(_ next: DevicePose) -> Bool {
        guard tracking == next.tracking,
              simd_distance_squared(position, next.position) < 0.003 * 0.003,
              abs(simd_dot(orientation.vector, next.orientation.vector)) > cos(Float(0.004))
        else { return false }
        switch (lens, next.lens) {
        case (nil, nil): return true
        case let (a?, b?): return a.isClose(to: b)
        default: return false
        }
    }
}

/// The camera's view as a pyramid from its lens along -z, in ARKit camera axes
/// (+x along the sensor's long side, +y up in landscape). With a pose it lands
/// in the room map frame exactly where the camera is, at its true height and
/// with its full orientation.
public struct CameraFrustum: Equatable, Sendable {
    public var lens: CameraLens

    /// For sources that do not report a lens.
    public static let fallbackLens = CameraLens(
        horizontalFieldOfView: 60 * .pi / 180,
        verticalFieldOfView: 46 * .pi / 180,
    )

    public init(lens: CameraLens?) {
        self.lens = lens ?? Self.fallbackLens
    }

    /// The cross-section `depth` metres in front of the lens, in camera axes:
    /// top right, top left, bottom left, bottom right.
    public func section(at depth: Float) -> [SIMD3<Float>] {
        let half = SIMD2(tan(lens.horizontalFieldOfView / 2), tan(lens.verticalFieldOfView / 2)) * depth
        return [
            SIMD3(half.x, half.y, -depth),
            SIMD3(-half.x, half.y, -depth),
            SIMD3(-half.x, -half.y, -depth),
            SIMD3(half.x, -half.y, -depth),
        ]
    }

    /// `section(at:)` placed by `pose` in the room map frame.
    public func section(at depth: Float, pose: DevicePose) -> [SIMD3<Float>] {
        section(at: depth).map { pose.position + pose.orientation.act($0) }
    }

    /// Half the angle the view spans on the floor plane around `pose`'s heading,
    /// in radians: half the horizontal field of view for a level landscape
    /// camera, half the vertical one for a level portrait camera.
    public func planarHalfSpread(pose: DevicePose) -> Float {
        let heading = pose.planarHeading
        let spreads = section(at: 1).compactMap { corner -> Float? in
            let direction = pose.orientation.act(corner)
            let planar = SIMD2(direction.x, direction.z)
            guard simd_length(planar) > 1e-4 else { return nil }
            let cross = heading.x * planar.y - heading.y * planar.x
            return abs(atan2(cross, simd_dot(heading, planar)))
        }
        return min(spreads.max() ?? lens.horizontalFieldOfView / 2, .pi / 2)
    }
}
