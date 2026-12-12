import CoreGraphics
import Foundation
import simd

/// Moves along a figure-eight on the floor, facing the direction of travel
/// while bobbing, tilting and rolling a little, so the app and the full camera
/// pose can be seen in the simulator and on devices without a room map.
public struct SimulatedPoseSource: PoseSource {
    public let tracking: TrackingState
    public let period: Duration
    public let sampleRate: Double

    /// Half extents of the figure-eight along x and z, in metres.
    private let extent = SIMD2<Float>(1.6, 1.0)
    /// Height swings between 0.15 and 0.35 m; pitch and roll by these many radians.
    private let height: (base: Float, swing: Float) = (0.25, 0.1)
    private let pitchSwing: Float = 14 * .pi / 180
    private let rollSwing: Float = 10 * .pi / 180
    /// An iPhone wide camera at 1920 × 1440.
    private let lens = CameraLens(
        intrinsics: simd_float3x3(diagonal: SIMD3(1450, 1450, 1)),
        imageSize: CGSize(width: 1920, height: 1440),
    )
    private let startInstant = ContinuousClock.now
    private let startDate = Date.now

    public init(tracking: TrackingState, period: Duration = .seconds(24), sampleRate: Double = 30) {
        precondition(period > .zero && sampleRate > 0)
        self.tracking = tracking
        self.period = period
        self.sampleRate = sampleRate
    }

    /// The pose `elapsed` after the source was created.
    public func pose(at elapsed: Duration) -> DevicePose {
        let phase = Float((elapsed / period).truncatingRemainder(dividingBy: 1)) * 2 * .pi
        // Lemniscate of Gerono: x = a sin t, z = b sin t cos t = (b / 2) sin 2t.
        let position = SIMD3(
            extent.x * sin(phase),
            height.base + height.swing * sin(3 * phase),
            extent.y * sin(2 * phase),
        )
        let tangent = SIMD2(extent.x * cos(phase), 2 * extent.y * cos(2 * phase))
        // Rotating -Z about +Y by `yaw` gives (-sin yaw, -cos yaw), which must equal the tangent.
        let yaw = atan2(-tangent.x, -tangent.y)
        // Pitch about the camera's x and roll about its z leave the heading on the floor unchanged.
        let orientation = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
            * simd_quatf(angle: pitchSwing * sin(2 * phase), axis: SIMD3(1, 0, 0))
            * simd_quatf(angle: rollSwing * cos(phase), axis: SIMD3(0, 0, 1))
        return DevicePose(
            position: position,
            orientation: orientation,
            tracking: tracking,
            capturedAt: startDate.addingTimeInterval(elapsed / .seconds(1)),
            lens: lens,
        )
    }

    public func poses() -> AsyncStream<DevicePose> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let producer = Task {
                let clock = ContinuousClock()
                let interval = Duration.seconds(1 / sampleRate)
                var deadline = clock.now
                while !Task.isCancelled {
                    continuation.yield(pose(at: clock.now - startInstant))
                    deadline = max(deadline.advanced(by: interval), clock.now)
                    do {
                        try await clock.sleep(until: deadline, tolerance: interval / 4)
                    } catch {
                        break
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in producer.cancel() }
        }
    }
}
