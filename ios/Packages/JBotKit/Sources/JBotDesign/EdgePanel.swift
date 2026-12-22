import SwiftUI

/// Screen-wide backdrop. Only the materials extend outside the safe area.
public struct EdgePanel<Content: View>: View {
    private let reveal: CGFloat
    private let anchor: CGFloat
    private let bend: CGFloat
    private let content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(reveal: CGFloat, anchor: CGFloat, bend: CGFloat, @ViewBuilder content: () -> Content) {
        self.reveal = reveal
        self.anchor = anchor
        self.bend = bend
        self.content = content()
    }

    public var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing
            let offset = (reveal - 1) * width
            content
                .padding(.horizontal, Spacing.xLarge)
                .padding(.vertical, Spacing.medium)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .offset(x: reduceMotion ? 0 : offset)
                .background {
                    backdrop
                        .clipShape(RevealEdge(
                            progress: reduceMotion ? 1 : reveal,
                            anchor: (geometry.safeAreaInsets.top + anchor * geometry.size.height) / max(
                                1,
                                geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom,
                            ),
                            bend: bend,
                        ))
                        .ignoresSafeArea()
                }
                .opacity(reduceMotion ? reveal : 1)
        }
    }

    @ViewBuilder private var backdrop: some View {
        if reduceTransparency {
            Color(uiColor: .systemGroupedBackground)
        } else {
            let progress = reduceMotion ? 1 : reveal
            ZStack {
                PanelBlur(progress: progress)
                LinearGradient(
                    colors: [.black.opacity(0.46), .black.opacity(0.27), .black.opacity(0.14)],
                    startPoint: UnitPoint(x: 0, y: 0.5),
                    endPoint: UnitPoint(x: 1, y: 0.5),
                )
            }
        }
    }
}

/// Scrub the actual blur instead of fading a finished material over a sharp image.
private struct PanelBlur: View, Animatable {
    nonisolated var progress: CGFloat
    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        if progress > 0 {
            let intensity = 0.35 + 0.65 * min(progress, 1)
            // Keep a live blur under the whole panel. Only the second pass
            // tapers away, so the right edge never exposes the sharp feed.
            LiveBlur(intensity: intensity, style: .systemUltraThinMaterialDark)
            LiveBlur(intensity: intensity, style: .systemMaterialDark)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.08),
                            .init(color: .black.opacity(0.82), location: 0.42),
                            .init(color: .clear, location: 0.96),
                        ],
                        startPoint: UnitPoint(x: 0, y: 0.5),
                        endPoint: UnitPoint(x: 1, y: 0.5),
                    )
                }
        }
    }
}

private struct LiveBlur: UIViewRepresentable {
    let intensity: CGFloat
    let style: UIBlurEffect.Style

    @MainActor final class Coordinator {
        var animator: UIViewPropertyAnimator?
        var startsBlurred = false
        let blur: UIBlurEffect

        init(style: UIBlurEffect.Style) { blur = UIBlurEffect(style: style) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(style: style) }

    func makeUIView(context _: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        let state = context.coordinator
        // Settle into a static effect. Leaving the animator paused keeps UIKit
        // busy during subsequent button presses and sheet transitions.
        if intensity >= 1 {
            if let animator = state.animator {
                animator.stopAnimation(false)
                animator.finishAnimation(at: state.startsBlurred ? .start : .end)
                state.animator = nil
            } else if !state.startsBlurred {
                view.effect = state.blur
            }
            state.startsBlurred = true
            return
        }
        if state.animator == nil {
            let target = state.startsBlurred ? nil : state.blur
            let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { view.effect = target }
            animator.pauseAnimation()
            state.animator = animator
        }
        state.animator?.fractionComplete = state.startsBlurred ? 1 - intensity : intensity
    }

    static func dismantleUIView(_: UIVisualEffectView, coordinator: Coordinator) {
        coordinator.animator?.stopAnimation(true)
        coordinator.animator = nil
    }
}

private struct RevealEdge: Shape {
    var progress: CGFloat
    var anchor: CGFloat
    var bend: CGFloat

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(progress, AnimatablePair(anchor, bend)) }
        set {
            progress = newValue.first
            anchor = newValue.second.first
            bend = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard progress > 0 else { return Path() }
        guard progress < 1 else { return Path(rect) }
        let height = rect.height
        let y = height * min(max(anchor, 0.12), 0.88)
        // Zero slope at both limits, even when the pan reverses at speed.
        let taper = sin(.pi * progress)
        let amplitude = min(rect.width * 0.14, 66) * taper * taper
        let bow = amplitude * bend
        let edge = rect.width * progress + (1.32 * amplitude - bow) / 2
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x, y: rect.minY + y)
        }
        return Path { path in
            path.move(to: point(0, 0))
            path.addLine(to: point(edge, 0))
            path.addCurve(
                to: point(edge + bow, y),
                control1: point(edge, y * 0.52),
                control2: point(edge + bow, y * 0.55),
            )
            path.addCurve(
                to: point(edge, height),
                control1: point(edge + bow, y + (height - y) * 0.45),
                control2: point(edge, y + (height - y) * 0.48),
            )
            path.addLine(to: point(0, height))
            path.closeSubpath()
        }
    }
}
