import Foundation
import JBotSpatial
import os

/// Lets frames through at most `maxFPS` times a second, by capture time.
struct FrameRateGate {
    let maxFPS: Double
    private var last: Date?

    init(maxFPS: Double) {
        self.maxFPS = maxFPS
    }

    /// A tenth of an interval early still counts, so a 30 Hz camera is not
    /// halved by timestamp jitter at 15 Hz.
    mutating func admits(_ capturedAt: Date) -> Bool {
        let interval = 1 / maxFPS
        if let last, capturedAt.timeIntervalSince(last) < interval * 0.9 {
            return false
        }
        last = capturedAt
        return true
    }
}

/// `maxFPS`, halved while the phone runs hot (`.serious` or worse), for
/// both backends: inference and frame encoding both heat a phone in its mount.
struct ThermalFrameGate {
    private var gate: FrameRateGate
    private var hotGate: FrameRateGate

    init(maxFPS: Double) {
        gate = FrameRateGate(maxFPS: maxFPS)
        hotGate = FrameRateGate(maxFPS: maxFPS / 2)
    }

    mutating func admits(
        _ capturedAt: Date,
        thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState,
    ) -> Bool {
        thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            ? hotGate.admits(capturedAt) : gate.admits(capturedAt)
    }
}

/// Core ML on the phone: one prediction at a time on the newest frame, at
/// `PerceptionOptions.maxFPS`, halved while the phone runs hot.
public struct OnDeviceDetector: Detector {
    private let model: YOLOModel
    private static let logger = Logger(subsystem: "JBotPerception", category: "CoreML")

    public init(model: YOLOModel) {
        self.model = model
    }

    public func detections(
        from frames: AsyncStream<CameraFrame>,
        options: PerceptionOptions,
    ) -> AsyncStream<FrameDetections> {
        let model = model
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let worker = Task.detached(priority: .userInitiated) {
                var gate = ThermalFrameGate(maxFPS: options.maxFPS)
                for await frame in frames {
                    guard gate.admits(frame.capturedAt) else { continue }
                    do {
                        try await continuation.yield(model.detect(frame, threshold: options.confidenceThreshold))
                    } catch {
                        Self.logger.error("Prediction failed: \(error)")
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in worker.cancel() }
        }
    }
}
