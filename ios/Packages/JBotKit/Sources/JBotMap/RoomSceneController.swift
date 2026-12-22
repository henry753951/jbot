import Foundation
import JBotSpatial
import RealityKit
import SwiftUI

/// What the 3D map shows. Read once per rendered frame while the map is on
/// screen, so reads must be cheap; nothing is read while it is hidden.
@MainActor
public protocol RoomMapSource: AnyObject {
    var pose: DevicePose? { get }
    /// Recent floor positions (x, z), oldest first.
    var trail: [SIMD2<Float>] { get }
    var route: FloorRoute? { get }
    var room: RoomGeometry? { get }
    /// The live camera, newest frame only, for the picture on the camera
    /// glyph; nil where there is no camera. Called only while the picture
    /// shows, and the stream is dropped as soon as it stops showing.
    func cameraFrames() -> AsyncStream<CameraFrame>?
}

public enum MapFollow: Sendable {
    case off
    /// Keeps the camera's floor point centred.
    case centred
    /// Keeps it centred and looks the way the camera faces.
    case heading
}

/// A 3D map's camera, kept by whoever owns the map so that hiding and showing
/// it, or switching between 2D and 3D, comes back to the same view.
public struct MapCamera: Equatable, Sendable {
    public var follow = MapFollow.off
    var orbit: OrbitCamera?
    /// The room `orbit` frames; a different room is framed afresh.
    var roomID: UUID?

    public init() {}
}

/// Owns one 3D view's entities and camera. Room meshes come from
/// `RoomSceneAssets`. Per pose the camera glyph, its drop line and floor point
/// move by transform only; the trail is a small mesh rebuilt only when it grows.
/// Lines (outlines, trail, glyph edges, drop line) keep about the same width
/// on screen at any zoom: their meshes are rebuilt when the zoom moves past a
/// step of `lineScaleStep`.
@MainActor
final class RoomSceneController {
    private struct Parts {
        let root: Entity
        let camera: PerspectiveCamera
        var room: Entity
        let edges: ModelEntity
        /// Placed at the camera's pose.
        let device: Entity
        /// Scaled for legibility about the lens.
        let glyph: Entity
        let glyphEdges: ModelEntity
        let picture: ModelEntity
        let dropLine: ModelEntity
        /// The camera's point on the floor.
        let ground: Entity
        let route: Entity
        let trail: ModelEntity
    }

    var onFirstFrame: (() -> Void)?
    private var hasRendered = false
    private var parts: Parts?
    private var subscription: EventSubscription?
    private var source: (any RoomMapSource)?
    private var assets: RoomSceneAssets?
    private var lens = MapLens(size: .zero)
    private var palette: ScenePalette?
    private var reducesMotion = false
    private var saved = MapCamera()
    private var onFollowChange: (MapFollow) -> Void = { _ in }
    private(set) var follow = MapFollow.off
    private var showsCameraView = true
    private var cameraPicture: CameraPicture?
    private var pictureFeed: Task<Void, Never>?
    private var showsLivePicture = false

    private var isFramed = false
    private var shownRoomID: UUID?
    private var shownPose: DevicePose?
    private var shownLens: CameraLens?
    private var shownRoute: FloorRoute?
    private var shownTrail: [SIMD2<Float>] = []
    private var shownCamera: OrbitCamera?
    /// Metres per point at the orbit target, in `lineScaleStep` steps.
    private var lineScale: Float = 0.01
    /// The glyph's scale when the lines were last drawn.
    private var glyphScale: Float = 1
    private var floorHeight: Float = 0
    private var limits = OrbitLimits(extent: nil, floorHeight: 0)
    private var current: OrbitCamera?
    private var goal: OrbitCamera?
    private let sortGroup = ModelSortGroup()

    /// Line widths on screen, in points.
    static let edgePoints: Float = 1
    static let trailPoints: Float = 2.5
    static let glyphEdgePoints: Float = 1
    /// Relative zoom change that rebuilds the line meshes.
    static let lineScaleStep: Float = 1.2
    /// Pictures per second on the glyph; the camera runs far faster.
    static let pictureInterval = Duration.milliseconds(66)

    func makeScene(in content: inout RealityViewCameraContent) {
        let root = Entity()
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = lens.verticalFieldOfView * 180 / .pi
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.near = 0.05
        camera.camera.far = 200
        let device = Entity()
        let glyph = Entity()
        let picture = ModelEntity()
        let glyphEdges = ModelEntity()
        let edges = ModelEntity()
        let dropLine = ModelEntity()
        let ground = Entity()
        let route = Entity()
        let trail = ModelEntity()
        sort(picture, .picture)
        sort(dropLine, .ground)
        sort(trail, .trail)
        glyph.addChild(picture)
        glyph.addChild(glyphEdges)
        device.addChild(glyph)
        let room = Entity()
        for child in [camera, Self.makeLight(), room, edges, route, trail, ground, dropLine, device] {
            root.addChild(child)
        }
        for entity in [device, ground, dropLine] {
            entity.isEnabled = false
        }
        parts = Parts(
            root: root,
            camera: camera,
            room: room,
            edges: edges,
            device: device,
            glyph: glyph,
            glyphEdges: glyphEdges,
            picture: picture,
            dropLine: dropLine,
            ground: ground,
            route: route,
            trail: trail,
        )
        content.add(root)
        content.renderingEffects.motionBlur = .disabled
        content.renderingEffects.depthOfField = .disabled
        content.renderingEffects.cameraGrain = .disabled
        content.renderingEffects.dynamicRange = .standard
        content.renderingEffects.antialiasing = .multisample4X
        subscription = content
            .subscribe(to: SceneEvents.Update.self, on: nil, componentType: nil) { [weak self] event in
                self?.tick(elapsed: event.deltaTime)
            }
    }

    /// A soft key light from above and behind the default view, so faces of
    /// walls and furniture shade apart; the environment light fills the rest.
    private static func makeLight() -> Entity {
        let light = DirectionalLight()
        light.light.intensity = 1200
        light.look(at: .zero, from: SIMD3(-2, 6, 3), relativeTo: nil)
        return light
    }

    func configure(
        source: any RoomMapSource,
        assets: RoomSceneAssets,
        lens: MapLens,
        palette: ScenePalette,
        reducesMotion: Bool,
        showsCameraView: Bool,
        camera: MapCamera,
        onFollowChange: @escaping (MapFollow) -> Void,
    ) {
        self.source = source
        self.assets = assets
        if self.lens != lens {
            let refit = isFramed && follow == .off && goal == overview()
            self.lens = lens
            shownCamera = nil
            if refit, lens.size.width > 0, lens.size.height > 0 { goal = overview() }
        }
        self.reducesMotion = reducesMotion
        self.onFollowChange = onFollowChange
        if !isFramed {
            saved = camera
        }
        follow = camera.follow
        if palette != self.palette {
            self.palette = palette
            if isFramed { restyle() }
        }
        if showsCameraView != self.showsCameraView {
            self.showsCameraView = showsCameraView
            parts?.glyph.isEnabled = showsCameraView
        }
        feedPicture(showsCameraView && shownPose != nil)
    }

    /// Stops reading camera frames; call when the view leaves the screen.
    func stop() {
        feedPicture(false)
    }

    /// Reads camera frames into the glyph's picture while `isOn`, at most
    /// `pictureInterval` apart; frames in between are dropped at once.
    private func feedPicture(_ isOn: Bool) {
        guard isOn else {
            guard let feed = pictureFeed else { return }
            feed.cancel()
            pictureFeed = nil
            showsLivePicture = false
            stylePicture()
            return
        }
        guard pictureFeed == nil, let frames = source?.cameraFrames() else { return }
        if cameraPicture == nil {
            cameraPicture = CameraPicture()
        }
        pictureFeed = Task { [weak self] in
            let clock = ContinuousClock()
            var next = clock.now
            for await frame in frames {
                guard clock.now >= next else { continue }
                next = clock.now + Self.pictureInterval
                guard !Task.isCancelled, let self else { return }
                cameraPicture?.show(frame)
                if !showsLivePicture {
                    showsLivePicture = true
                    stylePicture()
                }
            }
        }
    }

    private func stylePicture() {
        guard let parts, let palette else { return }
        let material = showsLivePicture ? cameraPicture.map { palette.picture($0.resource) } : nil
        parts.picture.model?.materials = [material ?? palette.picturePlaceholder]
    }

    /// The camera to keep for the next time this map appears.
    func memory(keeping camera: MapCamera) -> MapCamera {
        guard isFramed else { return camera }
        var memory = camera
        memory.follow = follow
        memory.orbit = goal
        memory.roomID = shownRoomID
        return memory
    }

    private func tick(elapsed: Double) {
        guard let source, lens.size.width > 0, lens.size.height > 0 else { return }
        let room = source.room
        if !isFramed || room?.id != shownRoomID {
            show(room, entering: !isFramed)
        }
        let pose = source.pose
        placeCamera(at: pose)
        drawTrail(source.trail)
        drawRoute(source.route)
        followMarker(pose)
        moveCamera(elapsed: elapsed)
        if hasRendered, let ready = onFirstFrame {
            onFirstFrame = nil
            ready()
        }
        hasRendered = shownCamera != nil
    }

    private func show(_ room: RoomGeometry?, entering: Bool) {
        shownRoomID = room?.id
        floorHeight = room?.floorHeight ?? 0
        limits = OrbitLimits(extent: room?.extent, floorHeight: floorHeight)
        placeCamera(at: nil)
        restyle()
        let overview = overview()
        if entering, let orbit = saved.orbit, saved.roomID == room?.id {
            goal = orbit.clamped(to: limits)
        } else {
            goal = overview
        }
        // Start from the 2D map's framing and tilt into 3D.
        current = entering && !reducesMotion ? topDown() : goal
        isFramed = true
    }

    /// Rebuilds the entities from cached meshes in the current palette.
    private func restyle() {
        guard var parts, let palette, let assets else { return }
        parts.room.removeFromParent()
        parts.room = makeRoom(from: assets, palette: palette)
        parts.root.addChild(parts.room)
        parts.ground.children.removeAll()
        let ground = assets.ground
        parts.ground.addChild(model(ground.ring, palette.groundRing, layer: .ground))
        let point = model(ground.point, palette.groundPoint, layer: .ground)
        point.position.y = 0.002
        parts.ground.addChild(point)
        parts.ground.addChild(model(ground.heading, palette.groundPoint, layer: .ground))
        parts.dropLine.model = ModelComponent(mesh: ground.dropLine, materials: [palette.dropLine])
        parts.trail.model?.materials = [palette.trail]
        self.parts = parts
        shownLens = nil
        if let pose = shownPose {
            shapeCamera(pose.lens)
        }
        drawLines()
    }

    /// Rebuilds the meshes whose width follows the zoom.
    private func drawLines() {
        guard let parts, let palette, let assets else { return }
        if let room = source?.room, room.id == shownRoomID {
            let width = min(max(Self.edgePoints * lineScale, 0.003), 0.04)
            parts.edges.model = assets.edges(for: room, width: width).map {
                ModelComponent(mesh: $0, materials: [palette.edges])
            }
        } else {
            parts.edges.model = nil
        }
        let glyphWidth = Self.glyphEdgePoints * lineScale / glyphScale
        parts.glyphEdges.model = assets.glyphEdges(for: shownLens ?? CameraFrustum.fallbackLens, width: glyphWidth)
            .map {
                ModelComponent(mesh: $0, materials: [palette.glyphEdges])
            }
        let dropWidth = Self.glyphEdgePoints * lineScale
        parts.dropLine.scale.x = dropWidth
        parts.dropLine.scale.z = dropWidth
        drawTrail(source?.trail ?? [], force: true)
    }

    private func makeRoom(from assets: RoomSceneAssets, palette: ScenePalette) -> Entity {
        let entity = Entity()
        guard let room = source?.room, room.id == shownRoomID else {
            entity.addChild(model(assets.gridWithoutRoom(), palette.grid, layer: .grid))
            return entity
        }
        let meshes = assets.meshes(for: room)
        entity.addChild(model(meshes.floor, palette.floor, layer: .floor))
        entity.addChild(model(meshes.grid, palette.grid, layer: .grid))
        entity.addChild(model(meshes.walls, palette.walls, layer: .walls))
        entity.addChild(model(meshes.windows, palette.windows, layer: .windows))
        entity.addChild(model(meshes.doors, palette.doors, layer: .doors))
        entity.addChild(model(meshes.contactShadows, palette.contactShadow(assets.shadowTexture), layer: .shadow))
        for (furniture, mesh) in meshes.objects {
            let object = ModelEntity(mesh: mesh, materials: [palette.furniture(furniture.kind)])
            let box = furniture.box
            object.transform = Transform(scale: .one, rotation: box.rotation, translation: box.center)
            entity.addChild(object)
        }
        return entity
    }

    private func model(_ mesh: MeshResource?, _ material: RealityKit.Material, layer: SceneLayer? = nil) -> Entity {
        guard let mesh else { return Entity() }
        let entity = ModelEntity(mesh: mesh, materials: [material])
        if let layer {
            sort(entity, layer)
        }
        return entity
    }

    private func sort(_ entity: Entity, _ layer: SceneLayer) {
        entity.components.set(ModelSortGroupComponent(group: sortGroup, order: layer.rawValue))
    }

    /// One transform for the glyph, one for the drop line and one for the floor
    /// point; the glyph's meshes change only with the lens.
    private func placeCamera(at pose: DevicePose?) {
        guard pose != shownPose, let parts else { return }
        if (shownPose == nil) != (pose == nil) {
            for entity in [parts.device, parts.ground, parts.dropLine] {
                entity.isEnabled = pose != nil
            }
            feedPicture(showsCameraView && pose != nil)
        }
        shownPose = pose
        guard let pose else { return }
        shapeCamera(pose.lens)
        parts.device.transform = Transform(scale: .one, rotation: pose.orientation, translation: pose.position)
        let floorPoint = SIMD3(pose.position.x, floorHeight, pose.position.z)
        parts.ground.position = floorPoint + SIMD3(0, SceneLayer.ground.height, 0)
        parts.ground.orientation = simd_quatf(angle: OrbitCamera.yaw(facing: pose.planarHeading), axis: [0, 1, 0])
        let height = max(pose.position.y - floorHeight, 0.001)
        parts.dropLine.position = floorPoint + SIMD3(0, height / 2, 0)
        parts.dropLine.scale.y = height
    }

    private func shapeCamera(_ lens: CameraLens?) {
        let lens = lens ?? CameraFrustum.fallbackLens
        guard shownLens.map({ !$0.isClose(to: lens) }) ?? true,
              let parts, let palette, let assets else { return }
        shownLens = lens
        let meshes = assets.camera(for: lens)
        for child in parts.glyph.children where child !== parts.picture && child !== parts.glyphEdges {
            child.removeFromParent()
        }
        parts.glyph.addChild(model(meshes.glyphFaces, palette.glyphFaces, layer: .glyph))
        parts.glyph.addChild(model(meshes.upCue, palette.upCue))
        parts.glyphEdges.model = assets.glyphEdges(for: lens, width: Self.glyphEdgePoints * lineScale / glyphScale)
            .map {
                ModelComponent(mesh: $0, materials: [palette.glyphEdges])
            }
        parts.picture.model = meshes.picture.map { ModelComponent(mesh: $0, materials: [palette.picturePlaceholder]) }
        stylePicture()
        parts.glyph.isEnabled = showsCameraView
    }

    private func drawRoute(_ route: FloorRoute?) {
        guard route != shownRoute, let parts, let assets, let palette else { return }
        shownRoute = route
        parts.route.children.removeAll()
        guard let route else { return }
        let height = route.floorHeight + SceneLayer.route.height
        let markingHeight = route.floorHeight + SceneLayer.routeMarkings.height
        var markings = MeshData()
        for condition in FloorRoute.Condition.allCases {
            var band = MeshData()
            for panel in route.panels where panel.condition == condition {
                let corners = panel.corners
                band.addFace(corners.map { SIMD3($0.x, height, $0.y) })
                for (a, b) in [(0, 3), (1, 2)] {
                    markings.addFloorStrip(along: [corners[a], corners[b]], width: 0.008, height: markingHeight)
                }
            }
            if !band.isEmpty {
                parts.route.addChild(model(
                    assets.resource(band, named: "route"),
                    palette.route(condition),
                    layer: .route,
                ))
            }
        }
        for arrow in route.arrows {
            markings.addFloorStrip(along: arrow, width: 0.014, height: markingHeight)
        }
        parts.route.addChild(model(
            assets.resource(markings, named: "route markings"),
            palette.routeMarkings,
            layer: .routeMarkings,
        ))
    }

    private func drawTrail(_ trail: [SIMD2<Float>], force: Bool = false) {
        // The trail only grows at its end, drops its start or clears.
        guard force || trail.count != shownTrail.count || trail.last != shownTrail.last || trail.first != shownTrail
            .first,
            let parts, let palette, let assets else { return }
        shownTrail = trail
        var band = MeshData()
        let width = min(max(Self.trailPoints * lineScale, 0.008), 0.06)
        band.addFloorStrip(along: trail, width: width, height: floorHeight + SceneLayer.trail.height)
        parts.trail.model = assets.resource(band, named: "trail").map { ModelComponent(
            mesh: $0,
            materials: [palette.trail],
        ) }
    }

    private func followMarker(_ pose: DevicePose?) {
        guard follow != .off, let pose, var goal else { return }
        goal.target = SIMD3(pose.position.x, floorHeight, pose.position.z)
        if follow == .heading {
            goal.yaw = OrbitCamera.yaw(facing: pose.planarHeading)
        }
        self.goal = goal.clamped(to: limits)
    }

    func furnitureName(at point: CGPoint) -> String? {
        guard let camera = shownCamera, let room = source?.room else { return nil }
        let ray = camera.orientation.act(SIMD3<Float>(
            Float(point.x - lens.size.width / 2),
            Float(lens.size.height / 2 - point.y),
            -lens.focalLength,
        ))
        var closest = Float.infinity
        var name: String?
        for object in room.objects {
            if let distance = object.box.hitDistance(from: camera.eye, along: ray), distance < closest {
                closest = distance
                name = object.category.replacingOccurrences(of: "_", with: " ").capitalized
            }
        }
        return name
    }

    private func moveCamera(elapsed: Double) {
        guard let goal, var current, let parts, current != goal || current != shownCamera else { return }
        if reducesMotion {
            current = goal
        } else {
            current = current.approaching(goal, fraction: OrbitCamera.smoothingFraction(elapsed: elapsed))
            if current.isClose(to: goal) {
                current = goal
            }
        }
        self.current = current
        guard current != shownCamera else { return }
        shownCamera = current
        parts.camera.transform = Transform(scale: .one, rotation: current.orientation, translation: current.eye)
        // Keep the glyph legible from far away without dominating; up close it grows on screen anyway.
        let legible = min(max(current.distance / 9, 0.6), 1.25)
        parts.glyph.scale = SIMD3(repeating: legible)
        parts.ground.scale = SIMD3(repeating: max(legible, 100 * current.distance / lens.focalLength))
        let step = (log(current.distance / lens.focalLength) / log(Self.lineScaleStep)).rounded()
        let scale = pow(Self.lineScaleStep, step)
        if scale != lineScale {
            lineScale = scale
            glyphScale = legible
            drawLines()
        }
    }

    /// Frames the room, or without one what the 2D map would show, from the overview angle.
    private func overview() -> OrbitCamera {
        if let extent = source?.room?.extent {
            return OrbitCamera.fitting(extent, lens: lens).clamped(to: limits)
        }
        let viewport = viewport2D()
        let lower = viewport.world(at: .zero)
        let upper = viewport.world(at: CGPoint(x: lens.size.width, y: lens.size.height))
        let extent = RoomExtent(
            lower: SIMD3(lower.x, floorHeight, lower.y),
            upper: SIMD3(upper.x, floorHeight, upper.y),
        )
        return OrbitCamera.fitting(extent, lens: lens).clamped(to: limits)
    }

    private func topDown() -> OrbitCamera {
        OrbitCamera.topDown(matching: viewport2D(), floorHeight: floorHeight, lens: lens)
    }

    private func viewport2D() -> MapViewport {
        let position = source?.pose.map { SIMD2($0.position.x, $0.position.z) }
        return MapViewport(framing: source?.room?.plan, trail: source?.trail ?? [], position: position, in: lens.size)
    }

    /// Stops any camera motion in progress so the gesture starts from what is on screen.
    func beginGesture() {
        goal = current
    }

    func orbit(by translation: CGSize) {
        if follow == .heading {
            setFollow(.centred)
        }
        adjust { $0.orbit(by: translation) }
    }

    func pan(by translation: CGSize) {
        if follow != .off {
            setFollow(.off)
        }
        let lens = lens
        adjust { $0.pan(by: translation, lens: lens) }
    }

    func zoom(by scale: CGFloat) {
        guard scale > 0 else { return }
        adjust { $0.distance /= Float(scale) }
    }

    func reset() {
        guard isFramed else { return }
        setFollow(.off)
        goal = overview()
        if reducesMotion {
            current = goal
        }
    }

    private func adjust(_ change: (inout OrbitCamera) -> Void) {
        guard var current, var goal else { return }
        change(&current)
        change(&goal)
        self.current = current.clamped(to: limits)
        self.goal = goal.clamped(to: limits)
    }

    private func setFollow(_ mode: MapFollow) {
        follow = mode
        onFollowChange(mode)
    }
}
