import JBotContracts
import JBotDesign
import JBotSpatial
import JBotSync
import SwiftUI

/// The robot at a glance: connection, room map, control mode, calibration,
/// live drive output and who is online, with the emergency stop pinned to
/// the bottom so it is always in reach.
struct ControlCentrePanel: View {
    let onClose: () -> Void
    let sync: SyncClient
    let connector: HubConnector
    let control: RobotControl
    let spatial: any SpatialSession
    /// Live readouts only subscribe while the panel shows.
    let isVisible: Bool
    let onOpenConnection: () -> Void
    let onOpenCalibration: () -> Void
    let onScanRoom: (() -> Void)?
    let onManageMaps: () -> Void
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showDiagnostics = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var modeError: String?
    @State private var wheels: WheelAction?

    var body: some View {
        let wide = verticalSizeClass == .compact && !dynamicTypeSize.isAccessibilitySize
        let columns = wide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.xLarge))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.large))
        VStack(spacing: Spacing.medium) {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.large) {
                    ConnectionHeader(
                        isVisible: isVisible,
                        wheels: $wheels,
                        sync: sync,
                        connector: connector,
                        control: control,
                        onOpenConnection: onOpenConnection,
                        onClose: onClose,
                    )
                    columns {
                        VStack(alignment: .leading, spacing: Spacing.large) {
                            if wide { robotSection } else { roomSection }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: Spacing.large) {
                            if wide { roomSection } else { robotSection }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            EstopControl(control: control)
                .layoutPriority(1)
        }
        .tint(.primary)
        .onChange(of: control.state) { modeError = nil; wheels = nil }
        .onChange(of: control.summary.presence.robot?.connectedAtUnixNs) { wheels = nil }
        .onChange(of: isVisible) { wheels = nil }
    }

    private var roomSection: some View {
        PanelSection("Room") {
            RoomRows(spatial: spatial, onScanRoom: onScanRoom, onManageMaps: onManageMaps)
        } footer: {
            if spatial.maps.active == nil, let reason = spatial.scanUnavailableReason {
                Text(reason)
            }
        }
    }

    @ViewBuilder private var robotSection: some View {
        PanelSection("Robot") {
            if control.summary.isRobotOnline {
                ModeRow(control: control) { modeError = $0 }
                DriveReadout(sync: sync, control: control, isVisible: isVisible, action: $wheels)
            }
            CalibrationRow(sync: sync, control: control, action: onOpenCalibration)
        } footer: {
            if control.summary.isRobotOnline {
                ModeFooter(control: control, modeError: modeError)
                if isVisible { WheelCheck(sync: sync, control: control) }
            }
        }
        RowGroup {
            Button {
                withAnimation(Motion.selection(reduceMotion: reduceMotion)) {
                    showDiagnostics.toggle()
                }
            } label: {
                HStack(spacing: Spacing.medium) {
                    RowIcon(systemImage: "slider.horizontal.3")
                    Text("Robot settings").font(.body.weight(.medium))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary).rotationEffect(.degrees(showDiagnostics ? 90 : 0))
                        .accessibilityHidden(true)
                }.padding(.horizontal, Spacing.small).frame(minHeight: RowMetrics.minHeight)
                    .contentShape(.rect)
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityValue(showDiagnostics ? "Expanded" : "Collapsed")
            .sensoryFeedback(.selection, trigger: showDiagnostics)
        }
        if showDiagnostics {
            VStack(spacing: Spacing.medium) {
                if isVisible, control.summary.isRobotOnline {
                    RobotDiagnostics(sync: sync, control: control)
                }
                if let name = connector.hubName {
                    PanelRow(title: "Hub", systemImage: "network") {
                        VStack(alignment: .trailing, spacing: Spacing.xSmall) {
                            Text(verbatim: name)
                            if sync.state == .connected {
                                HStack(spacing: Spacing.small) {
                                    if let roundTrip = sync.clock.latestRoundTrip {
                                        let milliseconds = Double(roundTrip / .microseconds(1)) / 1000
                                        Text("\(milliseconds, specifier: "%.0f") ms").monospacedDigit()
                                    }
                                    Text(sync.isDatagramAttached ? "UDP" : "WebSocket")
                                }.font(.footnote)
                            }
                        }
                    }
                }
                if !control.summary.isConnected, connector.hubName == nil {
                    Text("Connect to a hub to see robot diagnostics.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Spacing.small)
                }
                OnlineSection(control: control)
            }
            .transition(.opacity)
        }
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
            PanelSection("Connections") {
                OnlineRows(control: control)
            }
        }
    }
}

/// Sections share the full-screen backdrop.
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
                .font(.subheadline.weight(.semibold))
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
    static let minHeight: CGFloat = 46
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
                .foregroundStyle(navigates ? .primary : .secondary)
            titleAndValue {
                title.fontWeight(navigates ? .medium : .regular)
                if !stacks {
                    Spacer(minLength: Spacing.small)
                }
                value
                    .foregroundStyle(.secondary)
                    .lineLimit(stacks ? nil : 2)
                    .multilineTextAlignment(stacks ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if stacks {
                Spacer(minLength: 0)
            }
            if navigates {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Spacing.small)
        .frame(minHeight: RowMetrics.minHeight)
        .contentShape(.rect)
    }
}

struct RowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.inset, style: .continuous)
        configuration.label
            .foregroundStyle(.primary)
            .background(.white.opacity(configuration.isPressed ? 0.12 : 0), in: shape)
            .contentShape(.hoverEffect, shape)
            .hoverEffect(.highlight)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

private struct RobotMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(.primary)
                .frame(width: 42, height: 32)
            RoundedRectangle(cornerRadius: 3)
                .frame(width: 52, height: 14)
            Capsule()
                .frame(width: 3, height: 9)
                .offset(y: -18)
            Circle()
                .frame(width: 6, height: 6)
                .offset(y: -22)
            HStack(spacing: Spacing.small) {
                Capsule().frame(width: 5, height: 10)
                Capsule().frame(width: 5, height: 10)
            }
            .foregroundStyle(.background)
        }
        .frame(width: 52, height: 52)
        .offset(y: Spacing.xSmall)
        .accessibilityHidden(true)
    }
}

/// The robot's name and whether it can be reached: through the hub, and the
/// robot itself. A robot that is offline while the hub is connected reads as
/// a problem, not as connected.
private struct ConnectionHeader: View {
    let isVisible: Bool
    @Binding var wheels: WheelAction?
    let sync: SyncClient
    let connector: HubConnector
    let control: RobotControl
    let onOpenConnection: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.large) {
            HStack(spacing: Spacing.medium) {
                RobotMark()
                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    Text("JetBot")
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Group {
                        if connector.status == .connected, control.summary.isRobotOnline {
                            ActivityLabel(control: control, sync: sync, isVisible: isVisible, wheels: $wheels)
                        } else {
                            StatusLabel(statusTitle, tone: tone)
                        }
                    }
                    .font(.subheadline.weight(.medium))
                }
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Text("Done")
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 48, minHeight: 48)
                        .contentShape(.rect)
                }
                .buttonStyle(RowButtonStyle())
                .accessibilityHint("Close control centre")
            }
            .padding(.leading, Spacing.small)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.small)
            }
            if let setUpTitle {
                Button(action: onOpenConnection) {
                    HStack(spacing: Spacing.medium) {
                        RowIcon(systemImage: "network")
                        Text(setUpTitle).fontWeight(.medium)
                        Spacer(minLength: Spacing.small)
                        Image(systemName: "gearshape")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, Spacing.small)
                    .frame(minHeight: RowMetrics.minHeight)
                    .contentShape(.rect)
                }
                .buttonStyle(RowButtonStyle())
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

    /// Keep transport details in Robot settings when the connection is healthy.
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
            return String(localized: "Hub connected · Drive unavailable")
        default:
            break
        }
        return sync.state == .connected ? nil : connector.hubName
    }
}

private struct RoomRows: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
                .fontWeight(.medium)
                .foregroundStyle(.primary)
        }
        .accessibilityIdentifier("centre.maps")
        if let map = spatial.maps.active {
            HStack(spacing: Spacing.small) {
                Text("Position")
                StatusLabel(trackingTitle, tone: trackingTone)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(
                .leading,
                dynamicTypeSize.isAccessibilitySize ? Spacing.small : Spacing.small + RowMetrics.iconWidth + Spacing
                    .medium,
            )
            .padding(.bottom, Spacing.small)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button {
                guard relocationIssue == nil else { return }
                spatial.activate(map)
            } label: {
                HStack(spacing: Spacing.medium) {
                    RowIcon(systemImage: "location.viewfinder")
                    Text("Relocate").fontWeight(.medium)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Spacing.small)
                .frame(minHeight: RowMetrics.minHeight)
                .contentShape(.rect)
            }
            .buttonStyle(RowButtonStyle())
            .disabled(relocationIssue != nil)
            .accessibilityHint("Find your position again using this map.")
            if let relocationIssue {
                Text(relocationIssue)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Spacing.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            PanelRow(
                title: "Scan New Room",
                systemImage: "viewfinder",
                action: { onScanRoom?() },
            ) { EmptyView() }
                .disabled(onScanRoom == nil)
        }
    }

    private var relocationIssue: LocalizedStringKey? {
        if spatial.camera.isSwitchingMode || spatial.camera.mode == .camera || spatial.tracking == .paused {
            return "Switch to Tracking to relocate on this map."
        }
        switch spatial.state {
        case .cameraDenied: return "Allow camera access to relocate."
        case .unsupported: return "This device can’t track your position."
        case .starting, .interrupted: return "Waiting for the camera to resume."
        case .running, .failed: return nil
        }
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
    let control: RobotControl
    let action: () -> Void
    @State private var phase: JBCalibrationPhase?

    var body: some View {
        PanelRow(title: "Calibration", systemImage: "gauge.with.dots.needle.67percent", action: action) {
            if control.summary.isRobotOnline, let phaseTitle {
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
    let control: RobotControl
    let isVisible: Bool
    @Binding var action: WheelAction?
    private struct Session: Equatable {
        let connectedAt: UInt64?
        let mode: ControlSummary.Mode
    }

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
                .padding(.horizontal, Spacing.small)
                .padding(.vertical, Spacing.medium)
            } else {
                PanelRow(title: "Wheels", systemImage: "arrow.left.and.right") {
                    if control.summary.isEstopped { Text("Locked") }
                    else if action == .unavailable { Text("No wheel data") }
                    else { Text(sync.state == .connected ? "Waiting…" : "Offline") }
                }
            }
        }
        .task(id: Session(
            connectedAt: isVisible ? control.summary.presence.robot?.connectedAtUnixNs : nil,
            mode: control.summary.mode,
        )) {
            latest = nil
            action = nil
            guard isVisible, control.summary.isRobotOnline, !control.summary.isEstopped else { return }
            var timeout: Task<Void, Never>?
            defer { timeout?.cancel() }
            for await state in sync.subscribe(Topics.driveState) {
                guard !Task.isCancelled else { return }
                let next = WheelAction(state)
                if action != next { action = next }
                if latest != state { latest = state }
                timeout?.cancel()
                if next.isMoving {
                    timeout = Task {
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { return }
                        latest = nil
                        action = .unavailable
                    }
                }
            }
        }
    }

    /// The last sample is meaningless once the hub is gone.
    private var state: JBDriveState? {
        control.summary.isRobotOnline && !control.summary.isEstopped && latest?.hasApplied == true ? latest : nil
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
