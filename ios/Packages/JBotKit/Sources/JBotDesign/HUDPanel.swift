import SwiftUI

/// Floating Liquid Glass container for content laid over the camera or map.
/// `isInteractive` makes the glass react to touches, for a panel that is
/// tappable as a whole but holds its own controls, so it cannot be a button.
public struct HUDPanel<Content: View>: View {
    private let padding: CGFloat
    private let isInteractive: Bool
    private let content: Content

    public init(padding: CGFloat = Spacing.large, isInteractive: Bool = false, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.isInteractive = isInteractive
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .glassEffect(
                isInteractive ? .regular.interactive() : .regular,
                in: .rect(cornerRadius: Radius.panel, style: .continuous),
            )
            .modifier(HUDChrome())
    }
}

/// A tappable `HUDPanel`: the glass reacts to touches. Clip content to
/// `Radius.panel - padding` so it follows the tile's corners.
public struct HUDPanelButtonStyle: ButtonStyle {
    private let padding: CGFloat

    public init(padding: CGFloat = Spacing.large) {
        self.padding = padding
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(padding)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Radius.panel, style: .continuous))
            .modifier(HUDChrome())
    }
}

public extension ButtonStyle where Self == HUDPanelButtonStyle {
    static var hudPanel: HUDPanelButtonStyle {
        HUDPanelButtonStyle()
    }

    static func hudPanel(padding: CGFloat) -> HUDPanelButtonStyle {
        HUDPanelButtonStyle(padding: padding)
    }
}

#Preview {
    VStack(spacing: Spacing.large) {
        HUDPanel {
            Label("Tracking", systemImage: "location.fill")
        }
        Button {} label: {
            Label("Tap me", systemImage: "hand.tap")
        }
        .buttonStyle(.hudPanel)
    }
    .padding(Spacing.xLarge)
    .background(.teal.gradient)
    .preferredColorScheme(.dark)
}
