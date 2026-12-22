import JBotDesign
import JBotMap
import JBotSpatial
import simd
import SwiftUI

/// Top-down view of the room frame: x to the right, +z down the screen. With a
/// room layout the view fits the room and the layout is drawn once per size;
/// without one it fits the recent trail. Only the pose layer redraws per sample.
struct LiveRoomMap: View {
    let model: HomeModel

    var body: some View {
        ZStack {
            FloorPlanLayer(plan: model.room?.plan)
            if let plan = model.room?.plan, let route = model.route {
                Canvas { context, size in
                    let viewport = MapViewport(framing: plan, trail: [], position: nil, in: size)
                    route.draw(in: &context, viewport: viewport)
                }
                .accessibilityLabel("Route preview")
            }
            PoseLayer(model: model)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Reads only the floor plan, so pose updates never re-run its drawing.
private struct FloorPlanLayer: View {
    let plan: RoomFloorPlan?

    var body: some View {
        if let plan {
            Canvas { context, size in
                let viewport = MapViewport(framing: plan, trail: [], position: nil, in: size)
                drawGrid(in: &context, viewport: viewport, size: size)
                draw(plan, in: &context, viewport: viewport)
            }
            .accessibilityHidden(true)
        }
    }

    private func draw(_ plan: RoomFloorPlan, in context: inout GraphicsContext, viewport: MapViewport) {
        for floor in plan.floors {
            context.fill(polygon(floor, viewport), with: .color(.primary.opacity(MapInk.floor)))
        }
        var occupied: [CGRect] = []
        for (object, name) in zip(plan.objects, plan.objectNames) {
            let shape = polygon(object, viewport)
            context.fill(shape, with: .color(.primary.opacity(MapInk.object)))
            context.stroke(shape, with: .color(.primary.opacity(MapInk.objectEdge)), lineWidth: 1)
            guard context.clipBoundingRect.width > 250, !name.isEmpty else { continue }
            let label = context.resolve(Text(name).font(.caption2.weight(.medium)))
            let size = label.measure(in: CGSize(width: 160, height: 30))
            let bounds = shape.boundingRect
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let rect = CGRect(
                x: center.x - size.width / 2,
                y: center.y - size.height / 2,
                width: size.width,
                height: size.height,
            )
            guard !occupied.contains(where: { $0.intersects(rect) }) else { continue }
            occupied.append(rect.insetBy(dx: -4, dy: -3))
            context.draw(label, at: center)
        }
        context.stroke(
            segments(plan.walls, viewport),
            with: .color(.primary.opacity(MapInk.wall)),
            style: StrokeStyle(lineWidth: 3, lineCap: .round),
        )
        // Openings cut the wall; doors and windows then mark the gap.
        var cut = context
        cut.blendMode = .destinationOut
        cut.stroke(
            segments(plan.doors + plan.openings + plan.windows, viewport),
            with: .color(.black),
            style: StrokeStyle(lineWidth: 5),
        )
        context.stroke(segments(plan.windows, viewport), with: .color(.primary.opacity(MapInk.opening)), lineWidth: 1)
        context.stroke(
            segments(plan.doors, viewport),
            with: .color(.primary.opacity(MapInk.opening)),
            style: StrokeStyle(lineWidth: 1, dash: [3, 3]),
        )
    }

    private func polygon(_ points: [SIMD2<Float>], _ viewport: MapViewport) -> Path {
        Path { path in
            path.addLines(points.map(viewport.point(for:)))
            path.closeSubpath()
        }
    }

    private func segments(_ segments: [RoomFloorPlan.Segment], _ viewport: MapViewport) -> Path {
        Path { path in
            for segment in segments {
                path.move(to: viewport.point(for: segment.start))
                path.addLine(to: viewport.point(for: segment.end))
            }
        }
    }
}

/// The device, its heading and the trail; reads the pose in its own body.
private struct PoseLayer: View {
    let model: HomeModel

    var body: some View {
        let pose = model.pose
        let trail = model.trail
        let plan = model.room?.plan
        Canvas { context, size in
            let position = pose.map { SIMD2($0.position.x, $0.position.z) }
            let viewport = MapViewport(framing: plan, trail: trail, position: position, in: size)
            if plan == nil {
                drawGrid(in: &context, viewport: viewport, size: size)
            }
            drawTrail(trail, in: &context, viewport: viewport)
            if let pose {
                drawDevice(pose, in: &context, viewport: viewport)
            }
        }
        .accessibilityLabel(Text("Map"))
        .accessibilityValue(Text(mapPose: pose))
    }

    private func drawTrail(_ trail: [SIMD2<Float>], in context: inout GraphicsContext, viewport: MapViewport) {
        guard let first = trail.first else { return }
        var path = Path()
        path.move(to: viewport.point(for: first))
        for point in trail.dropFirst() {
            path.addLine(to: viewport.point(for: point))
        }
        context.stroke(
            path,
            with: .color(.primary.opacity(MapInk.trail)),
            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round),
        )
    }

    private func drawDevice(_ pose: DevicePose, in context: inout GraphicsContext, viewport: MapViewport) {
        let center = viewport.point(for: SIMD2(pose.position.x, pose.position.z))
        let heading = pose.planarHeading
        let angle = Angle(radians: Double(atan2(heading.y, heading.x)))

        var cone = Path()
        cone.move(to: .zero)
        // The same field of view the 3D map's camera glyph shows, flattened onto the floor.
        let spread = Angle(radians: Double(CameraFrustum(lens: pose.lens).planarHalfSpread(pose: pose)))
        cone.addArc(center: .zero, radius: 44, startAngle: -spread, endAngle: spread, clockwise: false)
        cone.closeSubpath()
        let coneShading = GraphicsContext.Shading.radialGradient(
            Gradient(colors: [.accentColor.opacity(0.35), .accentColor.opacity(0)]),
            center: .zero,
            startRadius: 0,
            endRadius: 44,
        )

        var arrow = Path()
        arrow.move(to: CGPoint(x: 11, y: 0))
        arrow.addLine(to: CGPoint(x: -7, y: 8))
        arrow.addLine(to: CGPoint(x: -3, y: 0))
        arrow.addLine(to: CGPoint(x: -7, y: -8))
        arrow.closeSubpath()

        var device = context
        device.translateBy(x: center.x, y: center.y)
        device.rotate(by: angle)
        device.fill(cone, with: coneShading)
        device.fill(arrow, with: .color(.accentColor))
        device.stroke(arrow, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
    }
}

private func drawGrid(in context: inout GraphicsContext, viewport: MapViewport, size: CGSize) {
    guard size.width > 0, size.height > 0 else { return }
    let topLeft = viewport.world(at: .zero)
    let bottomRight = viewport.world(at: CGPoint(x: size.width, y: size.height))
    guard topLeft.x.isFinite, bottomRight.x.isFinite, topLeft.y.isFinite, bottomRight.y.isFinite else { return }
    var grid = Path()
    for x in Int(topLeft.x.rounded(.down)) ... Int(bottomRight.x.rounded(.up)) {
        let screenX = viewport.point(for: SIMD2(Float(x), 0)).x
        grid.move(to: CGPoint(x: screenX, y: 0))
        grid.addLine(to: CGPoint(x: screenX, y: size.height))
    }
    for z in Int(topLeft.y.rounded(.down)) ... Int(bottomRight.y.rounded(.up)) {
        let screenY = viewport.point(for: SIMD2(0, Float(z))).y
        grid.move(to: CGPoint(x: 0, y: screenY))
        grid.addLine(to: CGPoint(x: size.width, y: screenY))
    }
    context.stroke(grid, with: .color(.primary.opacity(MapInk.grid)), lineWidth: 1)
}
