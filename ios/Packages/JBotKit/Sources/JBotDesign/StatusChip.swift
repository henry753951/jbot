import SwiftUI

/// A short status with a coloured dot on a small clear-glass capsule, for
/// state that must stay glanceable over the camera or map.
public struct StatusChip: View {
    private let title: String
    private let tone: StatusTone

    private let warning: String?
    public init(_ title: String, tone: StatusTone, warning: String? = nil) {
        self.warning = warning
        self.title = title
        self.tone = tone
    }

    public var body: some View {
        HStack(spacing: Spacing.small) {
            StatusLabel(title, tone: tone)
            if let warning {
                Divider().frame(height: 14)
                StatusLabel(warning, tone: .negative).layoutPriority(1)
            }
        }
        .font(.subheadline.weight(.semibold))
        .minimumScaleFactor(0.8)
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
