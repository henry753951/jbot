/// Produces the device pose. Implementations: `ARKitPoseSource` on devices and
/// `SimulatedPoseSource` in the simulator.
public protocol PoseSource: Sendable {
    /// A new stream of poses for each caller, so several consumers can read the
    /// same source. The stream ends when the consuming task is cancelled.
    func poses() -> AsyncStream<DevicePose>
}
