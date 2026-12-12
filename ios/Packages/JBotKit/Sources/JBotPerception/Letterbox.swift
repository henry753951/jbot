import CoreGraphics
import CoreVideo

/// How an upright image sits in the square model input: scaled to fit,
/// centred, padded with grey, as Ultralytics' `LetterBox` does at training
/// time. Maps the model's boxes back to the image.
public struct Letterbox: Equatable, Sendable {
    /// Side of the square model input, in pixels.
    public let side: Int
    /// The scaled image inside the input, in input pixels.
    public let content: CGRect

    /// Ultralytics pads with this grey (114 of 255) on every channel.
    static let padding: UInt8 = 114

    /// `contentWidth` × `contentHeight` is the image already scaled to fit
    /// `side`, as `FrameScaler` delivered it.
    public init(contentWidth: Int, contentHeight: Int, side: Int) {
        self.side = side
        // Ultralytics: top = round(dh - 0.1), left = round(dw - 0.1).
        let left = (Double(side - contentWidth) / 2 - 0.1).rounded()
        let top = (Double(side - contentHeight) / 2 - 0.1).rounded()
        content = CGRect(x: max(left, 0), y: max(top, 0), width: Double(contentWidth), height: Double(contentHeight))
    }

    /// A box with corners in input pixels, normalized to the image and clamped to it.
    public func imageBox(x1: Float, y1: Float, x2: Float, y2: Float) -> CGRect {
        func normalized(_ value: Float, _ origin: CGFloat, _ length: CGFloat) -> CGFloat {
            min(max((CGFloat(value) - origin) / length, 0), 1)
        }
        let minX = normalized(x1, content.minX, content.width)
        let minY = normalized(y1, content.minY, content.height)
        let maxX = normalized(x2, content.minX, content.width)
        let maxY = normalized(y2, content.minY, content.height)
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 0), height: max(maxY - minY, 0))
    }

    /// Copies `image` (32BGRA, `content.size` pixels) into `input` (32BGRA,
    /// `side` × `side`) at `content`, padding the rest.
    func compose(_ image: CVPixelBuffer, into input: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        CVPixelBufferLockBaseAddress(input, [])
        defer {
            CVPixelBufferUnlockBaseAddress(input, [])
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
        }
        guard let source = CVPixelBufferGetBaseAddress(image),
              let target = CVPixelBufferGetBaseAddress(input)
        else { return }
        let sourceStride = CVPixelBufferGetBytesPerRow(image)
        let targetStride = CVPixelBufferGetBytesPerRow(input)
        let rows = min(Int(content.height), CVPixelBufferGetHeight(image))
        let rowBytes = min(Int(content.width), CVPixelBufferGetWidth(image)) * 4
        memset(target, Int32(Self.padding), targetStride * CVPixelBufferGetHeight(input))
        let offset = Int(content.minY) * targetStride + Int(content.minX) * 4
        for row in 0 ..< rows {
            memcpy(target + offset + row * targetStride, source + row * sourceStride, rowBytes)
        }
    }
}
