import Foundation
import JBotContracts
import simd

/// Room-space occupancy. Looking away ages evidence without clearing nearby obstacles.
public struct SurfaceMap {
    private var session = UUID().uuidString
    private var revision: UInt32 = 0
    private var roomID: String?
    private var epoch = 0
    private struct Observation {
        let time: ContinuousClock.Instant
        var clearCount = 0
    }

    private var seen: [UInt32: Observation] = [:]
    private var frameTime: TimeInterval?
    private var tick = 0
    private var live = false

    public init() {}

    public mutating func update(
        _ grid: DepthGrid?, roomID: String, snapshot: Bool,
        epoch: Int = 0, now: ContinuousClock.Instant = .now,
    ) -> JBSurfaceUpdate? {
        let matches = (grid?.roomID?.uuidString ?? "") == roomID
        let cells = matches ? grid?.cells() ?? [] : []
        return update(cells: cells, roomID: roomID, snapshot: snapshot, epoch: epoch, now: now, grid: grid)
    }

    mutating func update(
        cells: Set<UInt32>, roomID: String, snapshot: Bool,
        epoch: Int = 0, now: ContinuousClock.Instant = .now, grid: DepthGrid? = nil,
    ) -> JBSurfaceUpdate? {
        let wasLive = live
        if self.roomID != roomID || self.epoch != epoch {
            if self.roomID != nil { self = SurfaceMap() }
            self.roomID = roomID
            self.epoch = epoch
        }
        if let time = grid?.frameTime, time == frameTime, !cells.isEmpty { return nil }
        frameTime = grid?.frameTime
        var message = JBSurfaceUpdate()
        if cells.isEmpty || cells.count > 12000 {
            // Immediately withdraw the remote scan, once. A missed depth frame
            // must neither renew its freshness nor erase same-room obstacles.
            guard wasLive else { return nil }
            live = false
            message.snapshot = true
        } else {
            tick += 1
            let replacing = snapshot || !live || revision == .max
            let camera = grid?.transform.columns.3
            let view = grid?.transform.inverse
            var distant = [UInt32]()
            var nearby = [UInt32]()
            let crowded = seen.count + cells.count > 12000
            var cleared = [UInt32]()
            var contradicted = [UInt32]()
            var reset = [UInt32]()
            for (key, observation) in seen where !cells.contains(key) {
                let point = DepthGrid.center(key)
                let near = camera.map {
                    simd_length_squared(SIMD2(point.x - $0.x, point.z - $0.z)) <= 9
                } ?? false
                if !near, now - observation.time >= .seconds(30) {
                    cleared.append(key)
                    continue
                }
                if let grid, let view, grid.seesBeyond(view * point) {
                    if observation.clearCount >= 2 {
                        cleared.append(key)
                        continue
                    }
                    contradicted.append(key)
                } else if observation.clearCount > 0 {
                    reset.append(key)
                }
                if crowded {
                    if near { nearby.append(key) } else { distant.append(key) }
                }
            }
            for key in contradicted { seen[key]?.clearCount += 1 }
            for key in reset { seen[key]?.clearCount = 0 }
            for cell in cells {
                if seen.updateValue(Observation(time: now), forKey: cell) == nil, !replacing {
                    message.added.append(cell)
                }
            }
            // Keep the wire budget even in a dense room. Evict far observations first.
            var excess = seen.count - cleared.count - 12000
            for group in [distant, nearby] where excess > 0 {
                let count = min(excess, group.count)
                guard count > 0 else { continue }
                let batches = Dictionary(grouping: group) { seen[$0]?.time ?? now }
                var remaining = count
                for time in batches.keys.sorted() {
                    guard let batch = batches[time] else { continue }
                    cleared += batch.prefix(remaining)
                    remaining -= min(remaining, batch.count)
                    if remaining == 0 { break }
                }
                excess -= count
            }
            for key in cleared { seen.removeValue(forKey: key) }
            if !replacing { message.removed = cleared }
            // After a pause a short replacement can cost less than listing every expired key.
            if replacing || message.added.count + message.removed.count > seen.count {
                message.snapshot = true
                message.removed = []
                message.added = Array(seen.keys)
            } else if message.added.isEmpty, message.removed.isEmpty, !tick.isMultiple(of: 10) {
                return nil
            }
            live = true
        }
        if revision == .max {
            session = UUID().uuidString
            revision = 0
        }
        revision += 1
        message.sessionID = session
        message.roomID = roomID
        message.revision = revision
        return message
    }
}
