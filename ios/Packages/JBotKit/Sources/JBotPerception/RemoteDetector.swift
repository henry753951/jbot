import CoreGraphics
import Foundation
import JBotContracts
import JBotSpatial
import JBotSync
import os
import Synchronization

/// The inference service: publishes frames on `camera/frame` as the config
/// shapes them, one encode in flight on the newest frame, at half rate while
/// the phone runs hot, and follows
/// `perception/detections` for the frames this phone published.
public struct RemoteDetector: Detector {
    private let sync: SyncClient
    private let format: ImageFormat
    private static let logger = Logger(subsystem: "JBotPerception", category: "Frames")

    public init(sync: SyncClient, format: ImageFormat) {
        self.sync = sync
        self.format = format
    }

    public func detections(
        from frames: AsyncStream<CameraFrame>,
        options: PerceptionOptions,
    ) -> AsyncStream<FrameDetections> {
        let sync = sync
        let format = format
        let published = PublishedFrames()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let publisher = Task.detached(priority: .userInitiated) {
                await Self.publish(frames, options: options, format: format, to: sync, recording: published)
            }
            let follower = Task { @MainActor in
                for await message in sync.subscribe(Topics.perceptionDetections) where message.backend == .remote {
                    guard let frame = published.frame(message.frameID, capturedAtUnixNs: message.capturedAtUnixNs)
                    else { continue }
                    var result = FrameDetections(message, imageSize: frame.size, capturedAt: frame.capturedAt)
                    result.depth = frame.depth
                    continuation.yield(result)
                }
            }
            continuation.onTermination = { _ in
                publisher.cancel()
                follower.cancel()
            }
        }
    }

    private static func publish(
        _ frames: AsyncStream<CameraFrame>,
        options: PerceptionOptions,
        format: ImageFormat,
        to sync: SyncClient,
        recording published: PublishedFrames,
    ) async {
        let encoder: FrameEncoder
        do {
            encoder = try FrameEncoder()
        } catch {
            logger.error("Frame publishing unavailable: \(error)")
            return
        }
        var gate = ThermalFrameGate(maxFPS: options.maxFPS)
        for await frame in frames {
            guard gate.admits(frame.capturedAt) else { continue }
            do {
                var message = try await encoder.encode(
                    frame,
                    maxSide: options.frameMaxSide,
                    quality: options.frameQuality,
                    format: format,
                )
                let size = CGSize(width: Int(message.width), height: Int(message.height))
                await MainActor.run {
                    guard sync.state == .connected else { return }
                    message.capturedAtUnixNs = sync.clock.hubTime(at: frame.capturedAt)
                    published.record(message.frameID, capturedAtUnixNs: message.capturedAtUnixNs, PublishedFrame(
                        capturedAt: frame.capturedAt,
                        size: size,
                        depth: frame.depth,
                    ))
                    sync.publish(Topics.cameraFrame, message)
                }
            } catch {
                logger.error("Encoding frame \(frame.id) failed: \(error)")
            }
        }
    }
}

struct PublishedFrame: Sendable {
    let capturedAt: Date
    let size: CGSize
    var depth: DepthGrid?
}

/// The frames published lately, to match the service's results to them;
/// another phone's frames may carry the same ids.
final class PublishedFrames: Sendable {
    private static let capacity = 64
    private struct Key: Hashable {
        let frameID: UInt64
        let capturedAtUnixNs: UInt64
    }

    private let frames = Mutex<[(Key, PublishedFrame)]>([])

    func record(_ frameID: UInt64, capturedAtUnixNs: UInt64, _ frame: PublishedFrame) {
        frames.withLock { frames in
            frames.append((Key(frameID: frameID, capturedAtUnixNs: capturedAtUnixNs), frame))
            if frames.count > Self.capacity {
                frames.removeFirst(frames.count - Self.capacity)
            }
        }
    }

    func frame(_ frameID: UInt64, capturedAtUnixNs: UInt64) -> PublishedFrame? {
        let key = Key(frameID: frameID, capturedAtUnixNs: capturedAtUnixNs)
        return frames.withLock { frames in frames.last { $0.0 == key }?.1 }
    }
}
