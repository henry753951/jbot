import JBotDesign
import JBotSpatial
import SwiftUI

/// Tracking at a glance, with a success haptic when the map is found again.
struct TrackingStatusChip: View {
    let spatial: any SpatialSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        StatusChip(title, tone: tone)
            .animation(Motion.selection(reduceMotion: reduceMotion), value: title)
            .accessibilityLabel(Text("Tracking"))
            .accessibilityValue(Text(title))
            .sensoryFeedback(.success, trigger: spatial.tracking) { old, new in
                old == .relocalizing && new == .tracking
            }
    }

    private var title: String {
        switch spatial.state {
        case .cameraDenied: return String(localized: "Camera Off")
        case .unsupported: return String(localized: "No Tracking")
        case .failed: return String(localized: "Tracking Stopped")
        case .interrupted: return String(localized: "Paused")
        case .starting: return String(localized: "Starting…")
        case .running: break
        }
        switch spatial.tracking {
        case .noMap:
            return String(localized: "No Map")
        case .relocalizing:
            return String(localized: "Locating…")
        case .paused:
            return String(localized: "Tracking Paused")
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

    private var tone: StatusTone {
        switch spatial.state {
        case .cameraDenied, .unsupported, .failed: return .negative
        case .interrupted: return .neutral
        case .starting: return .pending
        case .running: break
        }
        switch spatial.tracking {
        case .noMap: return .neutral
        case .paused: return .negative
        case .relocalizing, .limited: return .pending
        case .tracking: return .positive
        }
    }
}

/// Explains states that need the user: no camera access, a failed session, a
/// relocalization that is not finding the map, or a smudged lens; offers to
/// resume tracking in camera mode.
struct SpatialNotices: View {
    let spatial: any SpatialSession
    let onScanRoom: (() -> Void)?
    @State private var isRelocalizationSlow = false
    @Environment(\.openURL) private var openURL

    private static let slowRelocalization: TimeInterval = 12

    var body: some View {
        // The stack exists even with no notice showing; modifiers on empty
        // content never run, and the timer has to.
        VStack(spacing: 0) { notice }
            .frame(maxWidth: 380)
            .task(id: spatial.relocalizingSince) {
                isRelocalizationSlow = false
                guard let since = spatial.relocalizingSince else { return }
                let remaining = Self.slowRelocalization - Date.now.timeIntervalSince(since)
                do {
                    try await Task.sleep(for: .seconds(max(remaining, 0)))
                    isRelocalizationSlow = true
                } catch {}
            }
    }

    @ViewBuilder
    private var notice: some View {
        switch spatial.state {
        case .cameraDenied:
            Notice(
                title: "Camera Access Is Off",
                message: "JBot needs the camera to see the room and know where the robot is.",
            ) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            }
        case .unsupported:
            Notice(
                title: "Tracking Isn’t Available",
                message: "This iPhone can’t track its position in the room.",
            ) {}
        case let .failed(message):
            Notice(title: "Tracking Stopped", verbatimMessage: message) {
                Button("Try Again") { spatial.activate(spatial.maps.active) }
            }
        case .starting, .running, .interrupted:
            if spatial.camera.mode == .camera {
                // The tracking chip already says tracking is paused; this only offers the way back.
                GlassCapsuleButton("Resume Tracking", systemImage: "location.viewfinder") {
                    Task { await spatial.camera.setMode(.tracking) }
                }
                .disabled(spatial.camera.isSwitchingMode)
                .accessibilityHint(Text("Camera mode has the camera, so the robot’s position isn’t updated."))
                .padding(.top, Spacing.medium)
                .transition(.opacity)
            } else if isRelocalizationSlow, spatial.tracking == .relocalizing, let map = spatial.maps.active {
                Notice(
                    title: "Still Looking for “\(map.name)”",
                    message: "Make sure you’re in this room with the lights on, then look around slowly.",
                ) {
                    if let onScanRoom {
                        Button("Rescan", action: onScanRoom)
                    }
                    Button("Use Without Map") { spatial.activate(nil) }
                }
                .transition(.opacity)
            }
            if spatial.camera.isLensSmudged {
                StatusChip(String(localized: "Lens Looks Smudged"), tone: .pending)
                    .padding(.top, Spacing.medium)
                    .accessibilityHint(Text("Wipe the back camera lens"))
            }
        }
    }
}

private struct Notice<Actions: View>: View {
    let title: LocalizedStringKey
    let message: Text
    let actions: Actions

    init(title: LocalizedStringKey, message: LocalizedStringKey, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = Text(message)
        self.actions = actions()
    }

    init(title: LocalizedStringKey, verbatimMessage: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        message = Text(verbatimMessage)
        self.actions = actions()
    }

    var body: some View {
        HUDPanel {
            VStack(alignment: .leading, spacing: Spacing.small) {
                Text(title)
                    .font(.headline)
                message
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Spacing.large) {
                    actions
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .padding(.top, Spacing.medium)
    }
}
