import JBotDesign
import JBotSpatial
import JBotSync
import SwiftUI

/// Hosts `content` with the robot's control centre in a panel attached to the
/// leading edge. It opens through `isPresented` or a drag from the screen edge,
/// follows the finger, and closes by dragging it back or tapping the dimmed
/// content. `content` stays in place, dimmed and inert, with its HUD glass
/// hidden so the panel's glass is the only layer.
public struct SidebarContainer<Content: View>: View {
    @Binding private var isPresented: Bool
    private let sync: SyncClient
    private let connector: HubConnector
    private let control: RobotControl
    private let spatial: any SpatialSession
    private let onOpenSettings: () -> Void
    private let onOpenCalibration: () -> Void
    private let onScanRoom: (() -> Void)?
    private let onManageMaps: () -> Void
    private let content: Content

    /// Horizontal finger travel of the current drag; zero when not dragging.
    @State private var dragTranslation: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let edgeDragWidth: CGFloat = 20
    /// How far the panel may be stretched past its open width.
    private let overshootLimit: CGFloat = 40

    /// `onScanRoom` is nil when this device cannot scan; the panel then says why.
    public init(
        isPresented: Binding<Bool>,
        sync: SyncClient,
        connector: HubConnector,
        control: RobotControl,
        spatial: any SpatialSession,
        onOpenSettings: @escaping () -> Void,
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
        self.onOpenSettings = onOpenSettings
        self.onOpenCalibration = onOpenCalibration
        self.onScanRoom = onScanRoom
        self.onManageMaps = onManageMaps
        self.content = content()
    }

    public var body: some View {
        GeometryReader { geometry in
            let panelWidth = min(360, geometry.size.width * 0.82)
            // In landscape the glass also covers the leading safe area, so it
            // has that much further to travel.
            let travel = panelWidth + geometry.safeAreaInsets.leading
            let progress = progress(travel: travel)
            let reveal = min(max(progress, 0), 1)

            ZStack(alignment: .leading) {
                content
                    .hudChromeHidden(reveal > 0)
                    .allowsHitTesting(!isPresented)
                    .accessibilityHidden(isPresented)

                Color.black
                    .opacity(0.45 * reveal)
                    .ignoresSafeArea()
                    .allowsHitTesting(isPresented)
                    .onTapGesture { isPresented = false }
                    .accessibilityHidden(true)

                ControlCentrePanel(
                    sync: sync,
                    connector: connector,
                    control: control,
                    spatial: spatial,
                    isVisible: reveal > 0,
                    onOpenSettings: {
                        isPresented = false
                        onOpenSettings()
                    },
                    onOpenCalibration: {
                        isPresented = false
                        onOpenCalibration()
                    },
                    onScanRoom: onScanRoom.map { scan in
                        {
                            isPresented = false
                            scan()
                        }
                    },
                    onManageMaps: {
                        isPresented = false
                        onManageMaps()
                    },
                )
                .frame(width: panelWidth + stretch(progress: progress, travel: travel))
                .offset(x: reduceMotion ? 0 : (min(progress, 1) - 1) * travel)
                .opacity(reduceMotion ? reveal : (reveal > 0 ? 1 : 0))
                .gesture(dragGesture(travel: travel))
                .accessibilityHidden(!isPresented)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { isPresented = false }

                if !isPresented {
                    Color.clear
                        .frame(width: edgeDragWidth)
                        .contentShape(.rect)
                        .gesture(dragGesture(travel: travel))
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                }
            }
        }
        .animation(Motion.panel(reduceMotion: reduceMotion), value: isPresented)
        .sensoryFeedback(.impact(weight: .light), trigger: isPresented) { _, presented in presented }
    }

    /// 0 when hidden, 1 when fully shown; above 1 while pulled past open.
    private func progress(travel: CGFloat) -> CGFloat {
        let base: CGFloat = isPresented ? 1 : 0
        return max(base + dragTranslation / travel, 0)
    }

    /// Extra width while pulled past open, resisting like a rubber band.
    private func stretch(progress: CGFloat, travel: CGFloat) -> CGFloat {
        guard progress > 1, !reduceMotion else { return 0 }
        let overshoot = (progress - 1) * travel
        return overshootLimit * (1 - 1 / (overshoot * 0.55 / overshootLimit + 1))
    }

    private func dragGesture(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                dragTranslation = value.translation.width
            }
            .onEnded { value in
                let current = min(progress(travel: travel), 1)
                let projected = current + (value.predictedEndTranslation.width - value.translation.width) / travel
                let opens = projected > 0.5
                let remaining = (opens ? 1 : 0) - current
                let velocity = abs(remaining) > 0.01 ? value.velocity.width / travel / remaining : 0
                // Keeps the container's implicit spring from replacing this velocity-matched one.
                var transaction = Transaction(
                    animation: Motion.panelSettle(reduceMotion: reduceMotion, initialVelocity: velocity),
                )
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    isPresented = opens
                    dragTranslation = 0
                }
            }
    }
}
