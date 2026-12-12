import SwiftUI

public extension View {
    /// Pushes this view back like a card in a stack while it presents a sheet:
    /// scaled down, rounded, lowered and dimmed over black. Apply it to the
    /// presenting screen with the sheet's presentation state. Under Reduce
    /// Motion it only dims.
    func recedesWhenPresenting(_ isPresenting: Bool) -> some View {
        modifier(Recede(isReceded: isPresenting))
    }
}

private struct Recede: ViewModifier {
    let isReceded: Bool
    /// Layout before receding; UIKit drops the presenter's top inset while a
    /// sheet is up, so the card would otherwise sink behind the sheet.
    @State private var layout = Layout()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let scale: CGFloat = 0.93

    func body(content: Content) -> some View {
        let moves = isReceded && !reduceMotion
        let lift = layout.lift(scale: scale)
        content
            .overlay {
                Color.black
                    .opacity(isReceded ? 0.25 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            // Rounds the card by covering its corners rather than masking it: a
            // mask keeps its last frame across the sheet's safe-area changes and
            // left a hard edge above the home indicator after dismissal. At rest
            // the matte is empty and transparent, so the modifier draws nothing.
            .overlay {
                CornerMatte(cornerRadius: moves ? Radius.screen : 0)
                    .fill(.black, style: FillStyle(eoFill: true))
                    .opacity(moves ? 1 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            // Render-only: as geometry effects, scale and offset would change the
            // content's safe area and cut off its full-bleed layers.
            .visualEffect { content, _ in
                content
                    .scaleEffect(moves ? scale : 1)
                    .offset(y: moves ? lift : 0)
            }
            .background {
                Color.black
                    .ignoresSafeArea()
            }
            .animation(Motion.panel(reduceMotion: reduceMotion), value: isReceded)
            .onGeometryChange(for: Layout.self) { proxy in
                Layout(height: proxy.size.height, top: proxy.safeAreaInsets.top, bottom: proxy.safeAreaInsets.bottom)
            } action: { measured in
                if !isReceded { layout = measured }
            }
    }
}

private struct Layout: Equatable {
    var height: CGFloat = 0
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    /// Moves the card scaled about its safe-area centre so its top peeks out
    /// above the sheet, halfway down the top inset (clear of the camera housing).
    func lift(scale: CGFloat) -> CGFloat {
        let screen = height + top + bottom
        let target = screen * (1 - scale) / 2 + top / 2
        let current = top + height * (1 - scale) / 2
        return target - current
    }
}

/// The bounds minus a continuous rounded rectangle: just the four corners.
private struct CornerMatte: Shape {
    var cornerRadius: CGFloat

    var animatableData: CGFloat {
        get { cornerRadius }
        set { cornerRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard cornerRadius > 0 else { return Path() }
        var path = Path(rect)
        path.addPath(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect))
        return path
    }
}
