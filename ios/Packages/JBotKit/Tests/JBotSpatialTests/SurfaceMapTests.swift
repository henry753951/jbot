import Foundation
@testable import JBotSpatial
import simd
import Testing

struct SurfaceMapTests {
    @Test func `signed coordinates`() {
        #expect(DepthGrid.pack([0, 0, 0, 1]) == 0x8010_0400)
        #expect(DepthGrid.pack([-0.001, -0.001, -0.001, 1]) == 0x7FEF_FBFF)
        #expect(DepthGrid.pack([55, 0, 0, 1]) == nil)
        #expect(DepthGrid.pack([0, .nan, 0, 1]) == nil)
    }

    @Test func `deltas and repair`() throws {
        var map = SurfaceMap()
        let firstUpdate = map.update(cells: [1, 2], roomID: "room", snapshot: false)
        let first = try #require(firstUpdate)
        #expect(first.snapshot)
        #expect(map.update(cells: [1, 2], roomID: "room", snapshot: false) == nil)
        let nextUpdate = map.update(cells: [2, 3], roomID: "room", snapshot: false)
        let next = try #require(nextUpdate)
        #expect(next.added == [3])
        #expect(next.revision == first.revision + 1)
        let repairUpdate = map.update(cells: [3], roomID: "room", snapshot: true)
        let repair = try #require(repairUpdate)
        #expect(repair.sessionID == first.sessionID)
        #expect(Set(repair.added) == [1, 2, 3])
        let expiry = map.update(cells: [1, 5, 6, 7], roomID: "room", snapshot: false, now: .now + .seconds(31))
        #expect(expiry?.snapshot == true)
        #expect(Set(expiry?.added ?? []) == [1, 5, 6, 7])
    }
}

extension SurfaceMapTests {
    @Test func `missing or all-unknown depth withdraws live data once and repairs from recent evidence`() throws {
        var map = SurfaceMap()
        let room = UUID()
        let grid = DepthGrid.simulated(angle: 90, transform: matrix_identity_float4x4, roomID: room)
        let initial = map.update(grid, roomID: room.uuidString, snapshot: false)
        let first = try #require(initial)
        #expect(!first.added.isEmpty)
        let reset = map.update(nil, roomID: room.uuidString, snapshot: false)
        let empty = try #require(reset)
        #expect(empty.snapshot && empty.added.isEmpty)
        #expect(empty.revision == first.revision + 1)
        let blank = DepthGrid(
            roomID: room,
            distances: Array(repeating: 0, count: grid.distances.count),
            sensorSize: grid.sensorSize,
            angle: grid.angle,
            intrinsics: grid.intrinsics,
            transform: grid.transform,
        )
        #expect(map.update(blank, roomID: room.uuidString, snapshot: false) == nil)
        let restored = map.update(cells: [1], roomID: room.uuidString, snapshot: false)
        let repair = try #require(restored)
        #expect(repair.snapshot && repair.revision == empty.revision + 1)
        #expect(Set(repair.added) == Set(first.added).union([1]))
        let missing = map.update(blank, roomID: room.uuidString, snapshot: false)
        #expect(missing?.snapshot == true)
        #expect(missing?.added.isEmpty == true)
    }

    @Test func `room and tracking epoch changes replace the prior session directly`() throws {
        var map = SurfaceMap()
        let start = map.update(cells: [1], roomID: "a", snapshot: false)
        let next = map.update(cells: [2], roomID: "b", snapshot: false)
        let restart = map.update(cells: [3], roomID: "b", snapshot: false, epoch: 1)
        let first = try #require(start)
        let second = try #require(next)
        let third = try #require(restart)
        #expect(first.sessionID != second.sessionID && second.sessionID != third.sessionID)
        #expect(second.revision == 1 && second.snapshot && second.added == [2])
        #expect(third.revision == 1 && third.snapshot && third.added == [3])
    }

    @Test func `a grid cannot be relabelled as another room`() {
        var map = SurfaceMap()
        let grid = DepthGrid.simulated(angle: 90, transform: matrix_identity_float4x4, roomID: UUID())
        #expect(map.update(grid, roomID: UUID().uuidString, snapshot: true) == nil)
    }

    @Test func `a long pause expires only unrefreshed cells despite few ticks`() throws {
        var map = SurfaceMap()
        let start = ContinuousClock.now
        _ = map.update(cells: [1, 2], roomID: "room", snapshot: false, now: start)
        _ = map.update(cells: [2], roomID: "room", snapshot: false, now: start + .seconds(12))
        let update = map.update(cells: [3], roomID: "room", snapshot: false, now: start + .seconds(30))
        let patch = try #require(update)
        #expect(patch.added == [3] && patch.removed == [1])
        let resumed = map.update(cells: [3], roomID: "room", snapshot: true, now: start + .seconds(44))
        #expect(resumed?.added == [3])
    }

    @Test func `capacity eviction never removes refreshed cells or exceeds dashboard budget`() throws {
        var map = SurfaceMap()
        var replica = Set<UInt32>()
        for index in 0 ..< 24 {
            let start = UInt32(index * 800)
            let cells = Set(start ..< start + 800).union([0])
            let update = map.update(cells: cells, roomID: "room", snapshot: false)
            let patch = try #require(update)
            #expect(Set(patch.added).isDisjoint(with: patch.removed))
            replica.subtract(patch.removed)
            replica.formUnion(patch.added)
            #expect(replica.count <= 12000 && replica.isSuperset(of: cells))
        }
        let repair = map.update(cells: [0], roomID: "room", snapshot: true)
        #expect(try Set(#require(repair).added) == replica)
    }

    @Test func `large expiration sends only the smaller replacement`() throws {
        var map = SurfaceMap()
        let now = ContinuousClock.now
        _ = map.update(cells: Set(0 ..< 800), roomID: "room", snapshot: false, now: now)
        let update = map.update(cells: [900], roomID: "room", snapshot: false, now: now + .seconds(31))
        let replacement = try #require(update)
        #expect(replacement.snapshot && replacement.removed.isEmpty && replacement.added == [900])
    }

    @Test func `unchanged scans have sequential two second heartbeats`() {
        var map = SurfaceMap()
        let sent = (1 ... 30).compactMap { _ in map.update(cells: [1, 2], roomID: "room", snapshot: false) }
        #expect(sent.map(\.revision) == [1, 2, 3, 4])
        #expect(sent.dropFirst().allSatisfy { !$0.snapshot && $0.added.isEmpty && $0.removed.isEmpty })
    }
}

extension SurfaceMapTests {
    private func sample(_ depth: Float, x: Float = 0, reversed: Bool = false) -> DepthGrid {
        var pose = matrix_identity_float4x4
        pose.columns.3.x = x
        if reversed {
            pose.columns.0.x = -1
            pose.columns.2.z = -1
        }
        var distances = [Float](repeating: 0, count: DepthGrid.columns * DepthGrid.rows)
        distances[distances.count / 2] = depth
        distances[0] = 1
        return DepthGrid(
            distances: distances,
            sensorSize: CGSize(width: 330, height: 250),
            angle: 90,
            intrinsics: simd_float3x3(columns: ([300, 0, 0], [0, 300, 0], [165, 125, 1])),
            transform: pose,
        )
    }

    @Test func `near memory survives looking away and expires immediately outside the radius when old`() throws {
        var map = SurfaceMap()
        let start = ContinuousClock.now
        let key = try #require(DepthGrid.pack([0, 0, -1, 1]))
        _ = map.update(sample(1), roomID: "", snapshot: false, now: start)
        for i in 1 ... 200 {
            _ = map.update(sample(1, reversed: true), roomID: "", snapshot: false, now: start + .seconds(i))
        }
        let retained = map.update(sample(1, reversed: true), roomID: "", snapshot: true, now: start + .seconds(201))
        #expect(retained?.added.contains(key) == true)
        let moved = map.update(sample(1, x: 4), roomID: "", snapshot: true, now: start + .seconds(202))
        #expect(moved?.added.contains(key) == false)
    }

    @Test func `occlusion and missing samples retain a surface until repeated clear rays remove it`() throws {
        var map = SurfaceMap()
        let key = try #require(DepthGrid.pack([0, 0, -1, 1]))
        _ = map.update(sample(1), roomID: "", snapshot: false)
        for d: Float in [2, 2, 0, 2, 2, 0.5, 0.5, 0.5, 2, 2] {
            let current = map.update(sample(d), roomID: "", snapshot: true)
            #expect(current?.added.contains(key) == true)
        }
        let change = map.update(sample(2), roomID: "", snapshot: false)
        #expect(change?.removed.contains(key) == true)
        let repaired = map.update(sample(2), roomID: "", snapshot: true)
        #expect(repaired?.added.contains(key) == false)
    }

    @Test func `polling the same camera frame cannot confirm clearance`() throws {
        var map = SurfaceMap()
        let key = try #require(DepthGrid.pack([0, 0, -1, 1]))
        _ = map.update(sample(1), roomID: "", snapshot: false)
        var frame = sample(2)
        frame.frameTime = 1
        for _ in 0 ..< 5 { _ = map.update(frame, roomID: "", snapshot: false) }
        frame.frameTime = 2
        let retained = map.update(frame, roomID: "", snapshot: true)
        #expect(retained?.added.contains(key) == true)
        frame.frameTime = 3
        let cleared = map.update(frame, roomID: "", snapshot: false)
        #expect(cleared?.removed.contains(key) == true)
    }
}
