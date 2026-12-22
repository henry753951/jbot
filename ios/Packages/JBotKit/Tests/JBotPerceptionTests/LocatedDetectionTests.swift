import Foundation
import JBotContracts
@testable import JBotPerception
@testable import JBotSpatial
import simd
import Testing

struct LocatedDetectionTests {
    let room = UUID()

    @Test func `only a tracked pose identifies a room`() {
        var pose = DevicePose(
            position: .zero,
            orientation: simd_quatf(angle: 0, axis: [0, 1, 0]),
            tracking: .tracking,
            capturedAt: .now,
            roomID: room,
        )
        #expect(pose.contract(capturedAtUnixNs: 1).roomID == room.uuidString)
        for state in [TrackingState.noMap, .relocalizing, .limited, .paused] {
            pose.tracking = state
            #expect(pose.contract(capturedAtUnixNs: 1).roomID.isEmpty)
        }
    }

    @Test func `upright box unprojects in the capture frame and rejects insufficient depth`() throws {
        var transform = matrix_identity_float4x4
        transform.columns.3 = [1, 2, 3, 1]
        let grid = DepthGrid(
            roomID: room, distances: Array(repeating: 2, count: DepthGrid.columns * DepthGrid.rows),
            sensorSize: CGSize(width: 640, height: 480), angle: 90,
            intrinsics: simd_float3x3([400, 0, 0], [0, 400, 0], [320, 240, 1]), transform: transform,
        )
        let position = try #require(grid.position(in: CGRect(x: 0.15, y: 0.65, width: 0.2, height: 0.2)))
        #expect(simd_distance(position.simd, SIMD3(1.8, 1.4, 1)) < 1e-5)
        #expect(grid.position(in: CGRect(x: 0.49, y: 0.49, width: 0.02, height: 0.02)) == nil)
    }

    @Test func `late duplicate and burst results cannot refresh locations`() {
        let now = ContinuousClock.now
        let capture = Date.now
        var result = FrameDetections(
            frameID: 10,
            capturedAt: capture,
            imageSize: SimulatedCamera.sensorSize,
            objects: [],
            backend: .remote,
            model: "test",
            inferenceTime: .zero,
        )
        result.depth = .simulated(angle: 0, transform: matrix_identity_float4x4, roomID: room)
        var publisher = LocationPublisher()
        func next(_ milliseconds: Int) -> JBDetections? {
            publisher.next(
                result,
                in: room,
                capturedAtUnixNs: 123,
                now: now + .milliseconds(milliseconds),
                date: capture.addingTimeInterval(Double(milliseconds) / 1000),
            )
        }
        #expect(next(0) != nil)
        #expect(next(340) == nil)
        result.frameID = 11
        #expect(next(300) == nil)
        #expect(next(350) != nil)
        result.frameID = 12
        #expect(next(1100) == nil)
    }

    @Test func `both backends require matching depth and remote results retain their exact frame timestamp`() throws {
        let object = DetectedObject(
            box: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2),
            classID: 1,
            label: "test",
            confidence: 1,
        )
        var local = FrameDetections(
            frameID: 5,
            capturedAt: .now,
            imageSize: SimulatedCamera.sensorSize,
            objects: [object],
            backend: .onDevice,
            model: "test",
            inferenceTime: .zero,
        )
        #expect(local.located(in: room, capturedAtUnixNs: 10) == nil)
        local.depth = .simulated(angle: 0, transform: matrix_identity_float4x4, roomID: room)
        #expect(local.located(in: UUID(), capturedAtUnixNs: 10) == nil)
        let located = try #require(local.located(in: room, capturedAtUnixNs: 10))
        #expect(located.roomID == room.uuidString)
        #expect(located.detections.first?.position.z == -1.1)
        var message = local.contract(capturedAtUnixNs: 10)
        #expect(message.detections.first?.hasPosition == false)
        message.backend = .remote
        let published = PublishedFrames()
        published.record(
            5,
            capturedAtUnixNs: 10,
            PublishedFrame(capturedAt: local.capturedAt, size: local.imageSize, depth: local.depth),
        )
        #expect(published.frame(5, capturedAtUnixNs: 11) == nil)
        #expect(published.frame(6, capturedAtUnixNs: 10) == nil)
        let frame = try #require(published.frame(5, capturedAtUnixNs: 10))
        var remote = FrameDetections(message, imageSize: frame.size, capturedAt: frame.capturedAt)
        remote.depth = frame.depth
        let result = try #require(remote.located(in: room, capturedAtUnixNs: 11))
        #expect(result.capturedAtUnixNs == 10)
        #expect(result.detections == located.detections)
    }
}
