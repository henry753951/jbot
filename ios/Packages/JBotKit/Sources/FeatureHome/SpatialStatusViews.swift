import JBotDesign
import JBotSpatial
import JBotSync
import SwiftUI

/// A single glanceable status. Recovery choices appear on demand, leaving
/// the camera and the route preview visible during long relocalizations.
struct TrackingStatusChip: View {
    let spatial: any SpatialSession
    let robotAlert: ControlSummary.Alert?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var isRelocalizationSlow = false
    @State private var showsRecovery = false

    var body: some View {
        chip
            .sensoryFeedback(.success, trigger: spatial.tracking) { old, new in
                old == .relocalizing && new == .tracking
            }
            .task(id: spatial.relocalizingSince) {
                isRelocalizationSlow = false
                guard let since = spatial.relocalizingSince else { return }
                let remaining = max(12 - Date.now.timeIntervalSince(since), 0)
                try? await Task.sleep(for: .seconds(remaining))
                guard !Task.isCancelled else { return }
                isRelocalizationSlow = true
            }
            .confirmationDialog(Text(verbatim: trackingTitle), isPresented: $showsRecovery, titleVisibility: .visible) {
                recoveryActions
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(verbatim: details)
            }
    }

    private var hasRecovery: Bool {
        guard robotAlert != .estopped else { return false }
        switch spatial.state {
        case .cameraDenied, .failed: return true
        case .running: return spatial.camera.mode == .camera || needsMapHelp
        default: return false
        }
    }

    @ViewBuilder private var chip: some View {
        if hasRecovery {
            Button { showsRecovery = true } label: { statusLabel }
                .buttonStyle(.hudPanel(padding: Spacing.small))
                .accessibilityHint("Shows tracking options")
        } else {
            HUDPanel(padding: Spacing.small) { statusLabel }
                .accessibilityElement(children: .combine)
        }
    }

    private var statusLabel: some View {
        HStack(spacing: Spacing.small) {
            Image(systemName: symbol)
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Spacing.xSmall) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    if robotAlert == .robotOffline {
                        Text("· Robot Offline")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .layoutPriority(1)
                    }
                }
                if let hint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .contentTransition(.opacity)
            if hasRecovery {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Spacing.small)
        .frame(minHeight: 28)
        .animation(Motion.selection(reduceMotion: reduceMotion), value: hint)
        .animation(Motion.selection(reduceMotion: reduceMotion), value: title)
    }

    private var title: String {
        robotAlert == .estopped ? String(localized: "Emergency Stop On") : trackingTitle
    }

    private var trackingTitle: String {
        switch spatial.state {
        case .cameraDenied: return String(localized: "Camera Off")
        case .unsupported: return String(localized: "No Tracking")
        case .failed: return String(localized: "Tracking Stopped")
        case .interrupted: return String(localized: "Paused")
        case .starting: return String(localized: "Starting…")
        case .running: break
        }
        switch spatial.tracking {
        case .noMap: return String(localized: "No Map")
        case .relocalizing:
            if let name = spatial.maps.active?.name, !name.isEmpty {
                return String(localized: "Locating \(name)")
            }
            return String(localized: "Locating…")
        case .paused: return String(localized: "Tracking Paused")
        case .tracking:
            let name = spatial.maps.active?.name ?? ""
            return name.isEmpty ? String(localized: "Tracking") : name
        case .limited:
            switch spatial.trackingIssue {
            case .excessiveMotion: return String(localized: "Slow Down")
            case .insufficientFeatures: return String(localized: "Not Enough Detail")
            case .initializing: return String(localized: "Starting…")
            case nil: return String(localized: "Limited")
            }
        }
    }

    private var needsMapHelp: Bool {
        isRelocalizationSlow && spatial.tracking == .relocalizing && spatial.maps.active != nil
    }

    private var hint: String? {
        if robotAlert == .estopped { return nil }
        switch spatial.state {
        case .cameraDenied: return String(localized: "Allow camera access")
        case .failed: return String(localized: "Try again")
        case .unsupported: return String(localized: "Tracking unavailable")
        default: break
        }
        if spatial.camera.isLensSmudged {
            return needsMapHelp ? String(localized: "Clean lens, then pan slowly") :
                String(localized: "Clean camera lens")
        }
        if spatial.camera.mode == .camera { return String(localized: "Resume tracking") }
        if needsMapHelp { return String(localized: "Look around slowly") }
        return nil
    }

    private var details: String {
        switch spatial.state {
        case .cameraDenied: return String(localized: "Allow camera access in Settings to track this room.")
        case .unsupported: return String(localized: "This iPhone can’t track its position in the room.")
        case let .failed(message): return message
        default: break
        }
        var steps: [String] = []
        if spatial.camera.isLensSmudged { steps.append(String(localized: "Wipe the back camera lens.")) }
        if spatial.camera.mode == .camera {
            steps.append(String(localized: "Resume tracking to update the robot’s position."))
        } else if needsMapHelp {
            steps.append(String(localized: "Check the room and lighting, then look around slowly."))
        }
        return steps.joined(separator: " ")
    }

    @ViewBuilder private var recoveryActions: some View {
        switch spatial.state {
        case .cameraDenied:
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .failed:
            Button("Try Again") { spatial.activate(spatial.maps.active) }
        case .unsupported: EmptyView()
        default:
            if spatial.camera.mode == .camera {
                Button("Resume Tracking") { Task { await spatial.camera.setMode(.tracking) } }
                    .disabled(spatial.camera.isSwitchingMode)
            } else if needsMapHelp, let map = spatial.maps.active {
                Button("Relocate") { spatial.activate(map) }
            }
        }
    }

    private var symbol: String {
        if robotAlert == .estopped { return "stop.circle.fill" }
        if tone == .negative { return "exclamationmark.triangle.fill" }
        if spatial.camera.isLensSmudged { return "camera.aperture" }
        return spatial.tracking == .tracking ? "location.fill" : "location.viewfinder"
    }

    private var tone: StatusTone {
        if robotAlert == .estopped { return .negative }
        switch spatial.state {
        case .cameraDenied, .unsupported, .failed: return .negative
        case .interrupted: return .neutral
        case .starting: return .pending
        case .running: break
        }
        if spatial.camera.isLensSmudged { return .pending }
        switch spatial.tracking {
        case .noMap: return .neutral
        case .paused, .relocalizing, .limited: return .pending
        case .tracking: return robotAlert == .robotOffline ? .neutral : .positive
        }
    }
}
