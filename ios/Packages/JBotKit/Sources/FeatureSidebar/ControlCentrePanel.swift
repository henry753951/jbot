import JBotContracts
import JBotDesign
import JBotSpatial
import JBotSync
import SwiftUI

/// The robot at a glance: connection, room map, control mode, calibration,
/// live drive output and who is online, with the emergency stop pinned to
/// the bottom so it is always in reach.
struct ControlCentrePanel: View {
    let sync: SyncClient
    let connector: HubConnector
    let control: RobotControl
    let spatial: any SpatialSession
    /// Live readouts only subscribe while the panel shows.
    let isVisible: Bool
    let onOpenSettings: () -> Void
    let onOpenCalibration: () -> Void
    let onScanRoom: (() -> Void)?
    let onManageMaps: () -> Void
    /// Why the last mode change failed; cleared when the mode changes.
    @State private var modeError: String?

    var body: some View {
        EdgePanel {
            VStack(spacing: Spacing.large) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.xLarge) {
                        ConnectionHeader(
                            sync: sync,
                            connector: connector,
                            control: control,
                            onOpenSettings: onOpenSettings,
                        )
                        PanelSection("Room") {
                            RoomRows(spatial: spatial, onScanRoom: onScanRoom, onManageMaps: onManageMaps)
                        } footer: {
                            if let reason = spatial.scanUnavailableReason {
                                Text(reason)
                            }
                        }
                        PanelSection("Robot") {
                            ModeRow(control: control) { modeError = $0 }
                            RowDivider()
                            CalibrationRow(sync: sync, action: onOpenCalibration)
                            RowDivider()
                            DriveReadout(sync: sync, isVisible: isVisible)
                        } footer: {
                            ModeFooter(control: control, modeError: modeError)
                        }
                        OnlineSection(control: control)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                EstopControl(control: control)
            }
        }
        // Not `summary.mode`: the summary also changes with every presence update.
        .onChange(of: control.state) { modeError = nil }
    }
}

/// Reads the control summary in a leaf, so presence updates redraw only this.
private struct ModeFooter: View {
    let control: RobotControl
    let modeError: String?

    var body: some View {
        if let explanation = control.summary.modeLock?.explanation ?? modeError {
            Text(explanation)
        }
    }
}

private struct OnlineSection: View {
    let control: RobotControl

    var body: some View {
        if control.summary.isConnected {
            PanelSection("Online") {
                OnlineRows(control: control)
            }
        }
    }
}

/// A titled group of rows on one inset surface, so related rows read as a unit.
struct PanelSection<Rows: View, Footer: View>: View {
    let title: LocalizedStringKey
    let rows: Rows
    let footer: Footer

    init(
        _ title: LocalizedStringKey,
        @ViewBuilder rows: () -> Rows,
        @ViewBuilder footer: () -> Footer = { EmptyView() },
    ) {
        self.title = title
        self.rows = rows()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.small)
                .accessibilityAddTraits(.isHeader)
            RowGroup { rows }
            footer
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.small)
        }
    }
}

struct RowGroup<Rows: View>: View {
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(spacing: 0) { rows }
            .background(.primary.opacity(0.06), in: shape)
            .clipShape(shape)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Radius.inset, style: .continuous)
    }
}

struct RowDivider: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Divider().padding(.leading, dynamicTypeSize.isAccessibilitySize ? Spacing.large : RowMetrics.textInset)
    }
}

/// A row's leading symbol. It is decorative and sits in a fixed-width column,
/// so at accessibility text sizes it is left out rather than overlapping the title.
struct RowIcon: View {
    let systemImage: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if !dynamicTypeSize.isAccessibilitySize {
            Image(systemName: systemImage)
                .frame(width: RowMetrics.iconWidth)
                .accessibilityHidden(true)
        }
    }
}

enum RowMetrics {
    static let iconWidth: CGFloat = 24
    static let minHeight: CGFloat = 48
    /// Where row titles start, so dividers align with them.
    static let textInset = Spacing.large + iconWidth + Spacing.medium
}

/// Icon, title and a trailing value. With an `action` the whole row is a
/// button and shows a chevron; without one it is a readout.
struct PanelRow<Value: View>: View {
    let title: Text
    let systemImage: String
    let action: (() -> Void)?
    let value: Value
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        title: LocalizedStringKey,
        systemImage: String,
        action: (() -> Void)? = nil,
        @ViewBuilder value: () -> Value,
    ) {
        self.init(title: Text(title), systemImage: systemImage, action: action, value: value())
    }

    /// For names that are not localized, such as a client's name.
    init(verbatim title: String, systemImage: String, @ViewBuilder value: () -> Value) {
        self.init(title: Text(verbatim: title), systemImage: systemImage, action: nil, value: value())
    }

    private init(title: Text, systemImage: String, action: (() -> Void)?, value: Value) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
        self.value = value
    }

    var body: some View {
        if let action {
            Button(action: action) { label(navigates: true) }
                .buttonStyle(RowButtonStyle())
        } else {
            label(navigates: false)
                .accessibilityElement(children: .combine)
        }
    }

    private func label(navigates: Bool) -> some View {
        // At accessibility sizes the value goes under the title, so neither is cut to a few letters.
        let stacks = dynamicTypeSize.isAccessibilitySize
        let titleAndValue = stacks
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xSmall))
            : AnyLayout(HStackLayout(spacing: Spacing.medium))
        return HStack(spacing: Spacing.medium) {
            RowIcon(systemImage: systemImage)
                .foregroundStyle(.secondary)
            titleAndValue {
                title
                if !stacks {
                    Spacer(minLength: Spacing.small)
                }
                value
                    .foregroundStyle(.secondary)
                    .lineLimit(stacks ? nil : 1)
            }
            if stacks {
                Spacer(minLength: 0)
            }
            if navigates {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Spacing.large)
        .frame(minHeight: RowMetrics.minHeight)
        .contentShape(.rect)
    }
}

/// A row that does something rather than showing or opening something.
struct ActionRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.medium) {
                RowIcon(systemImage: systemImage)
                Text(title)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.tint)
            .padding(.horizontal, Spacing.large)
            .frame(minHeight: RowMetrics.minHeight)
            .contentShape(.rect)
        }
        .buttonStyle(RowButtonStyle())
    }
}

struct RowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(configuration.isPressed ? 0.08 : 0))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// The robot's name and whether it can be reached: through the hub, and the
/// robot itself. A robot that is offline while the hub is connected reads as
/// a problem, not as connected.
private struct ConnectionHeader: View {
    let sync: SyncClient
    let connector: HubConnector
    let control: RobotControl
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.large) {
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                Text("JetBot")
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                StatusLabel(statusTitle, tone: tone)
                    .font(.subheadline.weight(.medium))
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Spacing.small)
            if let setUpTitle {
                RowGroup {
                    ActionRow(title: setUpTitle, systemImage: "network", action: onOpenSettings)
                }
            }
        }
    }

    /// Settings only when the phone cannot find or reach a hub by itself.
    private var setUpTitle: LocalizedStringKey? {
        switch connector.status {
        case .connected, .connecting: nil
        case .searching: connector.browse.hubs.isEmpty ? "Set Up Connection" : nil
        case .off, .localNetworkDenied: "Set Up Connection"
        case .retrying: "Connection Settings"
        case .tokenRequired, .tokenRejected: "Enter Access Token"
        }
    }

    private var tone: StatusTone {
        switch connector.status {
        case .connected: control.summary.isRobotOnline ? .positive : .negative
        case .searching, .connecting, .retrying: .pending
        case .localNetworkDenied, .tokenRequired, .tokenRejected: .negative
        case .off: .neutral
        }
    }

    private var statusTitle: String {
        switch connector.status {
        case .connected:
            control.summary.isRobotOnline ? String(localized: "Online") : String(localized: "Robot Offline")
        case .searching: String(localized: "Looking for the hub…")
        case .localNetworkDenied: String(localized: "No Local Network Access")
        case .connecting: String(localized: "Connecting…")
        case .retrying: String(localized: "Reconnecting…")
        case .tokenRequired: String(localized: "Access Token Required")
        case .tokenRejected: String(localized: "Access Token Rejected")
        case .off: String(localized: "Not connected")
        }
    }

    /// The hub, plus round trip and transport once connected.
    private var detail: String? {
        switch connector.status {
        case .off:
            return String(localized: "Choose the hub this phone reports to.")
        case .localNetworkDenied:
            return String(localized: "Allow Local Network access to find the hub.")
        case .searching where connector.browse.hubs.isEmpty:
            return String(localized: "No hub found on this network yet.")
        case .tokenRequired:
            return String(localized: "The hub only lets in clients with its access token.")
        case .tokenRejected:
            return String(localized: "The hub doesn’t accept the saved token. Enter the current one.")
        case .connected where !control.summary.isRobotOnline:
            return String(localized: "The hub is connected, but the robot isn’t.")
        default:
            break
        }
        guard let name = connector.hubName else { return nil }
        var parts = [name]
        if sync.state == .connected {
            if let roundTrip = sync.clock.latestRoundTrip {
                let milliseconds = Double(roundTrip / .microseconds(1)) / 1000
                parts.append(milliseconds.formatted(.number.precision(.fractionLength(0))) + " ms")
            }
            parts.append(sync.isDatagramAttached ? "UDP" : "WebSocket")
        }
        return parts.joined(separator: " · ")
    }
}

private struct RoomRows: View {
    let spatial: any SpatialSession
    let onScanRoom: (() -> Void)?
    let onManageMaps: () -> Void

    var body: some View {
        PanelRow(
            title: "Map",
            systemImage: "map",
            action: spatial.maps.records.isEmpty ? nil : onManageMaps,
        ) {
            Text(spatial.maps.active?.name ?? String(localized: "None"))
        }
        if spatial.maps.active != nil {
            RowDivider()
            PanelRow(title: "Position", systemImage: "location.viewfinder") {
                StatusLabel(trackingTitle, tone: trackingTone)
            }
        }
        RowDivider()
        ActionRow(
            title: spatial.maps.active == nil ? "Scan Room" : "Rescan Room",
            systemImage: "viewfinder",
        ) {
            onScanRoom?()
        }
        .disabled(onScanRoom == nil)
    }

    private var trackingTitle: String {
        switch spatial.tracking {
        case .noMap: String(localized: "No map")
        case .relocalizing: String(localized: "Locating…")
        case .tracking: String(localized: "Tracking")
        case .limited: String(localized: "Limited")
        case .paused: String(localized: "Paused for Camera Mode")
        }
    }

    private var trackingTone: StatusTone {
        switch spatial.tracking {
        case .noMap: .neutral
        case .relocalizing, .limited: .pending
        case .paused: .negative
        case .tracking: .positive
        }
    }
}

private struct CalibrationRow: View {
    let sync: SyncClient
    let action: () -> Void
    @State private var phase: JBCalibrationPhase?

    var body: some View {
        PanelRow(title: "Calibration", systemImage: "gauge.with.dots.needle.67percent", action: action) {
            if let phaseTitle {
                Text(phaseTitle)
            }
        }
        .task {
            for await status in sync.subscribe(Topics.calibrationStatus) {
                phase = status.phase
            }
        }
    }

    private var phaseTitle: String? {
        switch phase {
        case .scheduled: String(localized: "Scheduled")
        case .running: String(localized: "Running")
        case .succeeded: String(localized: "Done")
        case .failed: String(localized: "Failed")
        case .idle, .unspecified, .UNRECOGNIZED, nil: nil
        }
    }
}

/// What the motors are doing, at the stream rate, so it lives in its own view.
/// Collapses to one row while there is nothing to show.
private struct DriveReadout: View {
    let sync: SyncClient
    let isVisible: Bool
    @State private var latest: JBDriveState?

    var body: some View {
        Group {
            if let state {
                VStack(alignment: .leading, spacing: Spacing.small) {
                    Label("Wheels", systemImage: "arrow.left.and.right")
                        .labelStyle(WheelsHeaderStyle())
                    DutyRow(side: "L", duty: state.applied.left)
                    DutyRow(side: "R", duty: state.applied.right)
                    if state.timedOut {
                        Label("Stopped: no drive commands", systemImage: "pause.circle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, Spacing.large)
                .padding(.vertical, Spacing.medium)
            } else {
                PanelRow(title: "Wheels", systemImage: "arrow.left.and.right") {
                    Text(sync.state == .connected ? "Waiting…" : "Offline")
                }
            }
        }
        .task(id: isVisible) {
            guard isVisible else { return }
            for await state in sync.subscribe(Topics.driveState) {
                latest = state
            }
        }
    }

    /// The last sample is meaningless once the hub is gone.
    private var state: JBDriveState? {
        sync.state == .connected ? latest : nil
    }
}

private struct WheelsHeaderStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Spacing.medium) {
            configuration.icon
                .foregroundStyle(.secondary)
                .frame(width: RowMetrics.iconWidth)
            configuration.title
        }
    }
}

private struct DutyRow: View {
    let side: String
    /// Applied duty in -1...1.
    let duty: Float?

    var body: some View {
        HStack(spacing: Spacing.small) {
            Text(verbatim: side)
                .font(.footnote.monospaced().weight(.semibold))
                .foregroundStyle(.secondary)
            DutyBar(duty: duty ?? 0)
            Text(duty.map { $0.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always())) } ?? "–")
                .font(.footnote.monospaced())
                .frame(minWidth: 44, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(side == "L" ? Text("Left wheel duty") : Text("Right wheel duty"))
        .accessibilityValue(duty.map { Text($0, format: .percent.precision(.fractionLength(0))) } ?? Text("No data"))
    }
}

/// A bar growing left or right from the centre with the duty's sign.
private struct DutyBar: View {
    let duty: Float

    var body: some View {
        Canvas { context, size in
            let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
            context.fill(track, with: .color(.primary.opacity(0.12)))
            let half = size.width / 2
            let length = half * CGFloat(min(abs(duty), 1))
            let bar = CGRect(x: duty < 0 ? half - length : half, y: 0, width: length, height: size.height)
            context.fill(Path(roundedRect: bar, cornerRadius: size.height / 2), with: .color(.primary.opacity(0.85)))
            context.fill(
                Path(CGRect(x: half - 0.5, y: 0, width: 1, height: size.height)),
                with: .color(.primary.opacity(0.4)),
            )
        }
        .frame(height: 6)
    }
}
