import CoreGraphics
import Foundation
import JBotDesign
import JBotSpatial
import os
import RealityKit
import SwiftUI

/// Meshes of the 3D map. Room meshes are built once per `RoomGeometry` and
/// shared by every 3D view showing it, so showing, hiding or resizing a view
/// never rebuilds them. Keep one per screen for as long as it can show a map.
@MainActor
public final class RoomSceneAssets {
    struct Room {
        var walls: MeshResource?
        var doors: MeshResource?
        var windows: MeshResource?
        var floor: MeshResource?
        var grid: MeshResource?
        var objects: [(furniture: RoomGeometry.Furniture, mesh: MeshResource)] = []
        /// Soft footprints under objects standing on the floor.
        var contactShadows: MeshResource?
    }

    /// Where the camera is over the floor: a point on the floor and a line up to the camera.
    struct Ground {
        var point: MeshResource
        var ring: MeshResource
        var heading: MeshResource?
        /// One metre tall, standing on its base; scale it to the camera's height.
        var dropLine: MeshResource
    }

    /// The camera glyph in camera axes, for one lens: a short truncated
    /// pyramid opening along -z with the live picture on its far face.
    struct Camera {
        var lens: CameraLens
        var glyphFaces: MeshResource?
        var upCue: MeshResource?
        var picture: MeshResource?
    }

    /// The glyph's near and far faces, in metres in front of the lens.
    static let glyphDepth: (near: Float, far: Float) = (0.03, 0.36)

    static let gridLineWidth: Float = 0.012
    /// How far a contact shadow reaches past its footprint on every side.
    static let shadowSpread: Float = 0.13
    /// Grid extent without a room, around the origin of the session's frame.
    static let emptyRegion = MapBounds(lower: SIMD2(repeating: -10), upper: SIMD2(repeating: 10))

    private var room: (id: UUID, meshes: Room)?
    private var roomEdges: (id: UUID, width: Float, mesh: MeshResource?)?
    private var glyphEdges: (lens: CameraLens, width: Float, mesh: MeshResource?)?
    private var emptyGrid: MeshResource?
    /// A square fading to clear at its border, as opacity in its colour channels.
    private(set) lazy var shadowTexture: TextureResource? = makeShadowTexture()
    private(set) lazy var ground = Ground(
        point: MeshResource.generateCylinder(height: 0.004, radius: 0.04),
        ring: MeshResource.generateCylinder(height: 0.003, radius: 0.055),
        heading: {
            var arrow = MeshData()
            arrow.addFloorPolygon([[-0.05, -0.07], [0, -0.16], [0.05, -0.07]], height: 0.001)
            return resource(arrow, named: "Camera heading")
        }(),
        dropLine: MeshResource.generateBox(size: SIMD3(1, 1, 1)),
    )
    private var camera: Camera?
    private let logger = Logger(subsystem: "JBotMap", category: "Scene")

    public init() {}

    func meshes(for geometry: RoomGeometry) -> Room {
        if let room, room.id == geometry.id { return room.meshes }
        let start = ContinuousClock.now
        let meshes = makeRoom(geometry)
        room = (geometry.id, meshes)
        let elapsed = ContinuousClock.now - start
        logger.info("""
        Built 3D room in \(elapsed.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))): \
        \(geometry.wallPieces.count) wall pieces, \(geometry.panels.count) panels, \
        \(geometry.edges.count) edges, \(geometry.objects.count) objects
        """)
        return meshes
    }

    func gridWithoutRoom() -> MeshResource? {
        if let emptyGrid { return emptyGrid }
        var grid = MeshData()
        grid.addGrid(covering: Self.emptyRegion, lineWidth: Self.gridLineWidth, height: SceneLayer.grid.height)
        emptyGrid = resource(grid, named: "grid")
        return emptyGrid
    }

    /// Wall and cut-out outlines as bars `width` metres across, rebuilt only for a new width.
    func edges(for geometry: RoomGeometry, width: Float) -> MeshResource? {
        if let roomEdges, roomEdges.id == geometry.id, roomEdges.width == width { return roomEdges.mesh }
        var edges = MeshData()
        for edge in geometry.edges {
            edges.addBar(from: edge.start, to: edge.end, width: width)
        }
        let mesh = resource(edges, named: "edges")
        roomEdges = (geometry.id, width, mesh)
        return mesh
    }

    private func makeRoom(_ geometry: RoomGeometry) -> Room {
        var walls = MeshData()
        geometry.wallPieces.forEach { walls.addBox($0) }
        var doors = MeshData()
        var windows = MeshData()
        for panel in geometry.panels {
            switch panel.kind {
            case .door: doors.addBox(panel.box)
            case .window: windows.addBox(panel.box)
            }
        }
        let floorHeight = geometry.floorHeight
        var floor = MeshData()
        for polygon in geometry.plan.floors {
            floor.addFloorPolygon(polygon, height: floorHeight + SceneLayer.floor.height)
        }
        var grid = MeshData()
        if let bounds = geometry.plan.bounds {
            let region = MapBounds(lower: bounds.lower - 1.5, upper: bounds.upper + 1.5)
            grid.addGrid(covering: region, lineWidth: Self.gridLineWidth, height: floorHeight + SceneLayer.grid.height)
        }
        var shadows = MeshData()
        let shadowHeight = floorHeight + SceneLayer.shadow.height
        for object in geometry.objects where object.box.center.y - object.box.size.y / 2 < floorHeight + 0.25 {
            shadows.addFloorRectangle(
                center: SIMD2(object.box.center.x, object.box.center.z),
                along: Self.floorAxis(of: object.box.rotation),
                size: SIMD2(object.box.size.x, object.box.size.z) + 2 * Self.shadowSpread,
                height: shadowHeight,
            )
        }
        return Room(
            walls: resource(walls, named: "walls"),
            doors: resource(doors, named: "doors"),
            windows: resource(windows, named: "windows"),
            floor: resource(floor, named: "floor"),
            grid: resource(grid, named: "grid"),
            objects: geometry.objects.map { object in
                let size = object.box.size
                let corner = min(0.05, size.min() / 4)
                return (object, MeshResource.generateBox(size: size, cornerRadius: corner))
            },
            contactShadows: resource(shadows, named: "contact shadows"),
        )
    }

    /// The direction of a box's local x on the floor, (x, z).
    private static func floorAxis(of rotation: simd_quatf) -> SIMD2<Float> {
        let axis = rotation.act(SIMD3(1, 0, 0))
        let flat = SIMD2(axis.x, axis.z)
        return simd_length(flat) > 1e-4 ? simd_normalize(flat) : SIMD2(1, 0)
    }

    private func makeShadowTexture() -> TextureResource? {
        let side = 64
        // Fades in over the outer quarter, like the dashboard's contact shadows.
        let fade = (0 ..< side).map { index in
            let edge = min(Float(index) + 0.5, Float(side) - Float(index) - 0.5) / Float(side)
            let t = min(max(edge / 0.25, 0), 1)
            return t * t * (3 - 2 * t)
        }
        var pixels = [UInt8](repeating: 0, count: side * side)
        for row in 0 ..< side {
            for column in 0 ..< side {
                pixels[row * side + column] = UInt8(255 * fade[row] * fade[column])
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(
                  width: side,
                  height: side,
                  bitsPerComponent: 8,
                  bitsPerPixel: 8,
                  bytesPerRow: side,
                  space: CGColorSpaceCreateDeviceGray(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent,
              )
        else { return nil }
        do {
            return try TextureResource(image: image, withName: "contact shadow", options: .init(semantic: .raw))
        } catch {
            logger.error("Building the contact shadow texture failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Rebuilt only when the lens changes by more than ARKit's focus jitter.
    func camera(for lens: CameraLens) -> Camera {
        if let camera, camera.lens.isClose(to: lens) { return camera }
        let frustum = CameraFrustum(lens: lens)
        let near = frustum.section(at: Self.glyphDepth.near)
        let far = frustum.section(at: Self.glyphDepth.far)
        var glyphFaces = MeshData()
        glyphFaces.addFace(near)
        for index in 0 ..< 4 {
            let next = (index + 1) % 4
            glyphFaces.addFace([near[index], far[index], far[next], near[next]])
        }
        // A small tab above the far face's top edge, so roll reads at a glance.
        let top = far[0].y
        let width = far[0].x
        var upCue = MeshData()
        upCue.addFace([
            SIMD3(0.18 * width, top + 0.01, far[0].z),
            SIMD3(0, top + 0.01 + 0.28 * top, far[0].z),
            SIMD3(-0.18 * width, top + 0.01, far[0].z),
        ])
        let built = Camera(
            lens: lens,
            glyphFaces: resource(glyphFaces, named: "glyph faces"),
            upCue: resource(upCue, named: "up cue"),
            picture: picture(inside: far),
        )
        camera = built
        return built
    }

    /// The glyph's edges as bars `width` across, in camera axes; rebuilt only
    /// for a new lens or width.
    func glyphEdges(for lens: CameraLens, width: Float) -> MeshResource? {
        if let glyphEdges, glyphEdges.lens.isClose(to: lens), glyphEdges.width == width { return glyphEdges.mesh }
        let frustum = CameraFrustum(lens: lens)
        let near = frustum.section(at: Self.glyphDepth.near)
        let far = frustum.section(at: Self.glyphDepth.far)
        var edges = MeshData()
        for index in 0 ..< 4 {
            let next = (index + 1) % 4
            for (start, end) in [(near[index], near[next]), (far[index], far[next]), (near[index], far[index])] {
                edges.addBar(from: start, to: end, width: width)
            }
        }
        let mesh = resource(edges, named: "glyph edges")
        glyphEdges = (lens, width, mesh)
        return mesh
    }

    /// The far face, just inside its edges, mapped so the image's top-left
    /// sits at the camera's top-left (-x, +y). RealityKit's v runs up.
    private func picture(inside corners: [SIMD3<Float>]) -> MeshResource? {
        let center = corners.reduce(.zero, +) / 4
        var descriptor = MeshDescriptor(name: "picture")
        descriptor.positions = MeshBuffers.Positions(corners.map { center + ($0 - center) * 0.94 })
        descriptor.normals = MeshBuffers.Normals(Array(repeating: SIMD3(0, 0, 1), count: 4))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates([[1, 1], [0, 1], [0, 0], [1, 0]])
        descriptor.primitives = .triangles([0, 1, 2, 0, 2, 3])
        do {
            return try MeshResource.generate(from: [descriptor])
        } catch {
            logger.error("Building the camera picture mesh failed: \(error.localizedDescription)")
            return nil
        }
    }

    func resource(_ mesh: MeshData, named name: String) -> MeshResource? {
        guard !mesh.isEmpty else { return nil }
        do {
            return try mesh.resource()
        } catch {
            // The rest of the map still draws without this layer.
            logger.error("Building the \(name, privacy: .public) mesh failed: \(error.localizedDescription)")
            return nil
        }
    }
}

/// Flat layers on the floor, lifted apart so they never z-fight, and drawn in
/// this order because none of them writes depth.
enum SceneLayer: Int32 {
    case floor
    case grid
    case shadow
    case route
    case routeMarkings
    case trail
    case ground
    case walls
    case windows
    case doors
    case glyph
    case picture

    var height: Float {
        Float(rawValue) * 0.002
    }
}

/// The 3D map's materials, resolved from the environment's colours and
/// `MapInk` so they follow light and dark mode like the 2D map. Furniture
/// takes the dashboard's category hues, muted towards the walls.
struct ScenePalette: Equatable {
    var ink: Color.Resolved
    var routeColors: [Color.Resolved]
    var accent: Color.Resolved
    var base: Color.Resolved
    var isDark: Bool
    var reducesTransparency: Bool

    init(_ environment: EnvironmentValues) {
        ink = Color.primary.resolve(in: environment)
        routeColors = FloorRoute.Condition.allCases.map { $0.color.resolve(in: environment) }
        accent = Color.accentColor.resolve(in: environment)
        base = Color(uiColor: .systemBackground).resolve(in: environment)
        isDark = environment.colorScheme == .dark
        reducesTransparency = environment.accessibilityReduceTransparency
    }

    /// The walls' own colour: a soft grey a little off the background.
    private var wallTint: Color.Resolved {
        blend(isDark ? 0.3 : 0.14)
    }

    var walls: RealityKit.Material {
        lit(wallTint, opacity: reducesTransparency ? 0.85 : 0.45)
    }

    var doors: RealityKit.Material {
        lit(ink, opacity: MapInk.doorFill)
    }

    var windows: RealityKit.Material {
        lit(ink, opacity: MapInk.windowFill)
    }

    /// Opaque, so outlines stay crisp, but close to the walls so they only define them.
    var edges: RealityKit.Material {
        unlit(blend(isDark ? 0.5 : 0.38), opacity: 1)
    }

    func furniture(_ kind: RoomGeometry.FurnitureKind) -> RealityKit.Material {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: UIColor(cgColor: mix(hue(kind), wallTint, 0.5).cgColor))
        material.roughness = 0.86
        material.metallic = 0.0
        return material
    }

    /// The dashboard's categorical data colours (Astryx `--color-data-categorical-*`).
    private func hue(_ kind: RoomGeometry.FurnitureKind) -> Color.Resolved {
        switch kind {
        case .seating: Color.Resolved(red: 0.031, green: 0.639, blue: 0.639)
        case .table: Color.Resolved(red: 0.588, green: 0.369, blue: 0.012)
        case .storage: Color.Resolved(red: 0.435, green: 0.541, blue: 1.0)
        case .bed: Color.Resolved(red: 0.42, green: 0.118, blue: 0.992)
        case .fixture: Color.Resolved(red: 0.004, green: 0.443, blue: 0.643)
        case .other: isDark ? Color.Resolved(red: 0.549, green: 0.576, blue: 0.608) :
            Color.Resolved(red: 0.518, green: 0.58, blue: 0.639)
        }
    }

    /// Footprint shading under furniture; `texture` fades it out at its border.
    func contactShadow(_ texture: TextureResource?) -> RealityKit.Material {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: isDark ? .black : UIColor(cgColor: blend(0.75).cgColor))
        material.faceCulling = .none
        let strength: Float = isDark ? 0.4 : 0.22
        material.blending = .transparent(
            opacity: texture.map { .init(scale: strength, texture: .init($0)) } ??
                .init(floatLiteral: 0),
        )
        material.writesDepth = false
        return material
    }

    var floor: RealityKit.Material {
        unlit(ink, opacity: MapInk.floor)
    }

    var grid: RealityKit.Material {
        unlit(ink, opacity: MapInk.grid)
    }

    func route(_ condition: FloorRoute.Condition) -> RealityKit.Material {
        unlit(routeColors[condition.rawValue], opacity: 0.77)
    }

    var routeMarkings: RealityKit.Material { unlit(.init(red: 1, green: 1, blue: 1), opacity: 0.9) }

    var trail: RealityKit.Material {
        unlit(ink, opacity: MapInk.trail3D)
    }

    /// Neutral glass, so the camera sits quietly on the map in either mode.
    var glyphFaces: RealityKit.Material {
        unlit(ink, opacity: MapInk.glyphFill)
    }

    var glyphEdges: RealityKit.Material {
        unlit(blend(MapInk.glyphEdge), opacity: 1)
    }

    /// The one accent on the camera: which way is up.
    var upCue: RealityKit.Material {
        unlit(accent, opacity: 1)
    }

    var dropLine: RealityKit.Material {
        unlit(blend(MapInk.glyphEdge), opacity: 1)
    }

    var groundPoint: RealityKit.Material {
        unlit(accent, opacity: 1)
    }

    var groundRing: RealityKit.Material {
        unlit(base, opacity: 1)
    }

    /// The far face before the first camera frame, and where there is no camera.
    var picturePlaceholder: RealityKit.Material {
        unlit(ink, opacity: 0.05)
    }

    func picture(_ texture: TextureResource) -> RealityKit.Material {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: .white, texture: .init(texture))
        material.faceCulling = .none
        material.blending = .transparent(opacity: .init(floatLiteral: 0.92))
        material.writesDepth = false
        return material
    }

    /// `ink` laid over `base` at `opacity`, as an opaque colour.
    private func blend(_ opacity: Double) -> Color.Resolved {
        mix(ink, base, Float(opacity))
    }

    /// `color` laid over `under` at `amount`.
    private func mix(_ color: Color.Resolved, _ under: Color.Resolved, _ amount: Float) -> Color.Resolved {
        Color.Resolved(
            red: under.red + (color.red - under.red) * amount,
            green: under.green + (color.green - under.green) * amount,
            blue: under.blue + (color.blue - under.blue) * amount,
        )
    }

    private func unlit(_ color: Color.Resolved, opacity: Double) -> RealityKit.Material {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: UIColor(cgColor: color.cgColor))
        material.faceCulling = .none
        if opacity < 1 {
            material.blending = .transparent(opacity: .init(floatLiteral: Float(opacity)))
            material.writesDepth = false
        }
        return material
    }

    private func lit(_ color: Color.Resolved, opacity: Double) -> RealityKit.Material {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: UIColor(cgColor: color.cgColor))
        material.roughness = 1.0
        material.metallic = 0.0
        material.faceCulling = .none
        material.blending = .transparent(opacity: .init(floatLiteral: Float(opacity)))
        material.writesDepth = false
        return material
    }
}
