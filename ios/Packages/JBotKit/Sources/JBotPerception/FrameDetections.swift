import CoreGraphics
import Foundation
import JBotContracts
import JBotSpatial

public struct DetectedObject: Equatable, Sendable {
    /// Normalized to the upright image, origin top-left, clamped to 0...1.
    public var box: CGRect
    public var classID: Int
    public var label: String
    public var confidence: Float
    /// Stable across frames when the producer tracks objects; zero otherwise.
    public var trackID: UInt64 = 0

    public init(box: CGRect, classID: Int, label: String, confidence: Float) {
        self.box = box
        self.classID = classID
        self.label = label
        self.confidence = confidence
    }
}

/// The detections for one camera frame, from whichever backend ran.
public struct FrameDetections: Sendable {
    public var frameID: UInt64
    public var capturedAt: Date
    /// Size in pixels of the upright image the boxes refer to; its aspect ratio
    /// is what the overlay needs.
    public var imageSize: CGSize
    public var objects: [DetectedObject]
    public var backend: InferenceBackend
    public var model: String
    /// Model execution time, excluding transport.
    public var inferenceTime: Duration
    /// When the result reached the phone.
    public var receivedAt: Date
    var depth: DepthGrid?
    var remoteCaptureTime: UInt64?

    func located(in roomID: UUID, capturedAtUnixNs: UInt64) -> JBDetections? {
        guard let depth, depth.roomID == roomID else { return nil }
        var message = contract(capturedAtUnixNs: remoteCaptureTime ?? capturedAtUnixNs)
        message.roomID = roomID.uuidString
        message.detections = message.detections.compactMap { detection in
            let box = detection.box
            guard let position = depth.position(in: CGRect(
                x: CGFloat(box.x), y: CGFloat(box.y), width: CGFloat(box.width), height: CGFloat(box.height),
            )) else { return nil }
            var located = detection
            located.position = position
            return located
        }
        return message
    }

    public init(
        frameID: UInt64,
        capturedAt: Date,
        imageSize: CGSize,
        objects: [DetectedObject],
        backend: InferenceBackend,
        model: String,
        inferenceTime: Duration,
        receivedAt: Date = .now,
    ) {
        self.frameID = frameID
        self.capturedAt = capturedAt
        self.imageSize = imageSize
        self.objects = objects
        self.backend = backend
        self.model = model
        self.inferenceTime = inferenceTime
        self.receivedAt = receivedAt
    }

    /// From capture to result on the phone.
    public var latency: Duration {
        .seconds(receivedAt.timeIntervalSince(capturedAt))
    }

    /// `capturedAtUnixNs` is `capturedAt` on the hub clock, which this module
    /// does not know.
    public func contract(capturedAtUnixNs: UInt64) -> JBDetections {
        var message = JBDetections()
        message.frameID = frameID
        message.capturedAtUnixNs = capturedAtUnixNs
        message.model = model
        message.backend = backend.contract
        message.inferenceMs = Float(inferenceTime / .milliseconds(1))
        message.detections = objects.map { object in
            var detection = JBDetection()
            detection.box.x = Float(object.box.minX)
            detection.box.y = Float(object.box.minY)
            detection.box.width = Float(object.box.width)
            detection.box.height = Float(object.box.height)
            detection.classID = UInt32(clamping: object.classID)
            detection.label = object.label
            detection.confidence = object.confidence
            detection.trackID = object.trackID
            return detection
        }
        return message
    }

    /// `message` for a frame of `imageSize` pixels, captured at `capturedAt`
    /// on this phone's clock.
    public init(_ message: JBDetections, imageSize: CGSize, capturedAt: Date, receivedAt: Date = .now) {
        self.init(
            frameID: message.frameID,
            capturedAt: capturedAt,
            imageSize: imageSize,
            objects: message.detections.map { detection in
                var object = DetectedObject(
                    box: CGRect(
                        x: CGFloat(detection.box.x),
                        y: CGFloat(detection.box.y),
                        width: CGFloat(detection.box.width),
                        height: CGFloat(detection.box.height),
                    ),
                    classID: Int(detection.classID),
                    label: detection.label,
                    confidence: detection.confidence,
                )
                object.trackID = detection.trackID
                return object
            },
            backend: InferenceBackend(message.backend),
            model: message.model,
            inferenceTime: .microseconds(Int64(message.inferenceMs * 1000)),
            receivedAt: receivedAt,
        )
        remoteCaptureTime = message.capturedAtUnixNs
    }
}

public extension FrameDetections {
    /// Where `object` appears in a view of `viewSize` points that shows the
    /// camera aspect-filled and upright, as `SpatialCameraView` does.
    func viewRect(of object: DetectedObject, in viewSize: CGSize) -> CGRect {
        // The boxes are already upright: no rotation left to undo.
        CameraViewGeometry(viewRotationAngle: 0, sensorSize: imageSize, viewSize: viewSize)
            .viewRect(fromUpright: object.box)
    }
}
