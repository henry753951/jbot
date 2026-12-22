import JBotDesign
import JBotPerception
import JBotSpatial
import SwiftUI

struct CameraControlsPanel: View {
    let spatial: any SpatialSession
    let camera: any CameraControl
    let perception: Perception
    @Binding var showsReadout: Bool
    @Binding var showsDepthDistance: Bool
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var underline
    @State private var parameter = CameraParameter.exposure

    var body: some View {
        VStack(spacing: Spacing.medium) {
            if let note = camera.tuningNote ?? camera.modeUnavailableReason {
                Text(note).font(.caption).padding(Spacing.small).background(.regularMaterial, in: Capsule())
            }
            HStack(spacing: Spacing.small) {
                Menu {
                    Picker(
                        "Object Detection",
                        selection: Binding(get: { perception.options.backend }, set: perception.select),
                    ) {
                        Text("Off").tag(InferenceBackend.off)
                        Text("iPhone").tag(InferenceBackend.onDevice)
                            .disabled(perception.onDeviceUnavailableReason != nil)
                        Text("Server · send images").tag(InferenceBackend.remote)
                            .disabled(perception.serverUnavailableReason != nil)
                    }
                    if let reason = perception.onDeviceUnavailableReason { Text(reason) }
                    if let reason = perception.serverUnavailableReason { Text(reason) }
                    Toggle("Detection Stats", isOn: $showsReadout)
                } label: {
                    HStack(spacing: Spacing.xSmall) {
                        Text("Detection")
                        Text(backendTitle).bold()
                            .foregroundStyle(perception.options.backend == .off ? Color.primary : Color.accentColor)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
                }.foregroundStyle(.primary)
                if camera.mode == .tracking, spatial.supportsDepth {
                    Divider().frame(height: 16)
                    Button { spatial.depthEnabled.toggle() } label: {
                        ViewThatFits(in: .horizontal) {
                            Label("Depth", systemImage: "cube.transparent").fixedSize()
                            Image(systemName: "cube.transparent").frame(minWidth: 44)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(spatial.depthEnabled ? Color.accentColor : Color.primary)
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Depth")
                    .accessibilityValue(spatial.depthEnabled ? Text("On") : Text("Off"))
                    .accessibilityHint("Show the depth mesh and share surface samples with connected map viewers.")
                    if spatial.depthEnabled {
                        Button { showsDepthDistance.toggle() } label: {
                            Image(systemName: "ruler")
                                .font(.body.weight(.medium))
                                .foregroundStyle(showsDepthDistance ? Color.accentColor : Color.primary)
                                .frame(width: 44, height: 44)
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Centre distance")
                        .accessibilityValue(showsDepthDistance ? Text("On") : Text("Off"))
                        .accessibilityHint("Show the distance in metres at the centre of the image.")
                        .sensoryFeedback(.selection, trigger: showsDepthDistance)
                        .transition(.opacity)
                    }
                }
                Spacer(minLength: 0)
                GlassIconButton("Done", systemImage: "checkmark", action: onClose)
            }
            ZStack {
                if shownParameter == .mode {
                    modeRow
                } else {
                    ParameterControl(camera: camera, parameter: shownParameter)
                        .id(shownParameter)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .frame(minHeight: 82)
            .animation(Motion.selection(reduceMotion: reduceMotion), value: shownParameter)
            ChipStrip(spacing: Spacing.small) {
                ForEach(parameters) { option in
                    Button { withAnimation(Motion.selection(reduceMotion: reduceMotion)) { parameter = option }
                    } label: {
                        Text(option.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(option == shownParameter ? Color.accentColor : Color.primary.opacity(0.85))
                            .padding(.horizontal, Spacing.small)
                            .frame(minHeight: 44)
                            .overlay(alignment: .bottom) {
                                if option == shownParameter {
                                    Capsule().fill(Color.accentColor).frame(width: 18, height: 3)
                                        .matchedGeometryEffect(id: "active", in: underline)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option == shownParameter ? .isSelected : [])
                }
            }
        }
        .sensoryFeedback(.selection, trigger: parameter)
        .sensoryFeedback(.selection, trigger: spatial.depthEnabled)
        .animation(Motion.selection(reduceMotion: reduceMotion), value: spatial.depthEnabled)
        .animation(Motion.selection(reduceMotion: reduceMotion), value: camera.mode)
        .padding(.horizontal, Spacing.small)
        .frame(maxWidth: 480)
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity)
    }

    private var backendTitle: String {
        switch perception.options.backend {
        case .off: String(localized: "Off")
        case .onDevice: String(localized: "iPhone")
        case .remote: String(localized: "Server")
        }
    }

    private var modeRow: some View {
        HStack(spacing: Spacing.small) {
            InsetSegmentedPicker(
                "Camera Mode",
                selection: Binding { camera.mode } set: { mode in Task { await camera.setMode(mode) } },
                options: [
                    .init("Tracking", systemImage: "location.viewfinder", value: CameraMode.tracking),
                    .init("Camera", systemImage: "camera", value: CameraMode.camera),
                ],
            )
            .disabled(camera.isSwitchingMode || camera.modeUnavailableReason != nil)
            if camera.isSwitchingMode {
                ProgressView()
                    .controlSize(.small)
            } else if camera.mode == .camera {
                ChipStrip(spacing: Spacing.xSmall) {
                    ForEach(camera.capabilities.lenses) { lens in
                        InsetChip(lens.title, isSelected: lens.id == selectedLensID) {
                            camera.settings.capture.lensID = lens.id
                        }
                        .accessibilityLabel(Text(
                            lens
                                .isVirtual ? "\(lens.title) lens, switches automatically" : "\(lens.title) lens",
                        ))
                    }
                }
            } else {
                Text("Tracking is active")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var selectedLensID: String? {
        camera.settings.capture.lensID ?? camera.capabilities.lenses.first { !$0.isVirtual && $0.title == "1×" }?.id
    }

    private var parameters: [CameraParameter] {
        CameraParameter.allCases.filter { $0.isAvailable(on: camera) }
    }

    private var shownParameter: CameraParameter {
        parameters.contains(parameter) ? parameter : parameters.first ?? .format
    }
}

enum CameraParameter: CaseIterable, Identifiable {
    case exposure
    case shutter
    case whiteBalance
    case mode
    case format
    case hdr
    case focus
    case zoom
    case stabilization

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .mode: String(localized: "Mode")
        case .format: String(localized: "Format")
        case .hdr: String(localized: "HDR")
        case .exposure: String(localized: "Exposure")
        case .shutter: String(localized: "Shutter")
        case .whiteBalance: String(localized: "WB")
        case .focus: String(localized: "Focus")
        case .zoom: String(localized: "Zoom")
        case .stabilization: String(localized: "Stabilize")
        }
    }

    @MainActor
    func isAvailable(on camera: any CameraControl) -> Bool {
        let capabilities = camera.capabilities
        let isTracking = camera.mode == .tracking
        let tuning = isTracking ? capabilities.trackingTuning : capabilities.captureTuning
        switch self {
        case .mode: return true
        case .format: return !(isTracking ? capabilities.trackingFormats : capabilities.captureFormats).isEmpty
        case .hdr: return isTracking && capabilities.trackingFormats.contains(where: \.supportsHDR)
        case .exposure: return tuning != nil
        case .shutter: return tuning.map { $0.shutterPriority != .unavailable } ?? false
        case .whiteBalance: return tuning?.lockedWhiteBalance ?? false
        case .focus: return tuning?.lockedFocus ?? false
        case .zoom: return !isTracking && capabilities.zoom.upperBound > capabilities.zoom.lowerBound
        case .stabilization: return !isTracking && capabilities.supportsLowLatencyStabilization
        }
    }
}

/// The control for one parameter, editing the settings of the current mode.
private struct ParameterControl: View {
    let camera: any CameraControl
    let parameter: CameraParameter

    var body: some View {
        switch parameter {
        case .mode: EmptyView()
        case .format: formatChips
        case .hdr: toggle("HDR Video", isOn: \.tracking.hdr)
        case .exposure: exposureSlider
        case .shutter: shutterControl
        case .whiteBalance: whiteBalanceChips
        case .focus: focusControl
        case .zoom: zoomSlider
        case .stabilization: toggle("Low-Latency Stabilization", isOn: \.capture.stabilizes)
        }
    }

    private var tuningPath: WritableKeyPath<CameraSettings, ImageTuning> {
        camera.mode == .tracking ? \.tracking.tuning : \.capture.tuning
    }

    private var tuning: TuningCapabilities? {
        camera.mode == .tracking ? camera.capabilities.trackingTuning : camera.capabilities.captureTuning
    }

    private func binding<Value>(_ path: WritableKeyPath<CameraSettings, Value>) -> Binding<Value> {
        Binding { camera.settings[keyPath: path] } set: { camera.settings[keyPath: path] = $0 }
    }

    private func toggle(_ title: LocalizedStringKey, isOn path: WritableKeyPath<CameraSettings, Bool>) -> some View {
        Toggle(title, isOn: binding(path))
            .font(.footnote.weight(.semibold))
    }

    private var formatChips: some View {
        let isTracking = camera.mode == .tracking
        let formats = isTracking ? camera.capabilities.trackingFormats : camera.capabilities.captureFormats
        let path: WritableKeyPath<CameraSettings, String?> = isTracking ? \.tracking.formatID : \.capture.formatID
        let selected = camera.settings[keyPath: path]
        return ChipStrip(spacing: Spacing.xSmall) {
            InsetChip(String(localized: "Default"), isSelected: selected == nil) {
                camera.settings[keyPath: path] = nil
            }
            ForEach(formats) { format in
                InsetChip(format.title, isSelected: selected == format.id) {
                    camera.settings[keyPath: path] = format.id
                }
            }
        }
    }

    private var exposureSlider: some View {
        let range = tuning?.exposureBias ?? 0 ... 0
        let shown = max(range.lowerBound, -3) ... min(range.upperBound, 3)
        let path = tuningPath.appending(path: \.exposure.bias)
        return CameraRuler(
            value: Binding { Double(camera.settings[keyPath: path]) } set: {
                camera.settings[keyPath: path] = Float(($0 * 3).rounded() / 3)
            },
            range: Double(shown.lowerBound) ... Double(shown.upperBound),
            label: { String(format: "%+.1f EV", $0) },
            accessibilityTitle: "Exposure Bias", step: 1.0 / 3, reset: 0,
        )
    }

    private var shutterControl: some View {
        let modePath = tuningPath.appending(path: \.exposure.mode)
        let shutterPath = tuningPath.appending(path: \.exposure.shutter)
        let range = tuning?.shutter ?? 1.0 / 500 ... 1.0 / 500
        return AutomaticControl(
            manual: Binding(
                get: { camera.settings[keyPath: modePath] == .shutterPriority },
                set: { camera.settings[keyPath: modePath] = $0 ? .shutterPriority : .auto },
            ),
            manualTitle: "Fixed",
            hint: "Shutter follows the light",
        ) {
            // Logarithmic, so each stop takes the same travel.
            CameraRuler(
                value: Binding { log2(camera.settings[keyPath: shutterPath]) } set: {
                    camera.settings[keyPath: shutterPath] = exp2(($0 * 3).rounded() / 3)
                },
                range: log2(range.lowerBound) ... log2(range.upperBound),
                label: { "1/\(Int((1 / exp2($0)).rounded()))" },
                accessibilityTitle: "Shutter Speed", step: 1.0 / 3, reset: log2(1.0 / 125),
            )
        }
    }

    private var whiteBalanceChips: some View {
        let path = tuningPath.appending(path: \.whiteBalance)
        let current = camera.settings[keyPath: path]
        let options: [(String, WhiteBalanceSetting)] = [
            (String(localized: "Auto"), .auto),
            (String(localized: "Hold current"), .locked),
            (String(localized: "Daylight"), .preset(.daylight)),
            (String(localized: "Cloudy"), .preset(.cloudy)),
            (String(localized: "Shade"), .preset(.shade)),
            (String(localized: "Tungsten"), .preset(.tungsten)),
            (String(localized: "Fluorescent"), .preset(.fluorescent)),
        ]
        return CameraRuler(
            value: Binding(
                get: { Double(options.firstIndex { $0.1 == current } ?? 0) },
                set: { camera.settings[keyPath: path] = options[Int($0)].1 },
            ),
            range: 0 ... Double(options.count - 1),
            label: { options[Int($0)].0 },
            accessibilityTitle: "White Balance",
            step: 1,
            reset: 0,
        )
    }

    private var focusControl: some View {
        let path = tuningPath.appending(path: \.focus)
        return AutomaticControl(
            manual: Binding(
                get: { camera.settings[keyPath: path] != .auto },
                set: { camera.settings[keyPath: path] = $0 ? .locked(lensPosition: 0.5) : .auto },
            ),
            manualTitle: "Manual",
            hint: "Focus follows the scene",
        ) {
            if case let .locked(position) = camera.settings[keyPath: path] {
                CameraRuler(
                    value: Binding { Double(position) } set: {
                        camera.settings[keyPath: path] = .locked(lensPosition: Float($0))
                    },
                    range: 0 ... 1,
                    label: { $0 < 0.05 ? String(localized: "Near") : $0 > 0.95 ? String(localized: "Far") : String(
                        format: "%.2f",
                        $0,
                    ) },
                    accessibilityTitle: "Focus Distance", step: 0.02, reset: 0.5,
                )
            }
        }
    }

    private var zoomSlider: some View {
        let range = camera.capabilities.zoom
        return CameraRuler(
            value: Binding { log2(camera.settings.capture.zoom) } set: {
                camera.settings.capture.zoom = exp2($0)
            },
            range: log2(range.lowerBound) ... log2(range.upperBound),
            label: { String(format: "%.1f×", exp2($0)) },
            accessibilityTitle: "Zoom", step: 0.05, reset: 0,
        )
    }
}

/// Keep both mode targets still while the explanation and ruler crossfade.
private struct AutomaticControl<Content: View>: View {
    @Binding var manual: Bool
    let manualTitle: LocalizedStringKey
    let hint: LocalizedStringKey
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var marker

    var body: some View {
        HStack(spacing: Spacing.medium) {
            VStack(alignment: .leading, spacing: 0) {
                choice("Auto", false)
                choice(manualTitle, true)
            }.fixedSize(horizontal: true, vertical: false)
            Divider().frame(height: 44)
            ZStack {
                if manual {
                    content()
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(
                            scale: 0.95,
                            anchor: .leading,
                        )))
                } else {
                    Text(hint).font(.subheadline).multilineTextAlignment(.center)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .animation(Motion.selection(reduceMotion: reduceMotion), value: manual)
        .sensoryFeedback(.selection, trigger: manual)
    }

    private func choice(_ title: LocalizedStringKey, _ active: Bool) -> some View {
        Button { if manual != active { manual = active } } label: {
            HStack(spacing: Spacing.small) {
                ZStack {
                    if manual == active {
                        Circle().fill(Color.accentColor).matchedGeometryEffect(id: "mode", in: marker)
                    }
                }.frame(width: 6, height: 6)
                Text(title).font(.subheadline.weight(.medium))
                    .foregroundStyle(manual == active ? Color.accentColor : Color.primary)
            }.frame(minHeight: 40).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(manual == active ? .isSelected : [])
    }
}

/// Chips in a row that scrolls sideways, out to the panel's trailing edge
/// (it sits in `Spacing.medium` of padding). An edge fades out while chips
/// are hidden past it, so a cut-off chip reads as more to scroll to.
private struct ChipStrip<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content
    @State private var hidden = HiddenEdges()

    private struct HiddenEdges: Equatable {
        var leading = false
        var trailing = false
    }

    private var fadeWidth: CGFloat { Spacing.xLarge }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: spacing) {
                content
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.trailing, Spacing.medium, for: .scrollContent)
        .onScrollGeometryChange(for: HiddenEdges.self) { geometry in
            let offset = geometry.contentOffset.x + geometry.contentInsets.leading
            let visibleEnd = geometry.contentOffset.x + geometry.containerSize.width - geometry.contentInsets.trailing
            return HiddenEdges(
                leading: offset > 1,
                trailing: visibleEnd < geometry.contentSize.width - 1,
            )
        } action: { _, edges in
            hidden = edges
        }
        .mask {
            HStack(spacing: 0) {
                fade(to: .leading, isShown: hidden.leading)
                Rectangle()
                fade(to: .trailing, isShown: hidden.trailing)
            }
        }
        .padding(.trailing, -Spacing.medium)
    }

    private func fade(to edge: HorizontalEdge, isShown: Bool) -> some View {
        LinearGradient(
            colors: [.black, .black.opacity(isShown ? 0 : 1)],
            startPoint: edge == .leading ? .trailing : .leading,
            endPoint: edge == .leading ? .leading : .trailing,
        )
        .frame(width: fadeWidth)
    }
}
