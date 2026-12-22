import Foundation
import JBotContracts
import JBotSpatial
import simd

/// An oriented box: `rotation` takes its local axes to the room map frame and
/// `size` is its full extent along local x, y and z, in metres.
public struct OrientedBox: Equatable, Sendable {
    public var center: SIMD3<Float>
    public var rotation: simd_quatf
    public var size: SIMD3<Float>

    /// Intersect a picking ray in box-local coordinates.
    func hitDistance(from eye: SIMD3<Float>, along direction: SIMD3<Float>) -> Float? {
        let origin = rotation.inverse.act(eye - center)
        let ray = rotation.inverse.act(direction)
        var near: Float = 0
        var far = Float.infinity
        for i in 0 ..< 3 {
            let half = size[i] * 0.5
            if abs(ray[i]) < 1e-6 {
                if abs(origin[i]) > half { return nil }
                continue
            }
            let a = (-half - origin[i]) / ray[i]
            let b = (half - origin[i]) / ray[i]
            near = max(near, min(a, b))
            far = min(far, max(a, b))
            if far < near { return nil }
        }
        return near
    }
}

/// An axis-aligned box in the room map frame, in metres.
public struct RoomExtent: Equatable, Sendable {
    public var lower: SIMD3<Float>
    public var upper: SIMD3<Float>

    public var center: SIMD3<Float> {
        (lower + upper) / 2
    }

    public var corners: [SIMD3<Float>] {
        (0 ..< 8).map { index in
            SIMD3(
                index & 1 == 0 ? lower.x : upper.x,
                index & 2 == 0 ? lower.y : upper.y,
                index & 4 == 0 ? lower.z : upper.z,
            )
        }
    }
}

/// A room layout as solid pieces in the room map frame, the frame `DevicePose`
/// is reported in: right-handed metres, +y up. Built once per layout; the 3D
/// map turns it into meshes. Its floor plan is `plan`, so 2D and 3D maps place
/// everything at the same (x, z).
public struct RoomGeometry: Identifiable, Sendable {
    public enum PanelKind: Sendable {
        case door
        case window
    }

    public struct Panel: Equatable, Sendable {
        public var kind: PanelKind
        public var box: OrientedBox
    }

    public struct Edge: Equatable, Sendable {
        public var start: SIMD3<Float>
        public var end: SIMD3<Float>
    }

    /// RoomPlan object categories grouped the way the dashboard tints them.
    public enum FurnitureKind: Sendable, CaseIterable {
        case seating
        case table
        case storage
        case bed
        case fixture
        case other

        /// `category` is a RoomPlan category in lower snake case, as in `JBRoomObject`.
        public init(category: String) {
            switch category {
            case "sofa", "chair": self = .seating
            case "table": self = .table
            case "storage": self = .storage
            case "bed": self = .bed
            case "sink", "bathtub", "toilet", "oven", "stove", "refrigerator", "washer_dryer", "dishwasher":
                self = .fixture
            default: self = .other
            }
        }
    }

    public struct Furniture: Equatable, Sendable {
        public var category: String
        public var kind: FurnitureKind
        public var box: OrientedBox
    }

    /// Thickness of the wall slabs; RoomPlan walls have none.
    public static let wallThickness: Float = 0.03
    /// Doors and windows sit this far inside their cut-out on every side.
    public static let panelInset: Float = 0.025
    static let panelThickness: Float = 0.012
    /// How far a door, window or opening may sit off a wall's plane and still cut it.
    static let wallMatchTolerance: Float = 0.25

    /// Identifies this build, so renderers rebuild meshes only for a new one.
    public let id = UUID()
    public let plan: RoomFloorPlan
    /// Height of the floor: the lowest floor surface, else the lowest wall bottom.
    public let floorHeight: Float
    /// Encloses the plan from the floor to the top of the tallest wall or object;
    /// nil for an empty layout.
    public let extent: RoomExtent?
    /// Walls with doors, windows and openings cut out of them.
    public private(set) var wallPieces: [OrientedBox] = []
    /// Doors and windows, inset in their cut-outs. Openings have none.
    public private(set) var panels: [Panel] = []
    /// Outlines of walls and of their cut-outs.
    public private(set) var edges: [Edge] = []
    public private(set) var objects: [Furniture] = []

    public init(_ map: JBRoomMap) {
        plan = RoomFloorPlan(map)
        let walls = map.surfaces.filter { $0.kind == .wall }
        let cutters = map.surfaces.filter { [.door, .window, .opening].contains($0.kind) }
        let floors = map.surfaces.filter { $0.kind == .floor }

        let wallBottoms = walls.map { $0.pose.position.y - $0.size.y / 2 }
        floorHeight = floors.map(\.pose.position.y).min() ?? wallBottoms.min() ?? 0

        var holes = [[WallRect]](repeating: [], count: walls.count)
        for cutter in cutters {
            if let (index, hole) = Self.hole(cutter, inNearestOf: walls) {
                holes[index].append(hole)
            } else {
                edges += Self.outline(of: cutter)
            }
            if let kind = Self.panelKind(cutter.kind) {
                let size = cutter.size.simd
                panels.append(Panel(kind: kind, box: OrientedBox(
                    center: cutter.pose.simdPosition,
                    rotation: cutter.pose.simdOrientation,
                    size: SIMD3(
                        max(size.x - 2 * Self.panelInset, 0.01),
                        max(size.y - 2 * Self.panelInset, 0.01),
                        Self.panelThickness,
                    ),
                )))
            }
        }

        for (wall, wallHoles) in zip(walls, holes) {
            let frame = WallFrame(wall)
            let bounds = frame.bounds
            for solid in WallCutter.solids(of: bounds, minus: wallHoles) {
                wallPieces.append(OrientedBox(
                    center: frame.world(solid.center),
                    rotation: frame.rotation,
                    size: SIMD3(solid.size.x, solid.size.y, Self.wallThickness),
                ))
            }
            edges += WallCutter.outline(of: bounds, holes: wallHoles).map {
                Edge(start: frame.world($0.start), end: frame.world($0.end))
            }
        }

        objects = map.objects.map {
            Furniture(category: $0.category, kind: FurnitureKind(category: $0.category), box: OrientedBox(
                center: $0.pose.simdPosition,
                rotation: $0.pose.simdOrientation,
                size: simd_max($0.size.simd, SIMD3(repeating: 0.02)),
            ))
        }

        let tops = walls.map { $0.pose.position.y + $0.size.y / 2 } + objects
            .map { $0.box.center.y + $0.box.size.y / 2 }
        let floorHeight = floorHeight
        extent = plan.bounds.map { bounds in
            RoomExtent(
                lower: SIMD3(bounds.lower.x, floorHeight, bounds.lower.y),
                upper: SIMD3(bounds.upper.x, max(tops.max() ?? floorHeight, floorHeight), bounds.upper.y),
            )
        }
    }

    private static func panelKind(_ kind: JBSurfaceKind) -> PanelKind? {
        switch kind {
        case .door: .door
        case .window: .window
        default: nil
        }
    }

    /// The cut-out `cutter` makes in the wall whose plane it lies closest to.
    private static func hole(_ cutter: JBRoomSurface, inNearestOf walls: [JBRoomSurface]) -> (Int, WallRect)? {
        let center = cutter.pose.simdPosition
        let half = SIMD2(cutter.size.x, cutter.size.y) / 2
        var best: (index: Int, offset: Float, hole: WallRect)?
        for (index, wall) in walls.enumerated() {
            let frame = WallFrame(wall)
            let local = frame.local(center)
            let offset = abs(local.z)
            guard offset <= wallMatchTolerance, offset < best?.offset ?? .infinity else { continue }
            let hole = WallRect(lower: SIMD2(local.x, local.y) - half, upper: SIMD2(local.x, local.y) + half)
            guard hole.clipped(to: frame.bounds) != nil else { continue }
            best = (index, offset, hole)
        }
        return best.map { ($0.index, $0.hole) }
    }

    private static func outline(of surface: JBRoomSurface) -> [Edge] {
        let frame = WallFrame(surface)
        return frame.bounds.sides.map { Edge(start: frame.world($0.start), end: frame.world($0.end)) }
    }
}

/// A rectangle in a wall's plane: u (x) along its width, v (y) up its height,
/// in metres from the wall's centre.
struct WallRect: Equatable {
    struct Side: Equatable {
        var start: SIMD2<Float>
        var end: SIMD2<Float>
    }

    var lower: SIMD2<Float>
    var upper: SIMD2<Float>

    var center: SIMD2<Float> {
        (lower + upper) / 2
    }

    var size: SIMD2<Float> {
        upper - lower
    }

    var area: Float {
        size.x * size.y
    }

    var sides: [Side] {
        [
            Side(start: lower, end: SIMD2(upper.x, lower.y)),
            Side(start: SIMD2(upper.x, lower.y), end: upper),
            Side(start: upper, end: SIMD2(lower.x, upper.y)),
            Side(start: SIMD2(lower.x, upper.y), end: lower),
        ]
    }

    func clipped(to bounds: WallRect) -> WallRect? {
        let clipped = WallRect(lower: simd_max(lower, bounds.lower), upper: simd_min(upper, bounds.upper))
        return clipped.size.x > WallCutter.epsilon && clipped.size.y > WallCutter.epsilon ? clipped : nil
    }
}

/// A wall's own frame: its centre and rotation, local x along its width.
private struct WallFrame {
    let center: SIMD3<Float>
    let rotation: simd_quatf
    let bounds: WallRect

    init(_ surface: JBRoomSurface) {
        center = surface.pose.simdPosition
        rotation = surface.pose.simdOrientation
        let half = SIMD2(surface.size.x, surface.size.y) / 2
        bounds = WallRect(lower: -half, upper: half)
    }

    func local(_ world: SIMD3<Float>) -> SIMD3<Float> {
        rotation.inverse.act(world - center)
    }

    func world(_ local: SIMD2<Float>) -> SIMD3<Float> {
        center + rotation.act(SIMD3(local.x, local.y, 0))
    }
}

/// Cuts rectangular holes out of a wall rectangle.
enum WallCutter {
    static let epsilon: Float = 1e-4

    /// `wall` minus `holes`, as rectangles that do not overlap each other or any
    /// hole and together cover the rest of the wall. Holes are clipped to the wall.
    static func solids(of wall: WallRect, minus holes: [WallRect]) -> [WallRect] {
        let holes = holes.compactMap { $0.clipped(to: wall) }
        let cuts = Set([wall.lower.x, wall.upper.x] + holes.flatMap { [$0.lower.x, $0.upper.x] }).sorted()
        var solids: [WallRect] = []
        var previous: (intervals: [ClosedRange<Float>], indices: Range<Int>)?
        for (left, right) in zip(cuts, cuts.dropFirst()) where right - left > epsilon {
            let middle = (left + right) / 2
            let covering = holes.filter { $0.lower.x < middle && middle < $0.upper.x }
            let intervals = remainder(
                of: wall.lower.y ... wall.upper.y,
                minus: covering.map { $0.lower.y ... $0.upper.y },
            )
            if let previous, previous.intervals == intervals {
                // Same rows as the column to the left: widen those instead of adding more.
                for index in previous.indices {
                    solids[index].upper.x = right
                }
                continue
            }
            let start = solids.count
            solids += intervals.map { WallRect(lower: SIMD2(left, $0.lowerBound), upper: SIMD2(right, $0.upperBound)) }
            previous = (intervals, start ..< solids.count)
        }
        return solids
    }

    /// The outline of `wall` with `holes` cut in: the wall's ends, its top and
    /// bottom except where a hole reaches them, and each hole's sides that lie
    /// inside the wall.
    static func outline(of wall: WallRect, holes: [WallRect]) -> [WallRect.Side] {
        let holes = holes.compactMap { $0.clipped(to: wall) }
        let span = wall.lower.x ... wall.upper.x
        let reachesBottom = holes.filter { $0.lower.y <= wall.lower.y + epsilon }.map { $0.lower.x ... $0.upper.x }
        let reachesTop = holes.filter { $0.upper.y >= wall.upper.y - epsilon }.map { $0.lower.x ... $0.upper.x }
        var sides = [wall.sides[1], wall.sides[3]]
        sides += remainder(of: span, minus: reachesBottom).map {
            WallRect.Side(start: SIMD2($0.lowerBound, wall.lower.y), end: SIMD2($0.upperBound, wall.lower.y))
        }
        sides += remainder(of: span, minus: reachesTop).map {
            WallRect.Side(start: SIMD2($0.lowerBound, wall.upper.y), end: SIMD2($0.upperBound, wall.upper.y))
        }
        for hole in holes {
            let all = hole.sides
            if hole.lower.y > wall.lower.y + epsilon { sides.append(all[0]) }
            if hole.upper.x < wall.upper.x - epsilon { sides.append(all[1]) }
            if hole.upper.y < wall.upper.y - epsilon { sides.append(all[2]) }
            if hole.lower.x > wall.lower.x + epsilon { sides.append(all[3]) }
        }
        return sides
    }

    /// `range` minus `cuts`, as ascending, non-empty intervals.
    static func remainder(of range: ClosedRange<Float>, minus cuts: [ClosedRange<Float>]) -> [ClosedRange<Float>] {
        var intervals: [ClosedRange<Float>] = []
        var start = range.lowerBound
        for cut in cuts.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if cut.lowerBound > start + epsilon {
                intervals.append(start ... min(cut.lowerBound, range.upperBound))
            }
            start = max(start, cut.upperBound)
        }
        if range.upperBound > start + epsilon {
            intervals.append(start ... range.upperBound)
        }
        return intervals
    }
}
