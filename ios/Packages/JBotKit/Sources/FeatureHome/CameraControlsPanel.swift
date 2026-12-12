import JBotDesign
import JBotPerception
import JBotSpatial
import SwiftUI

/// The camera's controls over the live image, laid out like the Camera app:
/// detection and mode on top, lens pills in camera mode, a strip of
/// parameters, and the control for the selected one at the bottom.
struct CameraControlsPanel: View {
    let camera: any CameraControl
    let perception: Perception
    @Binding var showsReadout: Bool
    let onClose: () -> Void
    @State private var parameter = CameraParameter.exposure

    var body: some View {
        HUDPanel(padding: Spacing.medium) {
            VStack(alignment: .leading, spacing: Spacing.medium) {
                DetectionRow(perception: perception, showsReadout: $showsReadout, onClose: onClose)
                modeRow
                if !parameters.isEmpty {
                    ChipStrip(spacing: Spacing.small) {
                        ForEach(parameters) { option in
                            InsetChip(option.title, isSelected: option == shownParameter) {
                                parameter = option
                            }
                        }
                    }
                    ParameterControl(camera: camera, parameter: shownParameter)
                        .frame(minHeight: 32)
                }
                if let note = camera.tuningNote ?? camera.modeUnavailableReason {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: 440)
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
                Text("Pose tracking owns the camera")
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

/// Off, on-device or server, with the reason a choice is unavailable.
private struct DetectionRow: View {
    let perception: Perception
    @Binding var showsReadout: Bool
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            HStack(spacing: Spacing.small) {
                Label("Detection", systemImage: "viewfinder.rectangular")
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                ForEach(InferenceBackend.allCases, id: \.self) { backend in
                    InsetChip(title(backend), isSelected: perception.options.backend == backend) {
                        perception.select(backend)
                    }
                    .disabled(reason(backend) != nil && perception.options.backend != backend)
                }
                InsetIconButton(
                    "Detection Stats",
                    systemImage: showsReadout ? "gauge.with.dots.needle.67percent" : "gauge.with.dots.needle.0percent",
                ) {
                    showsReadout.toggle()
                }
                .accessibilityValue(showsReadout ? Text("On") : Text("Off"))
                InsetIconButton("Close", systemImage: "xmark", action: onClose)
            }
            if let reason = InferenceBackend.allCases.lazy.compactMap(reason).first {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func title(_ backend: InferenceBackend) -> String {
        switch backend {
        case .off: String(localized: "Off")
        case .onDevice: String(localized: "On-device")
        case .remote: String(localized: "Server")
        }
    }

    private func reason(_ backend: InferenceBackend) -> String? {
        switch backend {
        case .off: nil
        case .onDevice: perception.onDeviceUnavailableReason
        case .remote: perception.serverUnavailableReason
        }
    }
}

enum CameraParameter: CaseIterable, Identifiable {
    case format
    case hdr
    case exposure
    case shutter
    case whiteBalance
    case focus
    case zoom
    case stabilization

    var id: Self {
        self
    }

    var title: String {
        switch self {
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
        return LabeledSlider(
            value: Binding { Double(camera.settings[keyPath: path]) } set: {
                camera.settings[keyPath: path] = Float(($0 * 3).rounded() / 3)
            },
            range: Double(shown.lowerBound) ... Double(shown.upperBound),
            label: { String(format: "%+.1f EV", $0) },
            accessibilityTitle: "Exposure Bias",
        )
    }

    private var shutterControl: some View {
        let modePath = tuningPath.appending(path: \.exposure.mode)
        let shutterPath = tuningPath.appending(path: \.exposure.shutter)
        let range = tuning?.shutter ?? 1.0 / 500 ... 1.0 / 500
        return HStack(spacing: Spacing.small) {
            InsetChip(String(localized: "Auto"), isSelected: camera.settings[keyPath: modePath] == .auto) {
                camera.settings[keyPath: modePath] = .auto
            }
            if camera.settings[keyPath: modePath] == .shutterPriority {
                // Logarithmic, so each stop takes the same travel.
                LabeledSlider(
                    value: Binding { log2(camera.settings[keyPath: shutterPath]) } set: {
                        camera.settings[keyPath: shutterPath] = exp2(($0 * 3).rounded() / 3)
                    },
                    range: log2(range.lowerBound) ... log2(range.upperBound),
                    label: { "1/\(Int((1 / exp2($0)).rounded()))" },
                    accessibilityTitle: "Shutter Speed",
                )
            } else {
                InsetChip(String(localized: "Fixed Shutter"), isSelected: false) {
                    camera.settings[keyPath: modePath] = .shutterPriority
                }
            }
        }
    }

    private var whiteBalanceChips: some View {
        let path = tuningPath.appending(path: \.whiteBalance)
        let current = camera.settings[keyPath: path]
        let options: [(String, WhiteBalanceSetting)] = [
            (String(localized: "Auto"), .auto),
            (String(localized: "Lock"), .locked),
            (String(localized: "Daylight"), .preset(.daylight)),
            (String(localized: "Cloudy"), .preset(.cloudy)),
            (String(localized: "Shade"), .preset(.shade)),
            (String(localized: "Tungsten"), .preset(.tungsten)),
            (String(localized: "Fluorescent"), .preset(.fluorescent)),
        ]
        return ChipStrip(spacing: Spacing.xSmall) {
            ForEach(options, id: \.0) { title, setting in
                InsetChip(title, isSelected: current == setting) {
                    camera.settings[keyPath: path] = setting
                }
            }
        }
    }

    private var focusControl: some View {
        let path = tuningPath.appending(path: \.focus)
        return HStack(spacing: Spacing.small) {
            InsetChip(String(localized: "Auto"), isSelected: camera.settings[keyPath: path] == .auto) {
                camera.settings[keyPath: path] = .auto
            }
            if case let .locked(position) = camera.settings[keyPath: path] {
                LabeledSlider(
                    value: Binding { Double(position) } set: {
                        camera.settings[keyPath: path] = .locked(lensPosition: Float($0))
                    },
                    range: 0 ... 1,
                    label: { $0 < 0.05 ? String(localized: "Near") : $0 > 0.95 ? String(localized: "Far") : String(
                        format: "%.2f",
                        $0,
                    ) },
                    accessibilityTitle: "Focus Distance",
                )
            } else {
                InsetChip(String(localized: "Lock"), isSelected: false) {
                    camera.settings[keyPath: path] = .locked(lensPosition: 0.5)
                }
            }
        }
    }

    private var zoomSlider: some View {
        let range = camera.capabilities.zoom
        return LabeledSlider(
            value: Binding { log2(camera.settings.capture.zoom) } set: {
                camera.settings.capture.zoom = exp2($0)
            },
            range: log2(range.lowerBound) ... log2(range.upperBound),
            label: { String(format: "%.1f×", exp2($0)) },
            accessibilityTitle: "Zoom",
        )
    }
}

/// A slider with its value read out beside it.
private struct LabeledSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: (Double) -> String
    let accessibilityTitle: LocalizedStringKey

    var body: some View {
        HStack(spacing: Spacing.small) {
            Slider(value: $value, in: range)
                .accessibilityLabel(Text(accessibilityTitle))
                .accessibilityValue(Text(label(value)))
            Text(label(value))
                .font(.footnote.weight(.semibold).monospacedDigit())
                .frame(minWidth: 64, alignment: .trailing)
                .accessibilityHidden(true)
        }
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
