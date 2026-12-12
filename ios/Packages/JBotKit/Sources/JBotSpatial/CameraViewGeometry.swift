import CoreGraphics
import ImageIO

/// How a camera image in the sensor's orientation appears in a view: turned
/// clockwise by the interface rotation until upright, then scaled to fill the
/// view and centred, cropping the overflow. This is what
/// `ARFrame.displayTransform(viewRotationAngle:viewportSize:)` does, and what
/// the frame feed and the detection overlay use, so boxes line up with the
/// picture in every orientation.
///
/// Normalized coordinates run 0...1 with the origin top-left; view
/// coordinates are points.
public struct CameraViewGeometry: Equatable, Sendable {
    public let orientation: CGImagePropertyOrientation
    /// The image's size in pixels, in the sensor's orientation.
    public let sensorSize: CGSize
    public let viewSize: CGSize

    public init(viewRotationAngle: Double, sensorSize: CGSize, viewSize: CGSize) {
        orientation = CameraFrame.orientation(forViewRotationAngle: viewRotationAngle)
        self.sensorSize = sensorSize
        self.viewSize = viewSize
    }

    /// The image's size once upright.
    public var uprightSize: CGSize {
        Self.uprightSize(of: sensorSize, orientation: orientation)
    }

    public static func uprightSize(of sensorSize: CGSize, orientation: CGImagePropertyOrientation) -> CGSize {
        switch orientation {
        case .left, .right, .leftMirrored, .rightMirrored:
            CGSize(width: sensorSize.height, height: sensorSize.width)
        default:
            sensorSize
        }
    }

    public func uprightPoint(fromSensor point: CGPoint) -> CGPoint {
        Self.uprightPoint(fromSensor: point, orientation: orientation)
    }

    public func sensorPoint(fromUpright point: CGPoint) -> CGPoint {
        Self.sensorPoint(fromUpright: point, orientation: orientation)
    }

    /// A normalized point of the sensor image in the image turned upright by `orientation`.
    public static func uprightPoint(fromSensor point: CGPoint, orientation: CGImagePropertyOrientation) -> CGPoint {
        switch orientation {
        case .right: CGPoint(x: 1 - point.y, y: point.x)
        case .down: CGPoint(x: 1 - point.x, y: 1 - point.y)
        case .left: CGPoint(x: point.y, y: 1 - point.x)
        default: point
        }
    }

    public static func sensorPoint(fromUpright point: CGPoint, orientation: CGImagePropertyOrientation) -> CGPoint {
        switch orientation {
        case .right: CGPoint(x: point.y, y: 1 - point.x)
        case .down: CGPoint(x: 1 - point.x, y: 1 - point.y)
        case .left: CGPoint(x: 1 - point.y, y: point.x)
        default: point
        }
    }

    /// The upright image's rectangle in view points; larger than the view
    /// along the axis that is cropped.
    public var imageFrame: CGRect {
        let upright = uprightSize
        guard upright.width > 0, upright.height > 0 else { return .zero }
        let scale = max(viewSize.width / upright.width, viewSize.height / upright.height)
        let size = CGSize(width: upright.width * scale, height: upright.height * scale)
        return CGRect(
            x: (viewSize.width - size.width) / 2,
            y: (viewSize.height - size.height) / 2,
            width: size.width,
            height: size.height,
        )
    }

    public func viewPoint(fromUpright point: CGPoint) -> CGPoint {
        let frame = imageFrame
        return CGPoint(x: frame.minX + point.x * frame.width, y: frame.minY + point.y * frame.height)
    }

    public func uprightPoint(fromView point: CGPoint) -> CGPoint {
        let frame = imageFrame
        guard frame.width > 0, frame.height > 0 else { return .zero }
        return CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
    }

    /// A normalized rectangle of the upright image, in view points.
    public func viewRect(fromUpright rect: CGRect) -> CGRect {
        let frame = imageFrame
        return CGRect(
            x: frame.minX + rect.minX * frame.width,
            y: frame.minY + rect.minY * frame.height,
            width: rect.width * frame.width,
            height: rect.height * frame.height,
        )
    }

    /// Maps normalized view coordinates to normalized sensor coordinates, for
    /// sampling the image in a shader.
    public var viewToSensor: CGAffineTransform {
        func sensor(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            sensorPoint(fromUpright: uprightPoint(fromView: CGPoint(x: x * viewSize.width, y: y * viewSize.height)))
        }
        let origin = sensor(0, 0)
        let alongX = sensor(1, 0)
        let alongY = sensor(0, 1)
        return CGAffineTransform(
            a: alongX.x - origin.x,
            b: alongX.y - origin.y,
            c: alongY.x - origin.x,
            d: alongY.y - origin.y,
            tx: origin.x,
            ty: origin.y,
        )
    }
}
