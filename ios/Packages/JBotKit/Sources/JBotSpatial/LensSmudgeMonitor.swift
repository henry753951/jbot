import Foundation
import os
import Vision

/// Checks a camera frame for a smudged lens now and then with Vision's
/// `DetectLensSmudgeRequest`, which works on ARKit and capture frames alike.
enum LensSmudgeMonitor {
    private static let interval = Duration.seconds(30)
    /// Vision's confidence that the lens is smudged.
    private static let threshold: Float = 0.8
    private static let logger = Logger(subsystem: "JBotSpatial", category: "LensSmudge")

    /// Reports each check until cancelled. Stops for good when Vision cannot
    /// run the request on this device.
    static func run(
        frames: @escaping @MainActor () -> AsyncStream<CameraFrame>,
        report: @escaping @MainActor (Bool) -> Void,
    ) async {
        let scaler: FrameScaler
        do {
            scaler = try FrameScaler()
        } catch {
            logger.error("Lens check unavailable: \(error)")
            return
        }
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: interval)
                guard let frame = await firstFrame(of: frames()) else { continue }
                let image = try scaler.upright(frame, orientation: frame.imageOrientation ?? .right, maxSide: 512)
                let observation = try await DetectLensSmudgeRequest().perform(on: image)
                logger.debug("Lens smudge confidence \(observation.confidence)")
                await report(observation.confidence >= threshold)
            } catch is CancellationError {
                return
            } catch {
                logger.notice("Lens check failed, not trying again: \(error.localizedDescription)")
                return
            }
        }
    }

    private static func firstFrame(of frames: AsyncStream<CameraFrame>) async -> CameraFrame? {
        for await frame in frames {
            return frame
        }
        return nil
    }
}
