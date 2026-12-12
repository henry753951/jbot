import SwiftUI

/// Full-height glass panel attached to the leading screen edge, with only its
/// trailing corners rounded. The glass runs under the status bar and home
/// indicator; `content` stays inside the safe area.
public struct EdgePanel<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .padding(.horizontal, Spacing.xLarge)
            .padding(.vertical, Spacing.large)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                Color.clear
                    .glassEffect(.regular, in: shape)
                    .ignoresSafeArea()
            }
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            bottomTrailingRadius: Radius.screen,
            topTrailingRadius: Radius.screen,
            style: .continuous,
        )
    }
}
