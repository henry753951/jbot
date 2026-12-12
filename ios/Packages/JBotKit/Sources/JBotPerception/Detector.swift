import JBotSpatial

/// Detections from camera frames. `OnDeviceDetector` runs Core ML on the
/// phone; `RemoteDetector` publishes the frames and follows what the inference
/// service sends back. Either way the results arrive as one stream, so
/// consumers do not care where inference ran.
public protocol Detector: Sendable {
    /// Results for frames read from `frames` as `options` shapes them, until
    /// the consuming task is cancelled. Frames are never queued: while one is
    /// being processed, newer ones replace each other.
    func detections(from frames: AsyncStream<CameraFrame>, options: PerceptionOptions) -> AsyncStream<FrameDetections>
}
