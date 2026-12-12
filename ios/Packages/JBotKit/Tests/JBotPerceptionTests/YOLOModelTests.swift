import CoreImage
import CoreML
import CoreVideo
import Foundation
import ImageIO
import JBotPerception
import JBotSpatial
import simd
import Testing

/// Runs the bundled model on Ultralytics' bus picture, read from the
/// repository next to this file.
struct YOLOModelTests {
    private static let ios = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    @Test func `the model finds the bus and the people in the sample picture`() async throws {
        let compiled = try await MLModel
            .compileModel(at: Self.ios.appending(path: "Resources/Models/yolo26n.mlpackage"))
        let model = try YOLOModel(compiledModelAt: compiled)
        let frame = try Self.frame(Self.ios.appending(path: "Resources/SimulatorFrames/bus.jpg"))

        let detections = try await model.detect(frame, threshold: 0.4)

        #expect(detections.backend == .onDevice)
        #expect(detections.frameID == frame.id)
        #expect(detections.imageSize == CGSize(width: 480, height: 640))
        let labels = detections.objects.map(\.label)
        #expect(labels.filter { $0 == "person" }.count >= 3)
        let bus = try #require(detections.objects.first { $0.label == "bus" })
        // The bus spans the picture's width, in its upper middle.
        #expect(bus.box.width > 0.8)
        #expect(bus.box.midY > 0.3 && bus.box.midY < 0.6)
    }

    /// The picture as a camera frame, already upright.
    private static func frame(_ url: URL) throws -> CameraFrame {
        let image = try #require(CIImage(contentsOf: url))
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil,
            Int(image.extent.width),
            Int(image.extent.height),
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary,
            &buffer,
        )
        let pixels = try #require(buffer)
        CIContext().render(image, to: pixels)
        return CameraFrame(
            id: 7,
            image: CVReadOnlyPixelBuffer(unsafeBuffer: pixels),
            intrinsics: nil,
            cameraTransform: matrix_identity_float4x4,
            tracking: .noMap,
            capturedAt: .now,
            viewRotationAngle: 0,
        )
    }
}
