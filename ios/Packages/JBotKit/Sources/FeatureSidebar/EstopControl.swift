import JBotContracts
import JBotDesign
import JBotSync
import SwiftUI

/// The emergency stop. Engaging takes one tap and acts at once; once the
/// robot reports it latched, the control says who stopped it and why, and
/// releasing it takes a deliberate press and hold.
struct EstopControl: View {
    let control: RobotControl
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var isSending = false
    @State private var error: String?
    @State private var engageTaps = 0
    @State private var releases = 0

    var body: some View {
        let summary = control.summary
        VStack(alignment: .leading, spacing: Spacing.small) {
            if case let .estopped(by, reason) = summary.mode {
                latched(by: by, reason: reason)
            } else {
                engageButton(isEnabled: summary.isConnected || control.isReconnecting)
            }
            if let error {
                Text("The robot was not stopped. \(error)")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.horizontal, Spacing.small)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !summary.isConnected, !summary.isEstopped {
                Text(
                    control
                        .isReconnecting ? "Sends as soon as the hub is back." : "Connect to the hub to stop the robot.",
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.small)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Pinned below the scrolling rows, so it must fit a landscape panel at
        // any text size; the large content viewer shows the capped text.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityShowsLargeContentViewer()
        .sensoryFeedback(.impact(weight: .heavy, intensity: 1), trigger: engageTaps)
        .sensoryFeedback(.success, trigger: releases)
        .onChange(of: summary.isEstopped) { error = nil }
    }

    private func engageButton(isEnabled: Bool) -> some View {
        Button {
            engageTaps += 1
            send { try await control.engageEstop() }
        } label: {
            Label {
                Text(isSending ? "Stopping…" : "Emergency Stop")
            } icon: {
                Image(systemName: "exclamationmark.octagon.fill")
            }
            .font(.system(.title3, design: .rounded, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: verticalSizeClass == .compact ? 48 : 60)
        }
        .buttonStyle(EmergencyButtonStyle())
        .tint(.red)
        .disabled(!isEnabled)
        .accessibilityHint(Text("Stops the robot’s motors immediately."))
    }

    private func latched(by sender: JBSender?, reason: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.medium) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    Text("Emergency Stop On")
                        .font(.headline)
                    Text(detail(by: sender, reason: reason))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            HoldToReleaseButton(isSending: isSending) {
                send {
                    try await control.releaseEstop()
                    releases += 1
                }
            }
        }
        .padding(Spacing.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.red.opacity(0.12), in: .rect(cornerRadius: Radius.panel, style: .continuous))
    }

    private func detail(by sender: JBSender?, reason: String) -> String {
        let who = sender.map { PeerName.of($0, selfName: control.selfName) }
        if let sender, sender.role == .phone, sender.name == control.selfName {
            return String(localized: "By this iPhone")
        }
        return switch (who, reason.isEmpty) {
        case let (who?, false): String(localized: "By \(who): \(reason)")
        case let (who?, true): String(localized: "By \(who)")
        case (nil, false): reason
        case (nil, true): String(localized: "Motors are off until it’s released.")
        }
    }

    private func send(_ request: @escaping @MainActor () async throws -> Void) {
        guard !isSending else { return }
        isSending = true
        error = nil
        Task {
            do {
                try await request()
            } catch {
                self.error = error.localizedDescription
            }
            isSending = false
        }
    }
}

/// Releases only after a press held for `duration`, with the fill showing
/// progress, so it cannot happen by accident. VoiceOver gets a confirmation instead.
private struct HoldToReleaseButton: View {
    let isSending: Bool
    let action: () -> Void
    @State private var isPressing = false
    @State private var isConfirming = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let duration = 1.2

    var body: some View {
        Text(isSending ? "Releasing…" : isPressing ? "Keep Holding…" : "Hold to Release")
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(alignment: .leading) {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(.red.opacity(0.25))
                        .frame(width: isPressing ? proxy.size.width : 0)
                }
            }
            .background(.primary.opacity(0.08))
            .clipShape(.capsule)
            .contentShape(.capsule)
            .onLongPressGesture(minimumDuration: Self.duration) {
                isPressing = false
                action()
            } onPressingChanged: { pressing in
                withAnimation(
                    pressing ? .linear(duration: Self.duration) : Motion
                        .selection(reduceMotion: reduceMotion),
                ) {
                    isPressing = pressing
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: isPressing) { _, pressing in pressing }
            .disabled(isSending)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text("Release Emergency Stop"))
            .accessibilityAction { isConfirming = true }
            .confirmationDialog("Release the emergency stop?", isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Release", role: .destructive, action: action)
            } message: {
                Text("The robot returns to Manual and can move again.")
            }
    }
}

private struct EmergencyButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .background {
                RoundedRectangle(cornerRadius: Radius.inset, style: .continuous)
                    .fill(Color.red.gradient)
                    .brightness(-0.1)
            }
            .brightness(configuration.isPressed ? -0.1 : 0)
            .opacity(enabled ? 1 : 0.55)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(Motion.selection(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
