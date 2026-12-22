import JBotContracts
import JBotDesign
import JBotSync
import SwiftUI

/// Manual or Autonomous, as the robot reports it. Choosing Autonomous names a
/// pilot from the services online. Calibrating and e-stopped are states the
/// robot enters itself, so they show but cannot be picked.
struct ModeRow: View {
    let control: RobotControl
    let onError: (String) -> Void
    @State private var isSending = false

    var body: some View {
        let summary = control.summary
        if summary.modeLock == nil {
            Menu {
                menuItems(summary)
            } label: {
                PanelRow(title: "Mode", systemImage: "steeringwheel") {
                    HStack(spacing: Spacing.small) {
                        Text(modeTitle(summary.mode))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.footnote.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.primary)
                }
                .fontWeight(.medium)
            }
            .tint(.primary)
            .buttonStyle(RowButtonStyle())
            .menuOrder(.fixed)
            .disabled(isSending)
            .accessibilityLabel(Text("Mode"))
            .accessibilityValue(Text(modeTitle(summary.mode)))
        } else {
            PanelRow(title: "Mode", systemImage: "steeringwheel") {
                Text(modeTitle(summary.mode))
            }
        }
        if case let .autonomous(pilot) = summary.mode {
            PanelRow(title: "Pilot", systemImage: "point.3.connected.trianglepath.dotted") {
                Text(pilot.map { PeerName.of($0, selfName: control.selfName) } ?? String(localized: "Unknown"))
            }
        }
    }

    @ViewBuilder
    private func menuItems(_ summary: ControlSummary) -> some View {
        Button {
            send { try await control.setManual() }
        } label: {
            if summary.mode == .manual {
                Label("Manual", systemImage: "checkmark")
            } else {
                Text("Manual")
            }
        }
        Section("Autonomous") {
            if summary.pilots.isEmpty {
                Text("No service is online to drive")
            }
            ForEach(summary.pilots, id: \.name) { pilot in
                Button {
                    send { try await control.setAutonomous(pilot: pilot) }
                } label: {
                    if summary.mode == .autonomous(pilot: pilot) {
                        Label(pilot.name, systemImage: "checkmark")
                    } else {
                        Text(verbatim: pilot.name)
                    }
                }
            }
        }
    }

    private func send(_ request: @escaping @MainActor () async throws -> Void) {
        isSending = true
        Task {
            do {
                try await request()
            } catch {
                onError(error.localizedDescription)
            }
            isSending = false
        }
    }

    private func modeTitle(_ mode: ControlSummary.Mode) -> String {
        switch mode {
        case .unknown: String(localized: "Unknown")
        case .manual: String(localized: "Manual")
        case .autonomous: String(localized: "Autonomous")
        case .calibrating: String(localized: "Calibrating")
        case .estopped: String(localized: "Stopped")
        }
    }
}

extension ControlSummary.ModeLock {
    /// Shown under the robot rows while the mode cannot be changed.
    var explanation: String? {
        switch self {
        case .notConnected: nil
        case .robotOffline: String(localized: "The robot is offline. Check that it’s on and connected to the hub.")
        case .estopped: String(localized: "Release the emergency stop to change the mode.")
        case .calibrating: String(localized: "The robot is calibrating; the mode returns to Manual when it ends.")
        }
    }
}

/// Who the hub says is connected, with each client's round trip.
struct OnlineRows: View {
    let control: RobotControl

    var body: some View {
        let presence = control.summary.presence
        PanelRow(title: "Robot", systemImage: "car.side") {
            if let robot = presence.robot {
                RoundTrip(peer: robot)
            } else {
                StatusLabel(String(localized: "Offline"), tone: .negative)
            }
        }
        ForEach(presence.services, id: \.connectedAtUnixNs) { peer in
            PanelRow(verbatim: peer.name, systemImage: "cpu") {
                RoundTrip(peer: peer)
            }
        }
        ForEach(presence.dashboards, id: \.connectedAtUnixNs) { peer in
            PanelRow(title: "Dashboard", systemImage: "macwindow") {
                RoundTrip(peer: peer)
            }
        }
        ForEach(presence.otherPhones, id: \.connectedAtUnixNs) { peer in
            PanelRow(verbatim: peer.name, systemImage: "iphone") {
                RoundTrip(peer: peer)
            }
        }
    }
}

private struct RoundTrip: View {
    let peer: JBPeer

    var body: some View {
        if peer.roundTripUs > 0, peer.roundTripUs < 1000 {
            Text("< 1 ms")
        } else if peer.roundTripUs > 0 {
            Text("\(Double(peer.roundTripUs) / 1000, format: .number.precision(.fractionLength(0))) ms")
                .monospacedDigit()
        } else {
            Text("Online")
        }
    }
}

/// How a client is named to the user.
enum PeerName {
    static func of(_ sender: JBSender, selfName: String) -> String {
        switch sender.role {
        case .phone where sender.name == selfName: String(localized: "This iPhone")
        case .dashboard: String(localized: "Dashboard")
        case .robot: String(localized: "Robot")
        default: sender.name.isEmpty ? String(localized: "Unknown") : sender.name
        }
    }
}
