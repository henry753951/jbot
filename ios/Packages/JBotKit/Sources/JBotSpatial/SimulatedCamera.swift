import CoreImage
import CoreVideo
import Foundation
import ImageIO
import os
import simd
import Synchronization

/// Camera frames for the simulator, which has no camera: still images shown
/// in turn, as a 1920 × 1440 sensor in the back camera's orientation, so they
/// look upright in any interface orientation and the whole frame pipeline
/// (feed, publishing, inference) runs on them.
final class SimulatedCamera: Sendable {
    let frames = Broadcast<CameraFrame>()
    let depthEnabled = Mutex(false)
    static let sensorSize = CGSize(width: 1920, height: 1440)
    /// An iPhone wide camera at 1920 × 1440, as `SimulatedPoseSource` uses.
    static let intrinsics = simd_float3x3(
        SIMD3(1450, 0, 0),
        SIMD3(0, 1450, 0),
        SIMD3(960, 720, 1),
    )

    private let images: [CGImage]
    private let state = Mutex(State())
    private let logger = Logger(subsystem: "JBotSpatial", category: "SimulatedCamera")

    private struct State {
        var viewRotationAngle: Double?
        var lastFrameID: UInt64 = 0
        /// Sensor buffers per image and orientation, rendered when first needed.
        var rendered: [RenderKey: CVReadOnlyPixelBuffer] = [:]
    }

    private struct RenderKey: Hashable {
        let image: Int
        let angle: Int
    }

    /// Unreadable images are skipped; with none the camera shows nothing.
    init(imageURLs: [URL]) {
        images = imageURLs.compactMap { url in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        if images.count < imageURLs.count {
            logger.error("Only \(self.images.count) of \(imageURLs.count) simulated camera images could be read")
        }
    }

    var viewRotationAngle: Double? {
        get { state.withLock(\.viewRotationAngle) }
        set { state.withLock { $0.viewRotationAngle = newValue } }
    }

    /// Yields frames at `framesPerSecond` while anyone listens, changing image
    /// every `imageDuration`, until cancelled.
    func run(
        pose: @escaping @Sendable () -> DevicePose?,
        framesPerSecond: Double = 30,
        imageDuration: Duration = .seconds(4),
    ) async {
        guard !images.isEmpty else { return }
        let context = CIContext(options: [.cacheIntermediates: false])
        let clock = ContinuousClock()
        let start = clock.now
        let interval = Duration.seconds(1 / framesPerSecond)
        while !Task.isCancelled {
            if frames.hasSubscribers {
                let index = Int((clock.now - start) / imageDuration) % images.count
                if let frame = frame(of: index, pose: pose(), context: context) {
                    frames.yield(frame)
                }
            }
            try? await clock.sleep(for: interval)
        }
    }

    private func frame(of index: Int, pose: DevicePose?, context: CIContext) -> CameraFrame? {
        let angle = viewRotationAngle ?? 90
        let key = RenderKey(image: index, angle: Int((angle / 90).rounded()) & 3)
        let cached = state.withLock { $0.rendered[key] }
        guard let image = cached ?? render(images[index], angle: angle, context: context) else { return nil }
        let id = state.withLock { state in
            state.rendered[key] = image
            state.lastFrameID += 1
            return state.lastFrameID
        }
        return CameraFrame(
            id: id,
            image: image,
            intrinsics: Self.intrinsics,
            cameraTransform: pose?.transform ?? matrix_identity_float4x4,
            tracking: pose?.tracking ?? .noMap,
            capturedAt: .now,
            viewRotationAngle: angle,
            depth: depthEnabled.withLock { $0 } ? pose.flatMap { pose in
                pose.roomID.map { DepthGrid.simulated(angle: angle, transform: pose.transform, roomID: $0) }
            } : nil,
        )
    }

    /// `image` filling the upright view, turned back into the sensor's orientation.
    private func render(_ image: CGImage, angle: Double, context: CIContext) -> CVReadOnlyPixelBuffer? {
        let orientation = CameraFrame.orientation(forViewRotationAngle: angle)
        let upright = CameraViewGeometry.uprightSize(of: Self.sensorSize, orientation: orientation)
        var picture = CIImage(cgImage: image)
        let scale = max(upright.width / picture.extent.width, upright.height / picture.extent.height)
        picture = picture.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        picture = picture.transformed(by: CGAffineTransform(
            translationX: (upright.width - picture.extent.width) / 2 - picture.extent.minX,
            y: (upright.height - picture.extent.height) / 2 - picture.extent.minY,
        ))
        .cropped(to: CGRect(origin: .zero, size: upright))
        // The sensor image is the upright one turned back: `.right` undoes `.left`.
        let sensorOrientation: CGImagePropertyOrientation = switch orientation {
        case .right: .left
        case .left: .right
        default: orientation
        }
        picture = picture.oriented(sensorOrientation)
        picture = picture.transformed(by: CGAffineTransform(
            translationX: -picture.extent.minX,
            y: -picture.extent.minY,
        ))
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(
            nil,
            Int(Self.sensorSize.width),
            Int(Self.sensorSize.height),
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            attributes,
            &buffer,
        )
        guard let buffer else { return nil }
        context.render(picture, to: buffer)
        return CVReadOnlyPixelBuffer(unsafeBuffer: buffer)
    }
}
