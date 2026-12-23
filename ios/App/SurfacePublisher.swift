import JBotContracts
import JBotSpatial
import JBotSync

@MainActor
final class SurfacePublisher {
    private var expires: ContinuousClock.Instant = .now
    private var snapshot = false
    private var offersDepth = false

    func run(from spatial: any SpatialSession, to sync: SyncClient) async {
        let interest = Task {
            for await request in sync.subscribe(Topics.spatialSurfaceInterest) {
                // The phone may be out of reach on the robot, so a viewer asking for the surface
                // turns depth on, once: switching it off here sticks while that viewer stays.
                if expires <= .now { offersDepth = true }
                if offersDepth, spatial.supportsDepth, spatial.tracking == .tracking {
                    offersDepth = false
                    spatial.depthEnabled = true
                }
                snapshot = snapshot || request.needsSnapshot || expires <= .now
                expires = .now + .seconds(6)
            }
        }
        defer { interest.cancel() }
        let surface = SurfaceWorker()
        while !Task.isCancelled {
            let grid = spatial.sampleDepth()
            if grid != nil || spatial.depth.grid != nil { spatial.depth.grid = grid }
            let now = ContinuousClock.now
            if sync.state != .connected { expires = now }
            let subscribed = expires > now
            let roomID = spatial.maps.activeLayout?.id ?? ""
            let epoch = spatial.depth.epoch
            let tracking = spatial.depthEnabled && spatial.state == .running &&
                spatial.camera.mode == .tracking && !spatial.camera.isSwitchingMode &&
                (roomID.isEmpty ? spatial.tracking == .noMap : spatial.tracking == .tracking)
            let request = subscribed && snapshot
            snapshot = false
            if let update = await surface.sample(
                   grid,
                   tracking: tracking,
                   roomID: roomID,
                   epoch: epoch,
                   snapshot: request,
               ),
               subscribed, expires > .now, sync.state == .connected,
               epoch == spatial.depth.epoch, roomID == (spatial.maps.activeLayout?.id ?? "")
            {
                sync.publish(Topics.spatialSurfaceUpdate, update)
            } else if request { snapshot = true }
            try? await Task.sleep(for: .milliseconds(spatial.depthEnabled ? 200 : 500))
        }
    }
}

private actor SurfaceWorker {
    private var map = SurfaceMap()

    func sample(_ grid: DepthGrid?, tracking: Bool, roomID: String, epoch: Int, snapshot: Bool) -> JBSurfaceUpdate? {
        let update = map.update(tracking ? grid : nil, roomID: roomID, snapshot: snapshot, epoch: epoch)
        if !tracking { map = SurfaceMap() }
        return update
    }
}
