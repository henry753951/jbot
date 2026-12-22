import JBotContracts
import JBotMap
import JBotSpatial
import JBotSync
import Observation
import simd

@MainActor
@Observable
final class HomeModel: RoomMapSource {
    private(set) var pose: DevicePose?
    /// Recent floor positions (x, z), oldest first, in the active map's frame.
    private(set) var trail: [SIMD2<Float>] = []
    /// The active room layout, built once per map; its `plan` is the 2D map.
    private(set) var room: RoomGeometry?
    /// Meshes for the 3D map, kept while the map card collapses or the layout changes.
    let sceneAssets = RoomSceneAssets()

    let spatial: any SpatialSession
    private let trailSpacing: Float = 0.05
    private let trailCapacity = 240

    private let sync: SyncClient
    private var preview: FloorRoute?
    private var roomID: String?
    private var noRoute = false
    private(set) var liveDepth = false
    @ObservationIgnored private var check: UInt64 = 0
    @ObservationIgnored private var expires: ContinuousClock.Instant = .now

    var routeUnavailable: Bool {
        noRoute && sync.state == .connected && spatial.maps.activeLayout?.id == roomID
    }

    var route: FloorRoute? {
        guard let preview, sync.state == .connected, spatial.tracking == .tracking,
              pose?.tracking == .tracking, spatial.maps.activeLayout?.id == roomID else { return nil }
        return preview
    }

    func followRoute() async {
        let renewals = Task {
            for await interest in sync.subscribe(Topics.spatialSurfaceInterest) {
                guard check != 0, interest.activeCheck == check else { continue }
                expires = .now + .seconds(5)
                if !liveDepth { updateRoute(sync.latest(Topics.spatialRoutePreview)) }
            }
        }
        let expiry = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(500))
                if liveDepth, expires <= .now || sync.state != .connected {
                    expires = .now
                    updateRoute(sync.latest(Topics.spatialRoutePreview))
                }
            }
        }
        defer {
            renewals.cancel()
            expiry.cancel()
        }
        for await message in sync.subscribe(Topics.spatialRoutePreview) {
            updateRoute(message)
        }
    }

    private func updateRoute(_ message: JBRoutePreview?) {
        guard var message, let room, let roomID, message.roomID == roomID else {
            noRoute = false
            check = 0
            liveDepth = false
            preview = nil
            return
        }
        if message.depthCheck != check {
            check = message.depthCheck
            // A retained preview needs a matching live renewal after reconnect.
            expires = .now
        }
        liveDepth = check != 0 && expires > .now && sync.state == .connected
        noRoute = message.noRoute
        guard !noRoute else {
            preview = nil
            return
        }
        if !liveDepth, message.path.count <= 512 {
            message.unknownSegments = message.path.dropFirst().indices.map { UInt32($0 - 1) }
        }
        preview = FloorRoute(message, roomID: roomID, bounds: room.plan.bounds, floorHeight: room.floorHeight)
    }

    init(spatial: any SpatialSession, sync: SyncClient) {
        self.sync = sync
        self.spatial = spatial
    }

    func cameraFrames() -> AsyncStream<CameraFrame>? {
        (spatial as? ARKitSpatialSession)?.cameraFrames()
    }

    func followPoses() async {
        for await pose in spatial.poseSource.poses() {
            guard pose.tracking != .relocalizing else {
                // Until the map is found the pose is in a throwaway frame, so
                // drawing it on the map would show a position that is not real.
                if self.pose != nil { self.pose = nil }
                if !trail.isEmpty { trail.removeAll() }
                continue
            }
            if let shown = self.pose, shown.matchesMapPose(pose) { continue }
            self.pose = pose
            let point = SIMD2(pose.position.x, pose.position.z)
            if let last = trail.last, simd_distance(last, point) < trailSpacing { continue }
            trail.append(point)
            if trail.count > trailCapacity {
                trail.removeFirst(trail.count - trailCapacity)
            }
        }
    }

    func followRoomLayout() async {
        let spatial = spatial
        for await layout in Observations({ spatial.maps.activeLayout }) {
            room = layout.map(RoomGeometry.init)
            if layout?.id != roomID {
                // A different map means a different frame; the old trail no longer lines up.
                roomID = layout?.id
                pose = nil
                trail.removeAll()
            }
            updateRoute(sync.latest(Topics.spatialRoutePreview))
        }
    }
}
