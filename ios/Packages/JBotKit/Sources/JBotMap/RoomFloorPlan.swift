import CoreGraphics
import JBotContracts
import JBotSpatial
import simd

/// An axis-aligned box on the floor plane, as (x, z) in metres.
public struct MapBounds: Equatable, Sendable {
    public var lower: SIMD2<Float>
    public var upper: SIMD2<Float>

    public init(lower: SIMD2<Float>, upper: SIMD2<Float>) {
        self.lower = lower
        self.upper = upper
    }

    public init?(_ points: some Sequence<SIMD2<Float>>) {
        var iterator = points.makeIterator()
        guard let first = iterator.next() else { return nil }
        lower = first
        upper = first
        while let point = iterator.next() {
            lower = simd_min(lower, point)
            upper = simd_max(upper, point)
        }
    }

    public var center: SIMD2<Float> {
        (lower + upper) / 2
    }

    public var span: SIMD2<Float> {
        upper - lower
    }
}

/// A room layout projected onto the floor plane, as (x, z) points in metres.
/// Built once per layout so drawing it is only path construction.
public struct RoomFloorPlan: Equatable, Sendable {
    public struct Segment: Equatable, Sendable {
        public var start: SIMD2<Float>
        public var end: SIMD2<Float>
    }

    public private(set) var walls: [Segment] = []
    public private(set) var doors: [Segment] = []
    public private(set) var windows: [Segment] = []
    public private(set) var openings: [Segment] = []
    /// Footprints of floor surfaces and of objects, as closed polygons.
    public private(set) var floors: [[SIMD2<Float>]] = []
    public private(set) var objectNames: [String] = []
    public private(set) var objects: [[SIMD2<Float>]] = []
    /// Encloses walls, floors and objects; nil for an empty layout.
    public let bounds: MapBounds?

    public init(_ map: JBRoomMap) {
        for surface in map.surfaces {
            let center = surface.pose.simdPosition
            let rotation = surface.pose.simdOrientation
            let width = rotation.act(SIMD3(1, 0, 0)) * surface.size.x / 2
            if surface.kind == .floor {
                // A floor's width and height both lie in the floor plane.
                let depth = rotation.act(SIMD3(0, 1, 0)) * surface.size.y / 2
                floors.append(Self.footprint(center: center, halfAxes: width, depth))
                continue
            }
            let segment = Segment(start: Self.planar(center - width), end: Self.planar(center + width))
            switch surface.kind {
            case .wall: walls.append(segment)
            case .door: doors.append(segment)
            case .window: windows.append(segment)
            case .opening: openings.append(segment)
            case .floor, .unspecified, .UNRECOGNIZED: break
            }
        }
        for object in map.objects {
            objectNames.append(object.category.replacingOccurrences(of: "_", with: " ").capitalized)
            let rotation = object.pose.simdOrientation
            // Objects stand upright: their footprint spans local x and z.
            objects.append(Self.footprint(
                center: object.pose.simdPosition,
                halfAxes: rotation.act(SIMD3(1, 0, 0)) * object.size.x / 2,
                rotation.act(SIMD3(0, 0, 1)) * object.size.z / 2,
            ))
        }
        bounds = MapBounds(walls.flatMap { [$0.start, $0.end] } + floors.joined() + objects.joined())
    }

    static func planar(_ point: SIMD3<Float>) -> SIMD2<Float> {
        SIMD2(point.x, point.z)
    }

    private static func footprint(
        center: SIMD3<Float>,
        halfAxes first: SIMD3<Float>,
        _ second: SIMD3<Float>,
    ) -> [SIMD2<Float>] {
        [
            center - first - second,
            center + first - second,
            center + first + second,
            center - first + second,
        ].map(planar)
    }
}

/// How much of the floor a map shows around what it fits.
public enum MapFit {
    /// Metres added on every side of the fitted region.
    public static let margin: Float = 0.5
    /// Metres shown at least in each direction.
    public static let minimumSpan: Float = 4
}

/// Maps the floor plane to view points: +x to the right, +z down the screen,
/// uniform scale, centred on the fitted region.
public struct MapViewport: Equatable, Sendable {
    public let center: SIMD2<Float>
    /// Points per metre.
    public let scale: Float
    public let size: CGSize

    /// Fits `bounds` plus `margin` metres on every side, showing at least
    /// `minimumSpan` metres in each direction; without bounds, shows
    /// `minimumSpan` around the origin.
    public init(fitting bounds: MapBounds?, in size: CGSize, margin: Float, minimumSpan: Float) {
        center = bounds?.center ?? .zero
        let span = simd_max((bounds?.span ?? .zero) + 2 * margin, SIMD2(repeating: minimumSpan))
        scale = max(min(Float(size.width) / span.x, Float(size.height) / span.y), .leastNonzeroMagnitude)
        self.size = size
    }

    /// The framing every live map uses: the room when there is one, otherwise
    /// the recent `trail` and the current `position`, all as (x, z).
    public init(framing plan: RoomFloorPlan?, trail: [SIMD2<Float>], position: SIMD2<Float>?, in size: CGSize) {
        var bounds = plan?.bounds
        if bounds == nil {
            bounds = MapBounds(trail)
            if let position {
                bounds = MapBounds(
                    lower: simd_min(bounds?.lower ?? position, position),
                    upper: simd_max(bounds?.upper ?? position, position),
                )
            }
        }
        self.init(fitting: bounds, in: size, margin: MapFit.margin, minimumSpan: MapFit.minimumSpan)
    }

    public func point(for world: SIMD2<Float>) -> CGPoint {
        let offset = (world - center) * scale
        return CGPoint(x: size.width / 2 + CGFloat(offset.x), y: size.height / 2 + CGFloat(offset.y))
    }

    public func world(at point: CGPoint) -> SIMD2<Float> {
        let offset = SIMD2(Float(point.x - size.width / 2), Float(point.y - size.height / 2))
        return center + offset / scale
    }
}
