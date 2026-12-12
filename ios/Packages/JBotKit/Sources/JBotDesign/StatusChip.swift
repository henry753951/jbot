import SwiftUI

/// A short status with a coloured dot on a small clear-glass capsule, for
/// state that must stay glanceable over the camera or map.
public struct StatusChip: View {
    private let title: String
    private let tone: StatusTone

    public init(_ title: String, tone: StatusTone) {
        self.title = title
        self.tone = tone
    }

    public var body: some View {
        StatusLabel(title, tone: tone)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, Spacing.medium)
            .padding(.vertical, Spacing.small)
            .glassEffect(.clear, in: .capsule)
            .modifier(HUDChrome())
    }
}

#Preview {
    VStack(spacing: Spacing.large) {
        StatusChip("Living Room", tone: .positive)
        StatusChip("Locating…", tone: .pending)
        StatusChip("No Map", tone: .neutral)
    }
    .padding(Spacing.xLarge)
    .background(.teal.gradient)
}
