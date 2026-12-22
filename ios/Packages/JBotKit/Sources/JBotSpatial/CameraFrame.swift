import CoreVideo
import Foundation
import ImageIO
import simd

/// A camera image with the camera state it was captured in, copied out of an
/// `ARFrame` or a capture sample buffer so those are released at once. The
/// same type comes from tracking mode, camera mode and the simulator.
///
/// `image` still references a buffer from the camera's capture pool, which is
/// small: hold at most one frame and drop it as soon as it has been processed
/// (copy or scale it into a buffer of your own first), or the camera starts
/// dropping frames and tracking degrades.
public struct CameraFrame: Sendable {
    /// Increases by one per captured frame for the life of the session, across
    /// camera modes; results refer back to it.
    public let id: UInt64
    /// Full-range YCbCr 4:2:0 bi-planar (`420f`), in the sensor's landscape
    /// orientation.
    public let image: CVReadOnlyPixelBuffer
    /// Pinhole intrinsics in pixels of `image`; nil when the capture path does
    /// not report them.
    public let intrinsics: simd_float3x3?
    /// Camera to world, in the session's world frame: the room map frame while
    /// `tracking` is `.tracking`. Camera axes: +x along the sensor's long side,
    /// +y up in landscape, looking along -z.
    public let cameraTransform: simd_float4x4
    public let tracking: TrackingState
    public let capturedAt: Date
    /// Copied from the very same tracked capture, never a later session sample.
    public let depth: DepthGrid?
    /// The interface's rotation in degrees as `ARSession.viewRotationAngle`
    /// reports it (0 landscape right, 90 portrait); nil while no camera view
    /// has been on screen.
    public let viewRotationAngle: Double?

    public init(
        id: UInt64,
        image: CVReadOnlyPixelBuffer,
        intrinsics: simd_float3x3?,
        cameraTransform: simd_float4x4,
        tracking: TrackingState,
        capturedAt: Date,
        viewRotationAngle: Double?,
        depth: DepthGrid? = nil,
    ) {
        self.depth = tracking == .tracking ? depth : nil
        self.id = id
        self.image = image
        self.intrinsics = intrinsics
        self.cameraTransform = cameraTransform
        self.tracking = tracking
        self.capturedAt = capturedAt
        self.viewRotationAngle = viewRotationAngle
    }

    /// The orientation that shows `image` upright in the interface, for Vision
    /// and Core ML.
    public var imageOrientation: CGImagePropertyOrientation? {
        viewRotationAngle.map(Self.orientation(forViewRotationAngle:))
    }

    /// `image`'s size in pixels, in the sensor's orientation.
    public var imageSize: CGSize {
        image.withUnsafeBuffer { CGSize(width: CVPixelBufferGetWidth($0), height: CVPixelBufferGetHeight($0)) }
    }

    /// The orientation from the table in `docs/research/ios-spatial-imaging-apis.md`
    /// (4.2): the back camera's image rotated clockwise by `angle` is upright.
    public static func orientation(forViewRotationAngle angle: Double) -> CGImagePropertyOrientation {
        switch Int((angle / 90).rounded()) & 3 {
        case 1: .right
        case 2: .down
        case 3: .left
        default: .up
        }
    }
}
