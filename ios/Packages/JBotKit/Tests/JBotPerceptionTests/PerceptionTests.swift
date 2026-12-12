import CoreML
import Foundation
import JBotPerception
import JBotSpatial
import JBotSync
import Observation
import Testing

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct PerceptionTests {
    private static let ios = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    let spatial: SimulatedSpatialSession

    init() {
        let directory = URL.temporaryDirectory.appending(path: "PerceptionTests-\(UUID())")
        let defaults = UserDefaults(suiteName: "PerceptionTests-\(UUID())")!
        spatial = SimulatedSpatialSession(
            maps: RoomMapLibrary(store: RoomMapStore(directory: directory), defaults: defaults),
            cameraImages: [Self.ios.appending(path: "Resources/SimulatorFrames/bus.jpg")],
        )
    }

    @Test func `a model that fails to load leaves the on-device backend unavailable`() async {
        let perception = Perception(
            sync: SyncClient(clientName: "test-phone"),
            spatial: spatial,
            modelURL: URL.temporaryDirectory.appending(path: "missing-\(UUID()).mlmodelc"),
        )
        let running = Task { await perception.run() }
        #expect(perception.onDeviceUnavailableReason == nil)

        perception.select(.onDevice)
        await waitUntil { perception.onDeviceUnavailableReason != nil }
        #expect(!perception.isLoadingModel)
        #expect(perception.latest == nil)
        running.cancel()
    }

    @Test func `turning detection off drops results still in flight`() async throws {
        let compiled = try await MLModel
            .compileModel(at: Self.ios.appending(path: "Resources/Models/yolo26n.mlpackage"))
        let perception = Perception(sync: SyncClient(clientName: "test-phone"), spatial: spatial, modelURL: compiled)
        await spatial.start()
        let running = Task { await perception.run() }

        perception.select(.onDevice)
        await waitUntil { perception.stats != nil }
        perception.select(.off)

        // Long enough for any prediction that was running to finish.
        try await Task.sleep(for: .seconds(1))
        #expect(perception.latest == nil)
        #expect(perception.stats == nil)
        running.cancel()
    }
}

@MainActor
private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
    for await satisfied in Observations(condition) where satisfied {
        return
    }
}
