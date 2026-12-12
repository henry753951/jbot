import SwiftUI

/// One choice of a segmented picker: its value, and the title VoiceOver reads
/// for the icon shown.
public struct SegmentOption<Value: Hashable>: Identifiable {
    public let value: Value
    public let title: LocalizedStringKey
    public let systemImage: String

    public var id: Value {
        value
    }

    public init(_ title: LocalizedStringKey, systemImage: String, value: Value) {
        self.value = value
        self.title = title
        self.systemImage = systemImage
    }
}

/// Compact icon-only choice between a few values: a clear glass capsule with the
/// selection on an accent-tinted glass lozenge that slides between options.
public struct GlassSegmentedPicker<Value: Hashable>: View {
    public typealias Option = SegmentOption<Value>

    private let title: LocalizedStringKey
    private let options: [Option]
    @Binding private var selection: Value
    @Namespace private var lozenge
    @ScaledMetric(relativeTo: .body) private var segmentWidth: CGFloat = 48
    @ScaledMetric(relativeTo: .body) private var segmentHeight: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ title: LocalizedStringKey, selection: Binding<Value>, options: [Option]) {
        self.title = title
        _selection = selection
        self.options = options
    }

    public var body: some View {
        GlassEffectContainer {
            HStack(spacing: 0) {
                ForEach(options) { option in
                    segment(option)
                }
            }
            .padding(Spacing.xSmall)
            .glassEffect(.clear.interactive(), in: .capsule)
        }
        .sensoryFeedback(.selection, trigger: selection)
        .modifier(HUDChrome())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func segment(_ option: Option) -> some View {
        let isSelected = option.value == selection
        return Button {
            withAnimation(Motion.selection(reduceMotion: reduceMotion)) {
                selection = option.value
            }
        } label: {
            Label(option.title, systemImage: option.systemImage)
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .symbolVariant(isSelected ? .fill : .none)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: segmentWidth, height: segmentHeight)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(.clear)
                            .glassEffect(.regular.tint(.accentColor), in: .capsule)
                            .matchedGeometryEffect(id: "lozenge", in: lozenge)
                    }
                }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview {
    @Previewable @State var selection = 0
    GlassSegmentedPicker(
        "Layout",
        selection: $selection,
        options: [
            .init("Camera", systemImage: "camera", value: 0),
            .init("Map", systemImage: "map", value: 1),
            .init("HUD", systemImage: "viewfinder", value: 2),
        ],
    )
    .padding(Spacing.xLarge)
    .background(.indigo.gradient)
    .preferredColorScheme(.dark)
}
