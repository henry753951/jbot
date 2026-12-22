import Foundation
import JBotContracts
import JBotSpatial
import simd

/// Display-only geometry in the saved floor's XZ frame. Compute joins and markings once per edit.
public struct FloorRoute: Equatable, Sendable {
    public enum Condition: Int, CaseIterable, Sendable {
        case clear, unknown, blocked
    }

    struct Panel: Equatable, Sendable {
        let corners: [SIMD2<Float>]
        let condition: Condition
    }

    let panels: [Panel]
    let arrows: [[SIMD2<Float>]]
    public let floorHeight: Float
    public let width: Float
    public let condition: Condition

    public init?(_ preview: JBRoutePreview, roomID: String, bounds: MapBounds?, floorHeight: Float) {
        guard !roomID.isEmpty, preview.roomID == roomID, let bounds, floorHeight.isFinite,
              (2 ... 512).contains(preview.path.count), preview.waypoints.count <= 24,
              preview.unknownSegments.count <= 512, preview.blockedSegments.count <= 512 else { return nil }
        let points = preview.path.map { SIMD2($0.x, $0.z) }
        guard points.allSatisfy({
            $0.x.isFinite && $0.y.isFinite
                && $0.x >= bounds.lower.x && $0.x <= bounds.upper.x
                && $0.y >= bounds.lower.y && $0.y <= bounds.upper.y
        }) else { return nil }
        let width = preview.bodyWidthM == 0 ? 0.18 : preview.bodyWidthM
        guard (0.01 ... 2).contains(width) else { return nil }
        self.width = width
        self.floorHeight = floorHeight
        let blocked = Set(preview.blockedSegments)
        let unknown = Set(preview.unknownSegments)
        condition = !blocked.isEmpty ? .blocked : !unknown.isEmpty || preview.bodyWidthM == 0 ? .unknown : .clear
        let radius = width / 2
        var panels: [Panel] = []
        var arrows: [[SIMD2<Float>]] = []
        let spacing = max(0.55, 3 * width)
        var nextArrow = spacing / 2
        var previousSide: SIMD2<Float>?
        var previousLength: Float = 0
        for index in 0 ..< points.count - 1 {
            let a = points[index]
            let b = points[index + 1]
            let length = simd_distance(a, b)
            guard length > 0.0001 else { continue }
            let forward = (b - a) / length
            let side = SIMD2(-forward.y, forward.x)
            var start = side * radius
            if let previousSide, let last = panels.last {
                // Only use a miter while both edges keep moving forward. At a pivot,
                // overlap flat ends instead of creating a spike or folding a quad.
                let cosine = simd_dot(previousSide, side)
                if cosine > -0.4 {
                    let join = (previousSide + side) * (radius / (1 + cosine))
                    if abs(simd_dot(join, forward)) < min(previousLength, length) * 0.49 {
                        start = join
                        panels[panels.count - 1] = Panel(
                            corners: [last.corners[0], last.corners[1], a + join, a - join],
                            condition: last.condition,
                        )
                    }
                }
            }
            let segment = UInt32(index)
            let condition: Condition = blocked.contains(segment) ? .blocked : unknown
                .contains(segment) ? .unknown : .clear
            panels.append(Panel(
                corners: [a - start, a + start, b + side * radius, b - side * radius],
                condition: condition,
            ))
            previousSide = side
            previousLength = length
            while nextArrow < length, arrows.count < 512 {
                let center = a + forward * nextArrow
                let wing = side * (radius * 0.58)
                let tip = forward * (radius * 0.32)
                arrows.append([center - wing - tip, center + tip, center + wing - tip])
                nextArrow += spacing
            }
            nextArrow -= length
        }
        guard !panels.isEmpty else { return nil }
        self.panels = panels
        self.arrows = arrows
    }
}
