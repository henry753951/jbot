import JBotSpatial
import simd
import SwiftUI

/// Homogeneous coordinates keep the camera depth until after near-plane clipping.
struct FloorProjection {
    let matrix: simd_float3x3

    init(viewport: MapViewport) {
        let origin = viewport.point(for: .zero)
        matrix = simd_float3x3([viewport.scale, 0, 0], [0, viewport.scale, 0], [Float(origin.x), Float(origin.y), 1])
    }

    init?(pose: DevicePose, floor: Float, geometry: CameraViewGeometry) {
        guard pose.tracking == .tracking, let lens = pose.lens, pose.position.y > floor,
              geometry.viewSize.width > 0, geometry.viewSize.height > 0 else { return nil }
        func view(_ x: CGFloat, _ y: CGFloat) -> SIMD2<Float> {
            let point = geometry.viewPoint(fromUpright: geometry.uprightPoint(fromSensor: CGPoint(x: x, y: y)))
            return SIMD2(Float(point.x), Float(point.y))
        }
        let center = view(0.5, 0.5)
        let x = (view(1, 0.5) - center) / tan(lens.horizontalFieldOfView / 2)
        let y = (view(0.5, 0) - center) / tan(lens.verticalFieldOfView / 2)
        let sensor = simd_float3x3(SIMD3(x, 0), SIMD3(y, 0), SIMD3(-center, -1))
        let world = simd_float3x3([1, 0, 0], [0, 0, 1], SIMD3(0, floor, 0) - pose.position)
        matrix = sensor * simd_float3x3(pose.orientation.inverse) * world
        guard matrix.determinant.isFinite, abs(matrix.determinant) > 1e-5 else { return nil }
    }

    func project(_ point: SIMD2<Float>) -> SIMD3<Float> { matrix * SIMD3(point, 1) }

    static let near: Float = 0.05

    static func clip(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> (CGPoint, CGPoint)? {
        guard a.z >= near || b.z >= near else { return nil }
        if a.z >= near, b.z >= near { return (a.screen, b.screen) }
        let crossing = a + (b - a) * ((near - a.z) / (b.z - a.z))
        return a.z < near ? (crossing.screen, b.screen) : (a.screen, crossing.screen)
    }

    /// Inverse depth varies linearly across the projected plane, even with camera roll.
    var fade: (CGPoint, CGPoint)? {
        let inverseDepth = matrix.inverse.transpose.columns.2
        let slope = SIMD2(inverseDepth.x, inverseDepth.y)
        let square = simd_length_squared(slope)
        guard square > 1e-12 else { return nil }
        func at(_ distance: Float) -> CGPoint {
            let p = slope * ((1 / distance - inverseDepth.z) / square)
            return CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
        }
        return (at(6), at(1.1))
    }
}

private extension SIMD3<Float> {
    var screen: CGPoint { CGPoint(x: CGFloat(x / z), y: CGFloat(y / z)) }
}

extension FloorRoute.Condition {
    var color: Color {
        switch self {
        case .clear: Color(red: 0.025, green: 0.42, blue: 1)
        case .unknown: Color(red: 0.12, green: 0.53, blue: 0.98)
        case .blocked: Color(red: 1, green: 0.22, blue: 0.08)
        }
    }
}

public extension FloorRoute {
    func draw(in context: inout GraphicsContext, viewport: MapViewport) {
        draw(in: &context, projection: FloorProjection(viewport: viewport), size: viewport.size)
    }

    func draw(in context: inout GraphicsContext, pose: DevicePose, geometry: CameraViewGeometry) {
        guard let projection = FloorProjection(pose: pose, floor: floorHeight, geometry: geometry) else { return }
        draw(in: &context, projection: projection, size: geometry.viewSize)
    }
}

private extension FloorRoute {
    func draw(in context: inout GraphicsContext, projection: FloorProjection, size: CGSize) {
        let fade = projection.fade
        func ink(_ color: Color, _ alpha: Double) -> GraphicsContext.Shading {
            guard let fade else { return .color(color.opacity(alpha)) }
            let gradient = Gradient(stops: [
                .init(color: color.opacity(0), location: 0),
                .init(color: color.opacity(alpha * 0.62), location: 0.32),
                .init(color: color.opacity(alpha), location: 1),
            ])
            return .linearGradient(gradient, startPoint: fade.0, endPoint: fade.1)
        }
        var fills = Array(repeating: Path(), count: Condition.allCases.count)
        var edges = Array(repeating: Path(), count: Condition.allCases.count)
        var marks = Path()
        let near = FloorProjection.near
        for panel in panels {
            let index = panel.condition.rawValue
            var previous = projection.project(panel.corners[3])
            var started = false
            for (i, corner) in panel.corners.enumerated() {
                let next = projection.project(corner)
                defer { previous = next }
                guard let (a, b) = FloorProjection.clip(previous, next) else { continue }
                if !started {
                    fills[index].move(to: a)
                    started = true
                } else if previous.z < near { fills[index].addLine(to: a) }
                fills[index].addLine(to: b)
                if i == 0 || i == 2 {
                    edges[index].move(to: a)
                    edges[index].addLine(to: b)
                }
            }
            if started { fills[index].closeSubpath() }
        }
        for arrow in arrows {
            let a = projection.project(arrow[0])
            let tip = projection.project(arrow[1])
            let b = projection.project(arrow[2])
            guard min(a.z, tip.z, b.z) >= near,
                  simd_length_squared(SIMD2(a.x, a.y) / a.z - SIMD2(b.x, b.y) / b.z) > 10 else { continue }
            marks.move(to: a.screen)
            marks.addLine(to: tip.screen)
            marks.addLine(to: b.screen)
        }
        context.clip(to: Path(CGRect(origin: .zero, size: size)))
        for condition in Condition.allCases {
            let index = condition.rawValue
            guard !fills[index].isEmpty else { continue }
            let clear = condition == .clear
            context.fill(fills[index], with: ink(condition.color, clear ? 0.58 : condition == .blocked ? 0.73 : 0.45))
            context.stroke(
                edges[index],
                with: ink(condition == .unknown ? .orange : condition.color, 0.95),
                style: StrokeStyle(lineWidth: fade == nil ? 1.5 : 3.5, lineCap: .round),
            )
            context.stroke(
                edges[index],
                with: ink(.white, 0.86),
                style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: condition == .unknown ? [4, 4] : []),
            )
        }
        context.stroke(
            marks,
            with: ink(.white, 0.94),
            style: StrokeStyle(lineWidth: fade == nil ? 1.3 : 2.7, lineCap: .round, lineJoin: .round),
        )
    }
}
