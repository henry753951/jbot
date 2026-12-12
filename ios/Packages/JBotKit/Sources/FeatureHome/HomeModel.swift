import JBotMap
import JBotSpatial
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

    init(spatial: any SpatialSession) {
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
                self.pose = nil
                trail.removeAll()
                continue
            }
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
        var mapID: String?
        for await layout in Observations({ spatial.maps.activeLayout }) {
            room = layout.map(RoomGeometry.init)
            if layout?.id != mapID {
                // A different map means a different frame; the old trail no longer lines up.
                mapID = layout?.id
                trail.removeAll()
            }
        }
    }
}
