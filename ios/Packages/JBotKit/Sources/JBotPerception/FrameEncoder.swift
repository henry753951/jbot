import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import JBotContracts
import JBotSpatial
import os
import simd
import UniformTypeIdentifiers
import VideoToolbox

/// Image format of published frames. `perception/config` has no field for
/// it, so it is the phone's choice.
public enum ImageFormat: String, Sendable, CaseIterable {
    case jpeg
    /// About half the bytes of JPEG at the same quality, on the hardware HEVC
    /// encoder; falls back to JPEG where ImageIO cannot write HEIC (the simulator).
    case heic
}

/// Turns camera frames into `camera/frame` messages: upright, scaled to the
/// configured size on the hardware scaler (`FrameScaler`), then encoded with
/// ImageIO, which uses the hardware JPEG and HEVC encoders on devices. ImageIO
/// rather than a `VTCompressionSession` because every frame must decode on its
/// own: the service may drop any of them.
///
/// An actor on its own queue, since encoding blocks for a few milliseconds.
public actor FrameEncoder {
    nonisolated let queue = DispatchSerialQueue(label: "JBotPerception.FrameEncoder", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    private let scaler: FrameScaler
    private let canWriteHEIC: Bool
    private var stats = EncodeStats()
    private let logger = Logger(subsystem: "JBotPerception", category: "Frames")
    private let signposter = OSSignposter(subsystem: "JBotPerception", category: "Frames")

    public init() throws {
        scaler = try FrameScaler()
        let types = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        canWriteHEIC = types.contains(UTType.heic.identifier)
    }

    /// `frame` as a message, all but `captured_at_unix_ns`, which needs the
    /// hub clock. The frame's buffer is only read by the first step.
    public func encode(
        _ frame: CameraFrame,
        maxSide: Int,
        quality: Double,
        format: ImageFormat,
    ) throws -> JBCameraFrame {
        let signpostID = signposter.makeSignpostID()
        let interval = signposter.beginInterval("Encode", id: signpostID, "frame \(frame.id)")
        let started = ContinuousClock.now
        let orientation = frame.imageOrientation ?? .right
        let upright = try scaler.upright(frame, orientation: orientation, maxSide: maxSide)
        let width = CVPixelBufferGetWidth(upright)
        let height = CVPixelBufferGetHeight(upright)
        let encoding: JBImageEncoding = format == .heic && canWriteHEIC ? .heic : .jpeg
        let data = try Self.encode(upright, as: encoding, quality: quality)
        let elapsed = ContinuousClock.now - started
        signposter.endInterval("Encode", interval, "\(data.count) bytes, \(width)x\(height)")

        var message = JBCameraFrame()
        message.frameID = frame.id
        message.width = UInt32(width)
        message.height = UInt32(height)
        message.encoding = encoding
        message.data = data
        if let intrinsics = frame.intrinsics {
            message.intrinsics = Self.uprightIntrinsics(
                intrinsics,
                sensorSize: frame.imageSize,
                orientation: orientation,
                outputSize: CGSize(width: width, height: height),
            )
        }
        if frame.tracking == .tracking {
            message.cameraPose = Self.pose(frame.cameraTransform)
        }
        if let summary = stats.add(duration: elapsed, bytes: data.count) {
            logger.info("""
            Frames \(width)x\(height) \(encoding == .heic ? "HEIC" : "JPEG") q\(quality, format: .fixed(precision: 2)): \
            \(summary)
            """)
        }
        return message
    }

    /// Pinhole intrinsics of the sensor image after turning it by `orientation`
    /// and scaling it to `outputSize`.
    public static func uprightIntrinsics(
        _ intrinsics: simd_float3x3,
        sensorSize: CGSize,
        orientation: CGImagePropertyOrientation,
        outputSize: CGSize,
    ) -> JBCameraIntrinsics {
        let fx = intrinsics[0][0], fy = intrinsics[1][1]
        let cx = intrinsics[2][0], cy = intrinsics[2][1]
        let width = Float(sensorSize.width), height = Float(sensorSize.height)
        var upright = JBCameraIntrinsics()
        switch orientation {
        case .right:
            (upright.fx, upright.fy, upright.cx, upright.cy) = (fy, fx, height - cy, cx)
        case .left:
            (upright.fx, upright.fy, upright.cx, upright.cy) = (fy, fx, cy, width - cx)
        case .down:
            (upright.fx, upright.fy, upright.cx, upright.cy) = (fx, fy, width - cx, height - cy)
        default:
            (upright.fx, upright.fy, upright.cx, upright.cy) = (fx, fy, cx, cy)
        }
        let uprightSize = CameraViewGeometry.uprightSize(of: sensorSize, orientation: orientation)
        let scaleX = Float(outputSize.width / uprightSize.width)
        let scaleY = Float(outputSize.height / uprightSize.height)
        upright.fx *= scaleX
        upright.cx *= scaleX
        upright.fy *= scaleY
        upright.cy *= scaleY
        return upright
    }

    private static func pose(_ transform: simd_float4x4) -> JBPose {
        let rotation = simd_quatf(transform)
        var pose = JBPose()
        pose.position.x = transform.columns.3.x
        pose.position.y = transform.columns.3.y
        pose.position.z = transform.columns.3.z
        pose.orientation.x = rotation.imag.x
        pose.orientation.y = rotation.imag.y
        pose.orientation.z = rotation.imag.z
        pose.orientation.w = rotation.real
        return pose
    }

    private static func encode(_ image: CVPixelBuffer, as encoding: JBImageEncoding, quality: Double) throws -> Data {
        var cgImage: CGImage?
        let status = VTCreateCGImageFromCVPixelBuffer(image, options: nil, imageOut: &cgImage)
        guard status == noErr, let cgImage else { throw FrameScalerError.transferFailed(status) }
        let data = NSMutableData()
        let type = encoding == .heic ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw FrameEncoderError.cannotEncode
        }
        CGImageDestinationAddImage(
            destination,
            cgImage,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary,
        )
        guard CGImageDestinationFinalize(destination) else { throw FrameEncoderError.cannotEncode }
        return data as Data
    }
}

public enum FrameEncoderError: Error {
    case cannotEncode
}

/// Encode time and size over a window of frames, for the log.
private struct EncodeStats {
    private static let window = 60
    private var durations: [Duration] = []
    private var bytes: [Int] = []

    /// A summary once a window is full.
    mutating func add(duration: Duration, bytes count: Int) -> String? {
        durations.append(duration)
        bytes.append(count)
        guard durations.count == Self.window else { return nil }
        defer {
            durations.removeAll(keepingCapacity: true)
            bytes.removeAll(keepingCapacity: true)
        }
        let sorted = durations.sorted()
        let milliseconds = { (duration: Duration) in String(format: "%.1f", duration / .milliseconds(1)) }
        return """
        encode median \(milliseconds(sorted[sorted.count / 2])) ms (max \(milliseconds(sorted[sorted.count - 1])) ms), \
        \(bytes.reduce(0, +) / bytes.count / 1024) KB per frame over \(Self.window) frames
        """
    }
}
