import JBotDesign
import JBotPerception
import SwiftUI

/// Boxes, labels and confidences of the newest detections over the camera.
/// Results older than `staleAfter` are hidden, so boxes do not freeze on
/// screen when the camera stops.
struct DetectionsOverlay: View {
    /// Read here rather than by the parent, so each result redraws only this layer.
    let perception: Perception
    @State private var hiddenFrameID: UInt64?

    private static let staleAfter = Duration.seconds(1)

    var body: some View {
        let detections = perception.latest
        Canvas { context, size in
            guard let detections, detections.frameID != hiddenFrameID else { return }
            for object in detections.objects {
                draw(object, at: detections.viewRect(of: object, in: size), in: &context, size: size)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(Text("Detected objects"))
        .accessibilityValue(Text(summary(of: detections)))
        .task(id: detections?.frameID) {
            guard let frameID = detections?.frameID else { return }
            do {
                try await Task.sleep(for: Self.staleAfter)
                hiddenFrameID = frameID
            } catch {}
        }
    }

    private func draw(
        _ object: DetectedObject,
        at rect: CGRect,
        in context: inout GraphicsContext,
        size viewSize: CGSize,
    ) {
        let color = Self.color(for: object.classID)
        context.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(color), lineWidth: 2)
        let label = context.resolve(
            Text("\(object.label) \(Int((object.confidence * 100).rounded()))%")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white),
        )
        let size = label.measure(in: CGSize(width: max(rect.width, 160), height: 40))
        // Above the box, or inside it when the box touches the top of the view;
        // kept on screen where the box runs past the cropped edges.
        let y = rect.minY - size.height - 4 >= 0 ? rect.minY - size.height - 4 : max(rect.minY, 0)
        let x = min(max(rect.minX, 0), max(viewSize.width - size.width - 8, 0))
        let background = CGRect(x: x, y: y, width: size.width + 8, height: size.height + 4)
        context.fill(Path(roundedRect: background, cornerRadius: 4), with: .color(color))
        context.draw(label, at: CGPoint(x: background.minX + 4, y: background.minY + 2), anchor: .topLeading)
    }

    private func summary(of detections: FrameDetections?) -> String {
        guard let detections, detections.frameID != hiddenFrameID, !detections.objects.isEmpty else {
            return String(localized: "None")
        }
        return detections.objects.map(\.label)
            .formatted(.list(type: .and))
    }

    /// A fixed colour per class, so a class keeps its colour from frame to frame.
    private static func color(for classID: Int) -> Color {
        let palette: [Color] = [.red, .orange, .yellow, .green, .mint, .teal, .cyan, .blue, .indigo, .purple, .pink]
        return palette[abs(classID) % palette.count]
    }
}

/// Rate and latency of the running detector, small, over the camera.
struct DetectionReadout: View {
    let perception: Perception

    var body: some View {
        Group {
            if let stats = perception.stats {
                Text(verbatim: """
                \(backendTitle) · \(stats.framesPerSecond.formatted(.number.precision(.fractionLength(1)))) fps · \
                \(Self.milliseconds(stats.latency)) ms · model \(Self.milliseconds(stats.inferenceTime)) ms
                """)
            } else if perception.isLoadingModel {
                Text("Loading model…")
            } else {
                Text("Waiting for detections…")
            }
        }
        .font(.caption.monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, Spacing.medium)
        .padding(.vertical, Spacing.xSmall)
        .glassEffect(.clear, in: .capsule)
        .hudChrome()
        .accessibilityElement(children: .combine)
    }

    private var backendTitle: String {
        switch perception.options.backend {
        case .off: String(localized: "Off")
        case .onDevice: String(localized: "On-device")
        case .remote: String(localized: "Server")
        }
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        Int((duration / .milliseconds(1)).rounded())
    }
}
