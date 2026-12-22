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
    @GestureState private var touch: CGFloat?
    @Environment(\.layoutDirection) private var direction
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
            .background { if !options.isEmpty { thumb } }
            .padding(Spacing.xSmall)
            .glassEffect(.clear, in: .capsule)
        }
        .contentShape(.rect)
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .updating($touch) { drag, position, transaction in
                    transaction.animation = nil
                    position = dragPosition(drag)
                }
                .onEnded { drag in
                    guard !options.isEmpty else { return }
                    let next = options[Int(dragPosition(drag).rounded())].value
                    if next != selection { selection = next }
                },
        )
        .overlay(alignment: .top) {
            if touch != nil, let preview = options.first(where: { $0.value == highlighted }) {
                Text(preview.title)
                    .font(.caption.weight(.semibold))
                    .fixedSize()
                    .padding(.horizontal, Spacing.medium).padding(.vertical, Spacing.small)
                    .background(.regularMaterial, in: .rect(cornerRadius: Radius.inset))
                    .offset(y: -segmentHeight - Spacing.small)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        .sensoryFeedback(.selection, trigger: highlighted)
        .modifier(HUDChrome())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var highlighted: Value {
        guard let touch, !options.isEmpty else { return selection }
        let index = min(options.count - 1, max(0, Int(touch.rounded())))
        return options[index].value
    }

    /// A press grabs the segment where it began. Keep the grab offset so the
    /// thumb never jumps to the finger or lags when the drag reverses.
    private func dragPosition(_ drag: DragGesture.Value) -> CGFloat {
        let last = CGFloat(max(0, options.count - 1))
        let start = min(last, max(0, floor((drag.startLocation.x - Spacing.xSmall) / segmentWidth)))
        let visual = min(last, max(0, start + drag.translation.width / segmentWidth))
        return direction == .rightToLeft ? last - visual : visual
    }

    private var thumb: some View {
        let selected = CGFloat(options.firstIndex { $0.value == selection } ?? 0)
        let position = touch ?? selected
        let centre = CGFloat(options.count - 1) / 2
        let offset = (position - centre) * segmentWidth * (direction == .rightToLeft ? -1 : 1)
        let pressed = touch != nil && !reduceMotion
        return Capsule()
            .fill(.clear)
            .frame(width: segmentWidth, height: segmentHeight)
            .glassEffect(.regular.tint(.accentColor), in: .capsule)
            .scaleEffect(x: pressed ? 1.1 : 1, y: pressed ? 0.91 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.27, bounce: 0.26), value: pressed)
            .offset(x: offset)
            .animation(reduceMotion ? nil : Motion.selection(reduceMotion: false), value: pressed)
            .allowsHitTesting(false)
    }

    private func segment(_ option: Option) -> some View {
        let isSelected = option.value == highlighted
        return Button {
            withAnimation(Motion.selection(reduceMotion: reduceMotion)) {
                selection = option.value
            }
        } label: {
            Label(option.title, systemImage: option.systemImage)
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .symbolVariant(isSelected ? .fill : .none)
                .contentTransition(.identity)
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: segmentWidth, height: segmentHeight)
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
