import CoreGraphics
import Foundation
import JBotContracts
import JBotPerception
import simd
import Testing

struct PerceptionOptionsTests {
    @Test func `no config means off with the service's defaults`() {
        let options = PerceptionOptions(nil)
        #expect(options.backend == .off)
        #expect(options.model == "yolo26n")
        #expect(options.confidenceThreshold == 0.4)
        #expect(options.maxFPS == PerceptionOptions.phoneMaxFPS)
        #expect(options.frameMaxSide == 640)
        #expect(options.frameQuality == 0.7)
    }

    @Test func `separate local rate`() {
        var config = JBPerceptionConfig()
        config.backend = .onDevice
        config.maxFps = 10
        #expect(PerceptionOptions(config).maxFPS == 20)
        config.onDeviceMaxFps = 45
        #expect(PerceptionOptions(config).maxFPS == 30)
        config.backend = .remote
        #expect(PerceptionOptions(config).maxFPS == 10)
    }

    @Test func `the phone caps the frame rate`() {
        var config = JBPerceptionConfig()
        config.maxFps = 30
        #expect(PerceptionOptions(config).maxFPS == PerceptionOptions.phoneMaxFPS)
        config.maxFps = 5
        #expect(PerceptionOptions(config).maxFPS == 5)
    }

    @Test func `values out of range fall back to defaults`() {
        var config = JBPerceptionConfig()
        config.backend = .UNRECOGNIZED(9)
        config.confidenceThreshold = 1.5
        config.frameQuality = -1
        let options = PerceptionOptions(config)
        #expect(options.backend == .off)
        #expect(options.confidenceThreshold == 0.4)
        #expect(options.frameQuality == 0.7)
    }

    @Test func `selecting a backend keeps the rest of the config`() {
        var current = JBPerceptionConfig()
        current.backend = .remote
        current.model = "yolo26s"
        current.maxFps = 6
        let selected = PerceptionOptions.config(current, selecting: .onDevice)
        #expect(selected.backend == .onDevice)
        #expect(selected.model == "yolo26s")
        #expect(selected.maxFps == 6)
        let fresh = PerceptionOptions.config(nil, selecting: .remote)
        #expect(fresh.backend == .remote)
        #expect(fresh.frameMaxSide == 640)
    }

    @Test func `detections survive the trip through the contract`() {
        var object = DetectedObject(
            box: CGRect(x: 0.25, y: 0.5, width: 0.25, height: 0.125),
            classID: 5,
            label: "bus",
            confidence: 0.75,
        )
        object.trackID = 3
        let detections = FrameDetections(
            frameID: 42,
            capturedAt: .now,
            imageSize: CGSize(width: 480, height: 640),
            objects: [object],
            backend: .onDevice,
            model: "yolo26n",
            inferenceTime: .milliseconds(12),
        )
        let message = detections.contract(capturedAtUnixNs: 7)
        #expect(message.frameID == 42 && message.capturedAtUnixNs == 7 && message.backend == .onDevice)
        #expect(message.inferenceMs == 12)
        let back = FrameDetections(message, imageSize: detections.imageSize, capturedAt: detections.capturedAt)
        #expect(back.objects == [object])
        #expect(back.backend == .onDevice)
    }

    @Test func `boxes land on the picture as the camera view shows it`() {
        let detections = FrameDetections(
            frameID: 1,
            capturedAt: .now,
            imageSize: CGSize(width: 480, height: 640),
            objects: [],
            backend: .remote,
            model: "yolo26n",
            inferenceTime: .zero,
        )
        let object = DetectedObject(
            box: CGRect(x: 0, y: 0.5, width: 1, height: 0.5),
            classID: 0,
            label: "person",
            confidence: 1,
        )
        // 480 × 640 filling 390 × 844 is 633 × 844, centred: 121.5 pt cropped each side.
        let rect = detections.viewRect(of: object, in: CGSize(width: 390, height: 844))
        #expect(abs(rect.minX + 121.5) < 1e-9)
        #expect(abs(rect.width - 633) < 1e-9)
        #expect(abs(rect.minY - 422) < 1e-9 && abs(rect.height - 422) < 1e-9)
    }

    @Test func `intrinsics follow the image upright and scaled`() {
        let sensor = simd_float3x3(SIMD3(1450, 0, 0), SIMD3(0, 1460, 0), SIMD3(950, 700, 1))
        let portrait = FrameEncoder.uprightIntrinsics(
            sensor,
            sensorSize: CGSize(width: 1920, height: 1440),
            orientation: .right,
            outputSize: CGSize(width: 480, height: 640),
        )
        #expect(abs(portrait.fx - 1460 / 3) < 1e-3)
        #expect(abs(portrait.fy - 1450 / 3) < 1e-3)
        #expect(abs(portrait.cx - (1440 - 700) / 3) < 1e-3)
        #expect(abs(portrait.cy - 950 / 3) < 1e-3)
        let landscape = FrameEncoder.uprightIntrinsics(
            sensor,
            sensorSize: CGSize(width: 1920, height: 1440),
            orientation: .up,
            outputSize: CGSize(width: 640, height: 480),
        )
        #expect(abs(landscape.fx - 1450 / 3) < 1e-3)
        #expect(abs(landscape.cx - 950 / 3) < 1e-3)
        #expect(abs(landscape.cy - 700 / 3) < 1e-3)
    }
}
