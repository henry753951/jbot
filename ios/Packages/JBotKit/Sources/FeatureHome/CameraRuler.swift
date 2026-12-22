import JBotDesign
import SwiftUI

/// The ticks follow the finger. Keep the gesture origin stable across hardware
/// readbacks and rate-limit hardware changes independently from drawing.
struct CameraRuler: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: (Double) -> String
    let accessibilityTitle: LocalizedStringKey
    let step: Double
    let reset: Double
    @State private var detent = 0
    @State private var start: Double?
    @State private var draft: Double?
    @State private var lastApply: ContinuousClock.Instant = .now
    @GestureState private var dragging = false

    private var pitch: Double { step >= 1 ? 42 : step >= 0.3 ? 18 : 10 }
    private func bounded(_ number: Double) -> Double {
        min(range.upperBound, max(range.lowerBound, number))
    }

    var body: some View {
        let current = bounded(draft ?? value)
        VStack(spacing: Spacing.xSmall) {
            Text(label(current))
                .font(.title3.weight(.semibold).monospacedDigit())
                .contentTransition(.numericText())
                .padding(.horizontal, Spacing.medium).padding(.vertical, Spacing.xSmall)
            Canvas { context, size in
                let center = size.width / 2
                let middle = Int((current / step).rounded())
                let count = Int(center / pitch) + 1
                for i in (middle - count) ... (middle + count) {
                    let tick = Double(i) * step
                    guard range.contains(tick) else { continue }
                    let x = center + (Double(i) - current / step) * pitch
                    let height: CGFloat = i.isMultiple(of: step > 0.3 ? 3 : 5) ? 20 : 10
                    context.fill(
                        Path(
                            roundedRect: CGRect(x: x - 0.75, y: (size.height - height) / 2, width: 1.5, height: height),
                            cornerRadius: 1,
                        ),
                        with: .color(.primary.opacity(0.85 * max(0, 1 - pow(abs(x - center) / max(center, 1), 2)))),
                    )
                }
                context.fill(
                    Path(
                        roundedRect: CGRect(x: center - 1.5, y: 6, width: 3, height: size.height - 12),
                        cornerRadius: 1.5,
                    ),
                    with: .color(.accentColor),
                )
            }
            .frame(height: 44)
            .padding(.horizontal, Spacing.medium)
            .clipped()
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 3)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { drag in
                    if start == nil { start = current }
                    let raw = (start ?? current) - drag.translation.width / pitch * step
                    let next = bounded((raw / step).rounded() * step)
                    // Hysteresis prevents jitter near a half step from repeatedly
                    // firing a detent. Never trigger on hardware readback.
                    guard abs(raw - current) >= 0.58 * step || raw <= range.lowerBound || raw >= range.upperBound
                    else { return }
                    if (next / step).rounded() != (current / step).rounded() { detent += 1 }
                    draft = next
                    if ContinuousClock.now - lastApply >= .milliseconds(100), next != value {
                        value = next
                        lastApply = .now
                    }
                }
                .onEnded { _ in
                    if let draft { value = draft }
                    start = nil
                    draft = nil
                },
        )
        .onChange(of: dragging) { _, active in
            if !active { start = nil; draft = nil }
        }
        .onTapGesture(count: 2) { value = bounded(reset) }
        .sensoryFeedback(.selection, trigger: detent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityTitle))
        .accessibilityValue(Text(label(current)))
        .accessibilityHint("Swipe horizontally to adjust. Double tap to reset.")
        .accessibilityAdjustableAction { direction in
            value = bounded(current + (direction == .increment ? step : -step))
        }
        .accessibilityAction(named: Text("Reset")) { value = bounded(reset) }
    }
}
