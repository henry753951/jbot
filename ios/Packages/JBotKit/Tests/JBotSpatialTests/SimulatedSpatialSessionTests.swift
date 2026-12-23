import Foundation
@testable import JBotSpatial
import Observation
import simd
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SimulatedSpatialSessionTests {
    private static let busPicture = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/SimulatorFrames/bus.jpg")

    let session: SimulatedSpatialSession

    init() {
        let directory = URL.temporaryDirectory.appending(path: "SimulatedSpatialSessionTests-\(UUID())")
        let defaults = UserDefaults(suiteName: "SimulatedSpatialSessionTests-\(UUID())")!
        session = SimulatedSpatialSession(
            maps: RoomMapLibrary(store: RoomMapStore(directory: directory), defaults: defaults),
            cameraImages: [Self.busPicture],
        )
    }

    @Test func `sensor roll keeps the floor below the horizon when the preview rotates`() async throws {
        for angle in [0.0, 90, 180, 270] {
            session.viewRotationAngle = angle
            var poses = session.poseSource.poses().makeAsyncIterator()
            let sample = await poses.next()
            let pose = try #require(sample)
            let upright = pose.orientation * simd_quatf(angle: Float(angle) * .pi / 180, axis: [0, 0, 1])
            #expect(upright.act([0, 1, 0]).y > 0.93)
        }
    }

    @Test func `scanning is unavailable while the camera is switching mode`() async {
        let camera = session.camera
        let switching = Task { await camera.setMode(.camera) }
        await waitUntil { camera.isSwitchingMode }
        #expect(session.scanUnavailableReason != nil)
        await switching.value

        await camera.setMode(.tracking)
        #expect(session.scanUnavailableReason == nil)
    }

    @Test func `a switch asked for while another runs is ignored`() async {
        let camera = session.camera
        let switching = Task { await camera.setMode(.camera) }
        await waitUntil { camera.isSwitchingMode }
        await camera.setMode(.tracking)
        await switching.value
        #expect(camera.mode == .camera)
        #expect(session.tracking == .paused)

        await camera.setMode(.tracking)
        #expect(camera.mode == .tracking)
        #expect(session.tracking == .noMap)
    }

    @Test func `a slow frame consumer gets the newest frame, not a backlog`() async throws {
        await session.start()
        var frames = session.cameraFrames().makeAsyncIterator()
        let first = try #require(await frames.next())

        // About 15 frames arrive at 30 fps while this consumer is busy.
        try await Task.sleep(for: .milliseconds(500))
        let next = try #require(await frames.next())

        #expect(next.id > first.id + 5)
        #expect(Date.now.timeIntervalSince(next.capturedAt) < 0.2)
    }

    @Test func `a room scan holds camera frames back and the same stream resumes after it`() async throws {
        await session.start()
        let stream = session.cameraFrames()
        var frames = stream.makeAsyncIterator()
        _ = try #require(await frames.next())

        let scan = session.makeScan()
        scan.start()
        let paused = Date.now
        // One frame may have been under way when the scan began.
        try await Task.sleep(for: .milliseconds(500))
        scan.cancel()
        let resumed = Date.now

        var next = try #require(await frames.next())
        if next.capturedAt < resumed {
            #expect(next.capturedAt.timeIntervalSince(paused) < 0.1)
            next = try #require(await frames.next())
        }
        #expect(next.capturedAt >= resumed)
    }
}

@MainActor
private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
    for await satisfied in Observations(condition) where satisfied {
        return
    }
}
