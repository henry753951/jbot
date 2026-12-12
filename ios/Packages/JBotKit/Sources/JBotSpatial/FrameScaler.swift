import CoreVideo
import ImageIO
import VideoToolbox

public enum FrameScalerError: Error {
    case cannotCreateSession(OSStatus)
    case cannotCreateBuffer(CVReturn)
    case transferFailed(OSStatus)
}

/// Scales a frame's image and turns it upright into a 32BGRA buffer of its
/// own, with VideoToolbox's pixel transfer and rotation sessions (the hardware
/// scaler on devices). Scaling runs first, on the large YCbCr image, so the
/// rotation only touches the small result; the camera's buffer is released as
/// soon as the call returns.
///
/// Not thread-safe: keep one per actor or task.
public final class FrameScaler {
    private let transfer: VTPixelTransferSession
    private let rotation: VTPixelRotationSession
    private var rotationAngle: CFString?
    private var scaledPool: SizedPool?
    private var uprightPool: SizedPool?

    public init() throws {
        var transfer: VTPixelTransferSession?
        var status = VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
        guard status == noErr, let transfer else { throw FrameScalerError.cannotCreateSession(status) }
        var rotation: VTPixelRotationSession?
        status = VTPixelRotationSessionCreate(nil, &rotation)
        guard status == noErr, let rotation else { throw FrameScalerError.cannotCreateSession(status) }
        VTSessionSetProperty(transfer, key: kVTPixelTransferPropertyKey_RealTime, value: kCFBooleanTrue)
        self.transfer = transfer
        self.rotation = rotation
    }

    deinit {
        VTPixelTransferSessionInvalidate(transfer)
        VTPixelRotationSessionInvalidate(rotation)
    }

    /// `frame`'s image turned by `orientation` and scaled so its longer side
    /// is `maxSide` pixels, or less if the image is smaller and `upscales` is
    /// false.
    public func upright(
        _ frame: CameraFrame,
        orientation: CGImagePropertyOrientation,
        maxSide: Int,
        upscales: Bool = false,
    ) throws -> CVPixelBuffer {
        let sensor = frame.imageSize
        let scale = Double(maxSide) / max(sensor.width, sensor.height)
        let size = Self.scaledSize(sensor, scale: upscales ? scale : min(scale, 1))
        let scaled = try buffer(from: &scaledPool, width: size.width, height: size.height)
        let status = frame.image.withUnsafeBuffer { image in
            VTPixelTransferSessionTransferImage(transfer, from: image, to: scaled)
        }
        guard status == noErr else { throw FrameScalerError.transferFailed(status) }
        guard let angle = Self.rotation(for: orientation) else { return scaled }
        let uprightSize = CameraViewGeometry.uprightSize(
            of: CGSize(width: size.width, height: size.height),
            orientation: orientation,
        )
        let upright = try buffer(from: &uprightPool, width: Int(uprightSize.width), height: Int(uprightSize.height))
        if angle != rotationAngle {
            VTSessionSetProperty(rotation, key: kVTPixelRotationPropertyKey_Rotation, value: angle)
            rotationAngle = angle
        }
        let rotated = VTPixelRotationSessionRotateImage(rotation, scaled, upright)
        guard rotated == noErr else { throw FrameScalerError.transferFailed(rotated) }
        return upright
    }

    static func scaledSize(_ size: CGSize, scale: Double) -> (width: Int, height: Int) {
        (max(1, Int((size.width * scale).rounded())), max(1, Int((size.height * scale).rounded())))
    }

    /// The clockwise turn that makes the back camera's image upright.
    private static func rotation(for orientation: CGImagePropertyOrientation) -> CFString? {
        switch orientation {
        case .right: kVTRotation_CW90
        case .down: kVTRotation_180
        case .left: kVTRotation_CCW90
        default: nil
        }
    }

    private func buffer(from pool: inout SizedPool?, width: Int, height: Int) throws -> CVPixelBuffer {
        let current = if let pool, pool.width == width, pool.height == height {
            pool
        } else {
            try SizedPool(width: width, height: height)
        }
        pool = current
        return try current.make()
    }

    private struct SizedPool {
        let width: Int
        let height: Int
        let pool: CVPixelBufferPool

        init(width: Int, height: Int) throws {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            ]
            var pool: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
            guard status == kCVReturnSuccess, let pool else { throw FrameScalerError.cannotCreateBuffer(status) }
            self.width = width
            self.height = height
            self.pool = pool
        }

        func make() throws -> CVPixelBuffer {
            var buffer: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard status == kCVReturnSuccess, let buffer else { throw FrameScalerError.cannotCreateBuffer(status) }
            return buffer
        }
    }
}
