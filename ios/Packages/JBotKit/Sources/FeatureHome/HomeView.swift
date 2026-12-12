import JBotDesign
import JBotMap
import JBotPerception
import JBotSpatial
import JBotSync
import SwiftUI

enum LayoutMode: String, CaseIterable {
    /// Camera with the minimap.
    case camera
    /// Full-screen map.
    case map
    /// Camera with only the corner controls.
    case hud
}

/// Main screen: a full-bleed primary view under the status bar with a minimal
/// HUD over it. `camera` fills the screen in the camera layouts; it must not
/// assume an orientation. It stays alive in the map layout so switching back
/// is instant; its argument says whether it is shown, so it can pause.
public struct HomeView<Camera: View>: View {
    private let camera: (_ isShown: Bool) -> Camera
    private let spatial: any SpatialSession
    private let perception: Perception
    private let robotAlert: ControlSummary.Alert?
    private let onOpenSidebar: () -> Void
    private let onOpenSettings: () -> Void
    /// Nil when this device cannot scan; the call to action then shows why.
    private let onScanRoom: (() -> Void)?
    @State private var model: HomeModel
    @SceneStorage("home.layoutMode") private var layoutMode = LayoutMode.camera
    @SceneStorage("home.minimapExpanded") private var isMinimapExpanded = false
    @AppStorage("home.cardMapStyle") private var cardMapStyle = MapStyle.plan
    @AppStorage("home.fullMapStyle") private var fullMapStyle = MapStyle.model
    @AppStorage("home.mapShowsCameraView") private var showsCameraView = true
    @AppStorage("home.showsDetectionReadout") private var showsDetectionReadout = false
    @SceneStorage("home.cameraControlsShown") private var showsCameraControls = false
    @State private var cardCamera = MapCamera()
    @State private var fullCamera = MapCamera()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `robotAlert` shows as a small chip that opens the control centre; nil shows nothing.
    public init(
        spatial: any SpatialSession,
        perception: Perception,
        robotAlert: ControlSummary.Alert?,
        onOpenSidebar: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onScanRoom: (() -> Void)?,
        @ViewBuilder camera: @escaping (_ isShown: Bool) -> Camera,
    ) {
        self.camera = camera
        self.spatial = spatial
        self.perception = perception
        self.robotAlert = robotAlert
        _model = State(initialValue: HomeModel(spatial: spatial))
        self.onOpenSidebar = onOpenSidebar
        self.onOpenSettings = onOpenSettings
        self.onScanRoom = onScanRoom
    }

    public var body: some View {
        primary
            .ignoresSafeArea()
            .overlay {
                if layoutMode != .map {
                    HUDScrim()
                }
            }
            .overlay {
                GeometryReader { proxy in
                    hud(in: proxy.size)
                }
            }
            .animation(Motion.panel(reduceMotion: reduceMotion), value: showsScanPrompt)
            .animation(Motion.panel(reduceMotion: reduceMotion), value: robotAlert)
            // The phone may be riding on the robot when someone else stops it.
            .sensoryFeedback(.warning, trigger: robotAlert) { _, new in new == .estopped }
            .persistentSystemOverlays(.hidden)
            .task { await model.followPoses() }
            .task { await model.followRoomLayout() }
    }

    private var primary: some View {
        ZStack {
            // RealityKit's first start stalls the main thread; pay it while idle, not on the first switch to 3D.
            RoomMapWarmUp(source: model, assets: model.sceneAssets, after: .seconds(1.5))
            camera(layoutMode != .map)
                .opacity(layoutMode == .map ? 0 : 1)
            if layoutMode != .map {
                DetectionsOverlay(perception: perception)
                    .ignoresSafeArea()
            }
            if layoutMode == .map {
                RoomMapView(model: model, style: fullMapStyle, camera: $fullCamera, showsCameraView: showsCameraView)
                    .background { MapBackdrop() }
                    .transition(.opacity)
            }
        }
    }

    /// Switches layout in one `panel` spring; the picker's lozenge rides the same transaction.
    private var animatedLayoutMode: Binding<LayoutMode> {
        Binding {
            layoutMode
        } set: { mode in
            withAnimation(Motion.panel(reduceMotion: reduceMotion)) {
                layoutMode = mode
            }
        }
    }

    /// Once a map exists, scanning lives in the control centre.
    private var showsScanPrompt: Bool {
        // In camera mode the way back is Resume Tracking, not a disabled scan.
        guard spatial.maps.active == nil, layoutMode != .map, spatial.camera.mode == .tracking,
              !spatial.camera.isSwitchingMode else { return false }
        switch spatial.state {
        case .cameraDenied, .unsupported: return false
        case .starting, .running, .interrupted, .failed: return true
        }
    }

    private var isMinimapShownExpanded: Bool {
        isMinimapExpanded && layoutMode == .camera && !isCameraControlsShown
    }

    private var isCameraControlsShown: Bool {
        showsCameraControls && layoutMode != .map
    }

    /// The call to action sits in the space between the top bar and the bottom
    /// bar, so it moves up with the minimap as it grows, in the same
    /// transaction. The bottom bar is laid out first and the map card shrinks
    /// to the height left after the compact call to action; the full call to
    /// action shows only if it fits in what remains. Nothing overlaps.
    private func hud(in size: CGSize) -> some View {
        ZStack {
            if isMinimapShownExpanded {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { setMinimapExpanded(false) }
                    .accessibilityHidden(true)
            }
            VStack(spacing: Spacing.medium) {
                // Notices bring their own spacing, so an empty one adds none.
                VStack(spacing: 0) {
                    HStack(alignment: .center) {
                        GlassIconButton("Control Centre", systemImage: "sidebar.leading", action: onOpenSidebar)
                        Spacer(minLength: Spacing.small)
                        TrackingStatusChip(spatial: spatial)
                        Spacer(minLength: Spacing.small)
                        GlassIconButton("Settings", systemImage: "gearshape", action: onOpenSettings)
                    }
                    if let robotAlert {
                        RobotAlertChip(alert: robotAlert, action: onOpenSidebar)
                            .padding(.top, Spacing.medium)
                            .transition(.opacity)
                    }
                    SpatialNotices(spatial: spatial, onScanRoom: onScanRoom)
                    if showsDetectionReadout, layoutMode != .map, perception.options.backend != .off {
                        DetectionReadout(perception: perception)
                            .padding(.top, Spacing.medium)
                            .transition(.opacity)
                    }
                    if layoutMode == .map, model.room == nil {
                        NoRoomMapHint()
                            .padding(.top, Spacing.medium)
                            .transition(.opacity)
                    }
                }
                Spacer(minLength: 0)
                if showsScanPrompt {
                    ViewThatFits(in: .vertical) {
                        ScanRoomPrompt(
                            onScanRoom: onScanRoom,
                            unavailableReason: spatial.scanUnavailableReason,
                            isCompact: false,
                        )
                        ScanRoomPrompt(
                            onScanRoom: onScanRoom,
                            unavailableReason: spatial.scanUnavailableReason,
                            isCompact: true,
                        )
                    }
                    .transition(.opacity)
                    Spacer(minLength: 0)
                }
                if layoutMode == .map {
                    fullMapControls
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .transition(.opacity)
                }
                bottomBar(in: size)
                    .layoutPriority(1)
                    .zIndex(1)
            }
        }
        .padding(.horizontal, Spacing.large)
        .padding(.vertical, Spacing.small)
        // Every row must fit the narrowest phone; past this the HUD would outgrow the screen.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func bottomBar(in size: CGSize) -> some View {
        let isPortrait = size.width < size.height
        let stacks = (isMinimapShownExpanded || isCameraControlsShown) && isPortrait
        let layout = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.medium)) :
            AnyLayout(HStackLayout(alignment: .bottom, spacing: Spacing.medium))
        return layout {
            if isCameraControlsShown {
                CameraControlsPanel(
                    camera: spatial.camera,
                    perception: perception,
                    showsReadout: $showsDetectionReadout,
                ) { setCameraControlsShown(false) }
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottomLeading)))
            } else if layoutMode == .camera {
                minimap(side: minimapSide(in: size, isPortrait: isPortrait))
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottomLeading)))
            }
            HStack(spacing: Spacing.medium) {
                if layoutMode != .map, !isCameraControlsShown {
                    GlassIconButton("Camera Controls", systemImage: "camera.aperture") {
                        setCameraControlsShown(true)
                    }
                    .transition(.opacity)
                }
                GlassSegmentedPicker(
                    "Layout",
                    selection: animatedLayoutMode,
                    options: [
                        .init("Camera", systemImage: "camera", value: .camera),
                        .init("Map", systemImage: "map", value: .map),
                        .init("Camera only", systemImage: "viewfinder", value: .hud),
                    ],
                )
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func setCameraControlsShown(_ shown: Bool) {
        withAnimation(Motion.panel(reduceMotion: reduceMotion)) {
            showsCameraControls = shown
        }
    }

    /// The largest side of the square map card; it shrinks further when the
    /// screen is short. Expanded: up to the lower 45% of the screen in
    /// portrait, a side card of up to 45% of the width in landscape.
    private func minimapSide(in size: CGSize, isPortrait: Bool) -> CGFloat {
        let compact: CGFloat = 136
        guard isMinimapExpanded else { return compact }
        let expanded = isPortrait ? min(size.width - 2 * Spacing.large, size.height * 0.45) : size.width * 0.45
        return max(compact, expanded)
    }

    private func minimap(side: CGFloat) -> some View {
        // The 3D map takes touches for its camera; otherwise a tap resizes the card.
        let isTappable = !isMinimapExpanded || cardMapStyle == .plan
        return HUDPanel(padding: Spacing.xSmall, isInteractive: isTappable) {
            RoomMapView(
                model: model,
                style: isMinimapExpanded ? cardMapStyle : .plan,
                camera: $cardCamera,
                showsCameraView: showsCameraView,
            )
            .frame(maxWidth: side, maxHeight: side)
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(!isMinimapExpanded)
            .overlay {
                if isTappable {
                    Button {
                        setMinimapExpanded(!isMinimapExpanded)
                    } label: {
                        Color.clear
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Map"))
                    .accessibilityHint(Text("Enlarges the map"))
                    .accessibilityHidden(isMinimapExpanded)
                }
            }
            .overlay(alignment: .top) {
                if isMinimapExpanded {
                    cardHeader
                        .padding(Spacing.small)
                        .transition(.opacity)
                }
            }
            // Clips the header too, so nothing spills while the card resizes.
            .clipShape(.rect(cornerRadius: Radius.panel - Spacing.xSmall, style: .continuous))
        }
    }

    /// The hint beside the controls when the card is wide enough, under them
    /// when not, and dropped before any control is.
    private var cardHeader: some View {
        let hint = model.room == nil ? NoRoomMapHint().fixedSize().padding(.horizontal, Spacing.small) : nil
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Spacing.small) {
                hint
                Spacer(minLength: 0)
                cardMapControls
            }
            VStack(alignment: .trailing, spacing: Spacing.small) {
                cardMapControls
                hint
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            cardMapControls
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// Inside the card's glass, so these are inset controls, not glass ones.
    private var cardMapControls: some View {
        HStack(spacing: Spacing.small) {
            if cardMapStyle == .model {
                InsetIconButton("Follow", systemImage: cardCamera.follow.systemImage) {
                    cardCamera.follow = cardCamera.follow.next
                }
                .accessibilityValue(cardCamera.follow.accessibilityValue)
                .transition(.opacity)
                InsetIconButton("Camera View", systemImage: cameraViewSymbol) {
                    showsCameraView.toggle()
                }
                .accessibilityValue(showsCameraView ? Text("On") : Text("Off"))
                .transition(.opacity)
            }
            InsetSegmentedPicker("Map Style", selection: $cardMapStyle, options: MapStyle.options)
            InsetIconButton("Shrink Map", systemImage: "arrow.down.right.and.arrow.up.left") {
                setMinimapExpanded(false)
            }
        }
    }

    private var cameraViewSymbol: String {
        showsCameraView ? "camera.viewfinder" : "viewfinder"
    }

    /// A column on the trailing edge, like Maps' floating controls, so the
    /// bottom row keeps only the layout switch.
    private var fullMapControls: some View {
        VStack(spacing: Spacing.medium) {
            let other = fullMapStyle == .plan ? MapStyle.model : .plan
            GlassIconButton(other.switchTitle, systemImage: other.systemImage) {
                withAnimation(Motion.panel(reduceMotion: reduceMotion)) {
                    fullMapStyle = other
                }
            }
            if fullMapStyle == .model {
                GlassIconButton("Follow", systemImage: fullCamera.follow.systemImage) {
                    fullCamera.follow = fullCamera.follow.next
                }
                .accessibilityValue(fullCamera.follow.accessibilityValue)
                .transition(.opacity)
                GlassIconButton("Camera View", systemImage: cameraViewSymbol) {
                    showsCameraView.toggle()
                }
                .accessibilityValue(showsCameraView ? Text("On") : Text("Off"))
                .transition(.opacity)
            }
        }
    }

    private func setMinimapExpanded(_ expanded: Bool) {
        withAnimation(Motion.panel(reduceMotion: reduceMotion)) {
            isMinimapExpanded = expanded
        }
    }
}

/// Keeps the status bar and the top and bottom HUD rows legible over any
/// camera image: a faint wash of the system background behind each edge, so
/// clear glass and its `.primary` symbols always sit on a backdrop of the
/// opposite tone (dark symbols over a dark image in light mode, light ones
/// over a bright image in dark mode).
private struct HUDScrim: View {
    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            VStack(spacing: 0) {
                wash(from: .top, to: .bottom)
                    .frame(height: insets.top + Self.rowHeight)
                Spacer(minLength: 0)
                wash(from: .bottom, to: .top)
                    .frame(height: insets.bottom + Self.rowHeight)
            }
            .ignoresSafeArea()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The tallest HUD row (a large glass button) with its padding.
    private static let rowHeight: CGFloat = 88

    private func wash(from start: UnitPoint, to end: UnitPoint) -> some View {
        let background = Color(uiColor: .systemBackground)
        return LinearGradient(
            stops: [
                .init(color: background.opacity(0.5), location: 0),
                .init(color: background.opacity(0.3), location: 0.55),
                .init(color: background.opacity(0), location: 1),
            ],
            startPoint: start,
            endPoint: end,
        )
    }
}

private struct ScanRoomPrompt: View {
    let onScanRoom: (() -> Void)?
    let unavailableReason: String?
    let isCompact: Bool

    var body: some View {
        if isCompact {
            GlassIconButton("Scan Room", systemImage: "viewfinder") { onScanRoom?() }
                .disabled(onScanRoom == nil)
                .accessibilityHint(Text(
                    unavailableReason ??
                        String(localized: "Walk the room once so the robot knows where it is."),
                ))
        } else if let unavailableReason {
            // Bare text is unreadable over a bright camera image.
            HUDPanel {
                Label {
                    Text(unavailableReason)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "viewfinder")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 320)
        } else {
            GlassCapsuleButton("Scan Room", systemImage: "viewfinder") { onScanRoom?() }
                .accessibilityHint(Text("Walk the room once so the robot knows where it is."))
        }
    }
}

/// A robot problem that needs the user, kept small; a tap opens the control centre.
private struct RobotAlertChip: View {
    let alert: ControlSummary.Alert
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            StatusChip(title, tone: .negative)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Opens the control centre"))
    }

    private var title: String {
        switch alert {
        case .estopped: String(localized: "Emergency Stop On")
        case .robotOffline: String(localized: "Robot Offline")
        }
    }
}

#Preview {
    let spatial = SimulatedSpatialSession(maps: RoomMapLibrary(store: RoomMapStore(directory: .temporaryDirectory)))
    HomeView(
        spatial: spatial,
        perception: Perception(sync: SyncClient(clientName: "Preview"), spatial: spatial, modelURL: nil),
        robotAlert: .estopped,
        onOpenSidebar: {},
        onOpenSettings: {},
        onScanRoom: {},
    ) { _ in
        CameraBackdrop()
    }
}
