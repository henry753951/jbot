import CoreML
import CoreVideo
import Foundation
import JBotSpatial
import os

public enum YOLOModelError: Error, LocalizedError {
    case unexpectedInterface(String)

    public var errorDescription: String? {
        switch self {
        case let .unexpectedInterface(detail): String(localized: "The detection model is not usable: \(detail)")
        }
    }
}

/// The YOLO26 Core ML model and everything around one prediction: upright
/// scaling, letterboxing, prediction on the Neural Engine and decoding.
///
/// An actor on its own serial queue, because Core ML's prediction call blocks
/// for the length of the prediction; that should not hold a thread of the
/// shared concurrency pool.
public actor YOLOModel {
    nonisolated let queue = DispatchSerialQueue(label: "JBotPerception.YOLOModel", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    /// The model's file name, e.g. "yolo26n".
    public nonisolated let name: String
    private let model: MLModel
    private let inputName: String
    private let outputName: String
    private let side: Int
    private let classNames: [Int: String]
    private let scaler: FrameScaler
    private var inputPool: CVPixelBufferPool?
    private let logger = Logger(subsystem: "JBotPerception", category: "CoreML")
    private let signposter = OSSignposter(subsystem: "JBotPerception", category: "CoreML")

    /// Loads a compiled model (`.mlmodelc`), preferring the Neural Engine so
    /// the GPU stays free for ARKit and RealityKit. Slow the first time a
    /// model meets a device: Core ML specialises it for the Neural Engine.
    public init(compiledModelAt url: URL) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let started = ContinuousClock.now
        let model = try MLModel(contentsOf: url, configuration: configuration)
        let description = model.modelDescription
        guard let input = description.inputDescriptionsByName.values.first(where: { $0.type == .image }),
              let constraint = input.imageConstraint,
              constraint.pixelsWide == constraint.pixelsHigh
        else { throw YOLOModelError.unexpectedInterface("no square image input") }
        guard description.outputDescriptionsByName.count == 1,
              let output = description.outputDescriptionsByName.keys.first
        else { throw YOLOModelError.unexpectedInterface("expected one output") }
        self.model = model
        name = url.deletingPathExtension().lastPathComponent
        inputName = input.name
        outputName = output
        side = constraint.pixelsWide
        let metadata = description.metadata[.creatorDefinedKey] as? [String: String]
        classNames = YOLOOutput.classNames(fromPythonDict: metadata?["names"] ?? "")
        scaler = try FrameScaler()
        logger.info("""
        Loaded \(url.lastPathComponent) in \(ContinuousClock.now - started): input '\(input.name)' \(constraint.pixelsWide)², \
        output '\(output)', \(self.classNames.count) classes
        """)
    }

    /// Objects in `frame` at or above `threshold`. The frame's buffer is only
    /// read by the first step, the hardware scaler.
    public func detect(_ frame: CameraFrame, threshold: Float) throws -> FrameDetections {
        let interval = signposter.beginInterval("Detect", id: signposter.makeSignpostID(), "frame \(frame.id)")
        defer { signposter.endInterval("Detect", interval) }
        let upright = try scaler.upright(
            frame,
            orientation: frame.imageOrientation ?? .right,
            maxSide: side,
            upscales: true,
        )
        let letterbox = Letterbox(
            contentWidth: CVPixelBufferGetWidth(upright),
            contentHeight: CVPixelBufferGetHeight(upright),
            side: side,
        )
        let input = try makeInput()
        letterbox.compose(upright, into: input)
        let started = ContinuousClock.now
        let output = try model.prediction(from: MLDictionaryFeatureProvider(
            dictionary: [inputName: MLFeatureValue(pixelBuffer: input)],
        ))
        let inferenceTime = ContinuousClock.now - started
        guard let rows = output.featureValue(for: outputName)?.multiArrayValue,
              rows.dataType == .float32, rows.shape.last?.intValue == YOLOOutput.rowLength
        else { throw YOLOModelError.unexpectedInterface("output is not rows of 6 floats") }
        let objects = rows.withUnsafeBufferPointer(ofType: Float.self) { values in
            YOLOOutput.objects(rows: values, threshold: threshold, letterbox: letterbox, classNames: classNames)
        }
        var result = FrameDetections(
            frameID: frame.id,
            capturedAt: frame.capturedAt,
            imageSize: CGSize(width: CVPixelBufferGetWidth(upright), height: CVPixelBufferGetHeight(upright)),
            objects: objects,
            backend: .onDevice,
            model: name,
            inferenceTime: inferenceTime,
        )
        result.depth = frame.depth
        return result
    }

    private func makeInput() throws -> CVPixelBuffer {
        if inputPool == nil {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: side,
                kCVPixelBufferHeightKey: side,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            ]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &inputPool)
        }
        var buffer: CVPixelBuffer?
        let status = inputPool.map { CVPixelBufferPoolCreatePixelBuffer(nil, $0, &buffer) } ?? kCVReturnError
        guard status == kCVReturnSuccess, let buffer else { throw FrameScalerError.cannotCreateBuffer(status) }
        return buffer
    }
}
