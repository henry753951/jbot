import JBotDesign
import JBotSpatial
import JBotSync
import SwiftUI

/// Swipe right from the left edge to open, or left across the panel to dismiss.
public struct SidebarContainer<Content: View>: View {
    @Binding private var isPresented: Bool
    private let sync: SyncClient
    private let connector: HubConnector
    private let control: RobotControl
    private let spatial: any SpatialSession
    private let onOpenConnection: () -> Void
    private let onOpenCalibration: () -> Void
    private let onScanRoom: (() -> Void)?
    private let onManageMaps: () -> Void
    private let content: Content

    /// `onScanRoom` is nil when this device cannot scan; the panel then says why.
    public init(
        isPresented: Binding<Bool>,
        sync: SyncClient,
        connector: HubConnector,
        control: RobotControl,
        spatial: any SpatialSession,
        onOpenConnection: @escaping () -> Void,
        onOpenCalibration: @escaping () -> Void,
        onScanRoom: (() -> Void)?,
        onManageMaps: @escaping () -> Void,
        @ViewBuilder content: () -> Content,
    ) {
        _isPresented = isPresented
        self.sync = sync
        self.connector = connector
        self.control = control
        self.spatial = spatial
        self.onOpenConnection = onOpenConnection
        self.onOpenCalibration = onOpenCalibration
        self.onScanRoom = onScanRoom
        self.onManageMaps = onManageMaps
        self.content = content()
    }

    public var body: some View {
        InteractivePanel(isPresented: $isPresented, content: content, panel: ControlCentrePanel(
            onClose: { isPresented = false },
            sync: sync,
            connector: connector,
            control: control,
            spatial: spatial,
            isVisible: isPresented,
            onOpenConnection: onOpenConnection,
            onOpenCalibration: onOpenCalibration,
            onScanRoom: onScanRoom,
            onManageMaps: onManageMaps,
        ))
    }
}

/// Keep high-frequency gesture updates local to the presentation layer.
private struct InteractivePanel<Content: View, Panel: View>: View {
    @Binding var isPresented: Bool
    let content: Content
    let panel: Panel
    @State private var previousTranslation: CGFloat = 0
    @State private var interactiveReveal: CGFloat?
    @State private var anchor: CGFloat = 0.5
    @State private var bend: CGFloat = 1
    @State private var lastDragTime: Date?
    @GestureState private var touching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let reveal = interactiveReveal ?? (isPresented ? 1 : 0)
            ZStack {
                content
                    .hudChromeHidden(isPresented || interactiveReveal != nil)
                    .allowsHitTesting(!isPresented)
                    .accessibilityHidden(isPresented)
                EdgePanel(reveal: reveal, anchor: anchor, bend: bend) {
                    panel
                }
                // Cancel a pending row press as soon as its horizontal pan takes over.
                .environment(\.colorScheme, .dark)
                .disabled(interactiveReveal != nil)
                .allowsHitTesting(isPresented)
                .accessibilityHidden(!isPresented)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { isPresented = false }
            }
            .contentShape(.rect)
            .simultaneousGesture(swipe(in: geometry.size))
            .onChange(of: touching) { _, active in
                // The system can cancel an edge gesture without calling onEnded.
                if !active, interactiveReveal != nil {
                    lastDragTime = nil
                    withAnimation(Motion.panel(reduceMotion: reduceMotion)) { interactiveReveal = nil }
                }
            }
        }
        .animation(Motion.panel(reduceMotion: reduceMotion), value: isPresented)
        .sensoryFeedback(.impact(weight: .light), trigger: isPresented) { _, presented in presented }
    }

    private func swipe(in size: CGSize) -> some Gesture {
        let travel = max(size.width, 1)
        return DragGesture(minimumDistance: 12)
            .updating($touching) { _, active, _ in active = true }
            .onChanged { value in
                let dx = value.translation.width
                if interactiveReveal == nil {
                    guard abs(dx) > 1.6 * abs(value.translation.height) else { return }
                    if isPresented {
                        guard dx < 0 else { return }
                    } else {
                        // Leave the map and camera ruler free to pan outside the bezel.
                        let edge: CGFloat = value.startLocation.y > size.height * 0.66 ? Spacing.large : 28
                        guard dx > 0, value.startLocation.x <= edge else { return }
                    }
                    previousTranslation = 0
                    bend = 0
                }
                let elapsed = value.time.timeIntervalSince(lastDragTime ?? value.time)
                lastDragTime = value.time
                // Smooth only the deformation. Progress stays locked to the finger,
                // even if it changes direction halfway through the gesture.
                let speed = value.velocity.width / travel
                let blend = CGFloat(1 - exp(-max(0, elapsed) / 0.065))
                let target = 1.32 * tanh(speed * 2.4)
                bend += (target - bend) * blend
                anchor = value.location.y / max(size.height, 1)
                // Consume overscroll on every sample so a reversal has no dead zone.
                let delta = (dx - previousTranslation) / travel
                previousTranslation = dx
                let progress = interactiveReveal ?? (isPresented ? 1 : 0)
                interactiveReveal = min(1, max(0, progress + delta))
            }
            .onEnded { value in
                guard let reveal = interactiveReveal else { return }
                lastDragTime = nil
                let speed = value.velocity.width / travel
                let projected = reveal + min(0.42, max(-0.42, speed * 0.16))
                let opens = projected > 0.5
                let remaining = (opens ? 1 : 0) - reveal
                let velocity = abs(remaining) > 0.01 ? speed / remaining : 0
                var transaction = Transaction(
                    animation: Motion.panelSettle(
                        reduceMotion: reduceMotion,
                        initialVelocity: min(max(velocity, 0), 8),
                        speed: abs(speed),
                    ),
                )
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    isPresented = opens
                    interactiveReveal = nil
                }
            }
    }
}
