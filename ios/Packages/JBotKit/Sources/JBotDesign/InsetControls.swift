import SwiftUI

/// Icon-only button inside a glass panel, where a glass button would put glass
/// on glass. `title` is the accessibility label.
public struct InsetIconButton: View {
    private let title: LocalizedStringKey
    private let systemImage: String
    private let action: () -> Void
    @ScaledMetric(relativeTo: .footnote) private var side: CGFloat = 32

    public init(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.footnote.weight(.semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: side, height: side)
                .background(.thinMaterial, in: .circle)
                // Visually compact, but a full-size touch target.
                .contentShape(.rect.inset(by: -Spacing.small))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .modifier(HUDChrome())
    }
}

/// Compact icon-only choice inside a glass panel: a material capsule with the
/// selection on a lozenge that slides between options.
public struct InsetSegmentedPicker<Value: Hashable>: View {
    private let title: LocalizedStringKey
    private let options: [SegmentOption<Value>]
    @Binding private var selection: Value
    @Namespace private var lozenge
    @ScaledMetric(relativeTo: .footnote) private var segmentWidth: CGFloat = 36
    @ScaledMetric(relativeTo: .footnote) private var segmentHeight: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ title: LocalizedStringKey, selection: Binding<Value>, options: [SegmentOption<Value>]) {
        self.title = title
        _selection = selection
        self.options = options
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                segment(option)
            }
        }
        .padding(Spacing.xSmall / 2)
        .background(.thinMaterial, in: .capsule)
        .sensoryFeedback(.selection, trigger: selection)
        .modifier(HUDChrome())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func segment(_ option: SegmentOption<Value>) -> some View {
        let isSelected = option.value == selection
        return Button {
            withAnimation(Motion.selection(reduceMotion: reduceMotion)) {
                selection = option.value
            }
        } label: {
            Label(option.title, systemImage: option.systemImage)
                .labelStyle(.iconOnly)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: segmentWidth, height: segmentHeight)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(.background)
                            .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                            .matchedGeometryEffect(id: "lozenge", in: lozenge)
                    }
                }
                .contentShape(.rect.inset(by: -Spacing.small))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A short text choice inside a glass panel, like the Camera app's lens and
/// mode pills: a material capsule, filled when selected.
public struct InsetChip: View {
    private let title: String
    private let isSelected: Bool
    private let action: () -> Void
    @ScaledMetric(relativeTo: .footnote) private var height: CGFloat = 28

    public init(_ title: String, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Spacing.medium)
                .frame(minHeight: height)
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .background {
                    Capsule().fill(isSelected ? AnyShapeStyle(.background) : AnyShapeStyle(.thinMaterial))
                }
                .contentShape(.rect.inset(by: -Spacing.xSmall))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isSelected) { _, new in new }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .modifier(HUDChrome())
    }
}

#Preview {
    @Previewable @State var selection = 0
    HUDPanel {
        HStack(spacing: Spacing.small) {
            InsetIconButton("Follow", systemImage: "location") {}
            InsetChip("1×", isSelected: true) {}
            InsetSegmentedPicker(
                "Map Style",
                selection: $selection,
                options: [
                    .init("2D", systemImage: "view.2d", value: 0),
                    .init("3D", systemImage: "view.3d", value: 1),
                ],
            )
        }
    }
    .padding(Spacing.xLarge)
    .background(.indigo.gradient)
}
