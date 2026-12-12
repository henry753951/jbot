import JBotContracts
import JBotSpatial
import JBotSync

/// Streams the device pose to `spatial/phone_pose` while the hub is connected.
enum PosePublisher {
    /// About 30 Hz: enough samples for the robot's calibration fits at half the
    /// ARKit frame rate. Slightly under 1/30 s so a 30 Hz source is not halved by jitter.
    static let minimumInterval = Duration.milliseconds(30)

    @MainActor
    static func run(from source: any PoseSource, to sync: SyncClient) async {
        let clock = ContinuousClock()
        var lastSent: ContinuousClock.Instant?
        for await pose in source.poses() {
            guard sync.state == .connected else { continue }
            let now = clock.now
            if let lastSent, now - lastSent < minimumInterval { continue }
            lastSent = now
            sync.publish(
                Topics.spatialPhonePose,
                pose.contract(capturedAtUnixNs: sync.clock.hubTime(at: pose.capturedAt)),
            )
        }
    }
}
