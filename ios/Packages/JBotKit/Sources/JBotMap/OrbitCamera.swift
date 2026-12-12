import CoreGraphics
import Foundation
import simd

/// The perspective a 3D map is drawn with.
public struct MapLens: Equatable, Sendable {
    /// Vertical field of view, in radians.
    public var verticalFieldOfView: Float
    /// View size, in points.
    public var size: CGSize

    public init(verticalFieldOfView: Float = 45 * .pi / 180, size: CGSize) {
        self.verticalFieldOfView = verticalFieldOfView
        self.size = size
    }

    var aspect: Float {
        size.height > 0 ? Float(size.width / size.height) : 1
    }

    /// Distance from the eye to the image plane, in points.
    var focalLength: Float {
        Float(size.height) / 2 / tan(verticalFieldOfView / 2)
    }
}

/// A camera orbiting `target` in the room map frame (right-handed metres, +y up).
/// At `yaw` 0 and `pitch` π/2 it looks straight down with -z up the screen and
/// +x to the right, exactly like the 2D map.
public struct OrbitCamera: Equatable, Sendable {
    public var target: SIMD3<Float>
    /// Radians about +y; 0 faces -z.
    public var yaw: Float
    /// Radians the view looks down from the horizon; π/2 is straight down.
    public var pitch: Float
    /// Metres from `target` to the eye.
    public var distance: Float

    public init(target: SIMD3<Float>, yaw: Float, pitch: Float, distance: Float) {
        self.target = target
        self.yaw = yaw
        self.pitch = pitch
        self.distance = distance
    }

    /// Pitch of the overview a reset returns to.
    public static let overviewPitch: Float = 55 * .pi / 180

    /// Takes camera axes (-z forward, +y up) to the room map frame.
    public var orientation: simd_quatf {
        simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: -pitch, axis: SIMD3(1, 0, 0))
    }

    public var forward: SIMD3<Float> {
        orientation.act(SIMD3(0, 0, -1))
    }

    public var eye: SIMD3<Float> {
        target - forward * distance
    }

    /// Unit (x, z) directions of the screen's right and up on the floor.
    var floorAxes: (right: SIMD2<Float>, up: SIMD2<Float>) {
        (SIMD2(cos(yaw), -sin(yaw)), SIMD2(-sin(yaw), -cos(yaw)))
    }

    /// Where `world` appears in a view drawn with `lens`, in points from the
    /// top-left; nil when it is behind the eye.
    public func project(_ world: SIMD3<Float>, lens: MapLens) -> CGPoint? {
        let local = orientation.inverse.act(world - eye)
        guard local.z < -1e-5 else { return nil }
        let scale = lens.focalLength / -local.z
        return CGPoint(
            x: lens.size.width / 2 + CGFloat(local.x * scale),
            y: lens.size.height / 2 - CGFloat(local.y * scale),
        )
    }

    /// Looks straight down on the floor at `floorHeight` showing exactly what
    /// `viewport` shows, so the 3D map can start where the 2D map is.
    public static func topDown(matching viewport: MapViewport, floorHeight: Float, lens: MapLens) -> OrbitCamera {
        OrbitCamera(
            target: SIMD3(viewport.center.x, floorHeight, viewport.center.y),
            yaw: 0,
            pitch: .pi / 2,
            distance: lens.focalLength / viewport.scale,
        )
    }

    /// Looks at the centre of `extent` from `yaw` and `pitch`, as close as it
    /// can while every corner stays inside the view, `inset` points from its edges.
    public static func fitting(
        _ extent: RoomExtent,
        yaw: Float = 0,
        pitch: Float = overviewPitch,
        lens: MapLens,
        inset: Float = 16,
    ) -> OrbitCamera {
        var camera = OrbitCamera(target: extent.center, yaw: yaw, pitch: pitch, distance: 0)
        let rotation = camera.orientation
        let right = rotation.act(SIMD3(1, 0, 0))
        let up = rotation.act(SIMD3(0, 1, 0))
        let forward = camera.forward
        let halfWidth = max(Float(lens.size.width) / 2 - inset, 1)
        let halfHeight = max(Float(lens.size.height) / 2 - inset, 1)
        // A corner c fits when its depth d - c·forward is at least its
        // sideways offset over the tangent of the half-angle on each axis.
        let tangentX = halfWidth / lens.focalLength
        let tangentY = halfHeight / lens.focalLength
        camera.distance = extent.corners.map { corner in
            let offset = corner - extent.center
            let needed = max(abs(simd_dot(offset, right)) / tangentX, abs(simd_dot(offset, up)) / tangentY)
            return simd_dot(offset, forward) + needed
        }.max() ?? 1
        return camera
    }

    /// Yaw that looks along `heading`, an (x, z) direction on the floor.
    public static func yaw(facing heading: SIMD2<Float>) -> Float {
        atan2(-heading.x, -heading.y)
    }

    /// Turns about the target by a one-finger drag of `translation` points:
    /// sideways turns, down looks more from above.
    public mutating func orbit(by translation: CGSize) {
        let radiansPerPoint: Float = 0.008
        yaw -= Float(translation.width) * radiansPerPoint
        pitch += Float(translation.height) * radiansPerPoint
    }

    /// Slides the target along the floor so the scene follows a two-finger drag
    /// of `translation` points.
    public mutating func pan(by translation: CGSize, lens: MapLens) {
        let metresPerPoint = distance / lens.focalLength
        let axes = floorAxes
        let move = (-axes.right * Float(translation.width) + axes.up * Float(translation.height)) * metresPerPoint
        target += SIMD3(move.x, 0, move.y)
    }

    /// Moves `fraction` of the way to `goal`, turning the short way round.
    public func approaching(_ goal: OrbitCamera, fraction: Float) -> OrbitCamera {
        let turn = remainder(goal.yaw - yaw, 2 * .pi)
        return OrbitCamera(
            target: simd_mix(target, goal.target, SIMD3(repeating: fraction)),
            yaw: yaw + turn * fraction,
            pitch: pitch + (goal.pitch - pitch) * fraction,
            distance: distance + (goal.distance - distance) * fraction,
        )
    }

    /// Whether the two would draw the same picture to within a fraction of a pixel.
    public func isClose(to other: OrbitCamera) -> Bool {
        simd_distance(target, other.target) < 1e-4 * max(distance, 1)
            && abs(remainder(yaw - other.yaw, 2 * .pi)) < 1e-4
            && abs(pitch - other.pitch) < 1e-4
            && abs(distance - other.distance) < 1e-4 * max(distance, 1)
    }

    /// Exponential smoothing: the fraction of the remaining way to cover in
    /// `elapsed` seconds so that motion settles in about `settle` seconds.
    public static func smoothingFraction(elapsed: Double, settle: Double = 0.35) -> Float {
        Float(1 - exp(-elapsed * 4.6 / settle))
    }
}

/// What a 3D map camera may do.
public struct OrbitLimits: Equatable, Sendable {
    public var pitch: ClosedRange<Float> = (12 * .pi / 180) ... (.pi / 2)
    public var distance: ClosedRange<Float>
    /// The eye stays at least `clearance` metres above `floorHeight`.
    public var floorHeight: Float
    public var clearance: Float = 0.25
    /// The target stays inside this (x, z) region.
    public var region: MapBounds

    /// Limits for looking at `extent`, or at the floor around the origin when
    /// there is no room yet.
    public init(extent: RoomExtent?, floorHeight: Float) {
        let lower = extent.map { SIMD2($0.lower.x, $0.lower.z) } ?? SIMD2(repeating: -10)
        let upper = extent.map { SIMD2($0.upper.x, $0.upper.z) } ?? SIMD2(repeating: 10)
        let span = simd_reduce_max(upper - lower)
        region = MapBounds(lower: lower - 1, upper: upper + 1)
        distance = 0.8 ... max(20, span * 3)
        self.floorHeight = floorHeight
    }
}

public extension OrbitCamera {
    /// The nearest camera within `limits`. The pitch is raised, never the
    /// floor lowered, to keep the eye above the floor.
    func clamped(to limits: OrbitLimits) -> OrbitCamera {
        var camera = self
        camera.distance = min(max(distance, limits.distance.lowerBound), limits.distance.upperBound)
        let planar = simd_clamp(SIMD2(target.x, target.z), limits.region.lower, limits.region.upper)
        camera.target = SIMD3(planar.x, target.y, planar.y)
        let rise = (limits.floorHeight + limits.clearance - camera.target.y) / camera.distance
        let lowest = max(limits.pitch.lowerBound, asin(min(max(rise, -1), 1)))
        camera.pitch = min(max(pitch, lowest), limits.pitch.upperBound)
        return camera
    }
}
