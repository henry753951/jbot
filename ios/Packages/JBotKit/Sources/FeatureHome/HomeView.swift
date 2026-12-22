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
    @AppStorage("home.showsDepthDistance") private var showsDepthDistance = false
    @AppStorage("home.showsDetectionReadout") private var showsDetectionReadout = false
    @SceneStorage("home.cameraControlsShown") private var showsCameraControls = false
    @State private var cardCamera = MapCamera()
    @State private var fullCamera = MapCamera()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Safety alerts share the tracking control and remain visible during camera warnings.
    public init(
        sync: SyncClient,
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
        _model = State(initialValue: HomeModel(spatial: spatial, sync: sync))
        self.onOpenSidebar = onOpenSidebar
        self.onOpenSettings = onOpenSettings
        self.onScanRoom = onScanRoom
    }

    public var body: some View {
        primary
            .ignoresSafeArea()
            .overlay {
                if layoutMode != .map {
                    CameraEdgeLight()
                    if isCameraControlsShown { CameraRulerBackdrop() }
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
            .task { await model.followRoute() }
    }

    private var primary: some View {
        ZStack {
            // RealityKit's first start stalls the main thread; pay it while idle, not on the first switch to 3D.
            RoomMapWarmUp(source: model, assets: model.sceneAssets, after: .seconds(1.5))
            camera(layoutMode != .map)
                .opacity(layoutMode == .map ? 0 : 1)
            if layoutMode != .map {
                if showsDepthDistance {
                    DepthOverlay(model: model).ignoresSafeArea().allowsHitTesting(false)
                }
                RouteOverlay(model: model).ignoresSafeArea().allowsHitTesting(false)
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

    /// Switch the layout and its controls in one transaction.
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
        guard spatial.maps.active == nil, layoutMode != .map, !isCameraControlsShown, !isMinimapShownExpanded,
              spatial.camera.mode == .tracking,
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

    private func hud(in size: CGSize) -> some View {
        ZStack {
            if isMinimapShownExpanded {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { setMinimapExpanded(false) }
                    .accessibilityHidden(true)
            }
            VStack(spacing: Spacing.medium) {
                VStack(spacing: 0) {
                    HStack(alignment: .center) {
                        GlassIconButton("Control Centre", systemImage: "sidebar.leading", action: onOpenSidebar)
                            .accessibilityHint("Tap or swipe right from the left edge to open the control centre.")
                        Spacer(minLength: Spacing.small)
                        TrackingStatusChip(
                            spatial: spatial,
                            robotAlert: robotAlert,
                        )
                        Spacer(minLength: Spacing.small)
                        GlassIconButton("Settings", systemImage: "gearshape", action: onOpenSettings)
                    }
                    if model.routeUnavailable {
                        Label("No route · Adjust waypoints or rescan", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, Spacing.medium).padding(.vertical, Spacing.small)
                            .background(.black.opacity(0.74), in: .rect(cornerRadius: Spacing.medium))
                            .padding(.top, Spacing.small)
                            .allowsHitTesting(false)
                    } else if let route = model.route, !isCameraControlsShown, !isMinimapShownExpanded {
                        HStack(spacing: Spacing.xSmall) {
                            Image(
                                systemName: route
                                    .condition == .blocked ? "exclamationmark.triangle.fill" :
                                    "point.topleft.down.to.point.bottomright.curvepath",
                            )
                            Text("\(Int((route.width * 100).rounded())) cm")
                            switch route.condition {
                            case .unknown: if model.liveDepth { Text("· Live · Partial depth") }
                                else { Text("· Map only") }
                            case .blocked: Text("· Obstacle")
                            case .clear: Text("· Live depth")
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, Spacing.medium).padding(.vertical, Spacing.small)
                        .background(.black.opacity(0.72), in: .rect(cornerRadius: Spacing.medium))
                        .padding(.top, Spacing.small)
                        .allowsHitTesting(false)
                    }
                    if showsDetectionReadout, layoutMode != .map, perception.options.backend != .off {
                        DetectionReadout(perception: perception)
                            .padding(.top, Spacing.medium)
                            .transition(.opacity)
                    }
                    if layoutMode == .map, model.room == nil, spatial.tracking != .noMap {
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
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.opacity)
                }
                if layoutMode == .map {
                    fullMapControls(in: size)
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
                    spatial: spatial,
                    camera: spatial.camera,
                    perception: perception,
                    showsReadout: $showsDetectionReadout,
                    showsDepthDistance: $showsDepthDistance,
                ) { setCameraControlsShown(false) }
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottomLeading)))
            } else if layoutMode == .camera {
                minimap(side: minimapSide(in: size, isPortrait: isPortrait))
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottomLeading)))
            }
            if !isCameraControlsShown {
                HStack(spacing: Spacing.small) {
                    if layoutMode != .map {
                        GlassIconButton("Adjust", systemImage: "slider.horizontal.3") { setCameraControlsShown(true) }
                    }
                    GlassSegmentedPicker("Layout", selection: animatedLayoutMode, options: [
                        .init("Camera + mini map", systemImage: "rectangle.inset.bottomleading.filled", value: .camera),
                        .init("Map", systemImage: "map", value: .map),
                        .init("Camera only", systemImage: "camera", value: .hud),
                    ])
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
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
        let compact: CGFloat = min(136, max(80, size.width - 262))
        guard isMinimapExpanded else { return compact }
        let expanded = isPortrait ? min(size.width - 2 * Spacing.large, size.height * 0.45) : size.width * 0.45
        return max(compact, expanded)
    }

    private func minimap(side: CGFloat) -> some View {
        // Once expanded, the header and 3D gestures own the card.
        let isTappable = !isMinimapExpanded
        return HUDPanel(padding: Spacing.xSmall, isInteractive: !isMinimapExpanded) {
            RoomMapView(
                model: model,
                style: isMinimapExpanded ? cardMapStyle : .plan,
                camera: $cardCamera,
                showsCameraView: showsCameraView,
            )
            .frame(maxWidth: side, maxHeight: side)
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(!isMinimapExpanded)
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
        .overlay {
            if isTappable {
                Button { setMinimapExpanded(true) } label: {
                    Rectangle().fill(.clear).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Expand mini map")
            }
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

    /// Keep the style switch beside the layout picker as the 3D tools
    /// appear. A short landscape viewport has more room along the bottom.
    private func fullMapControls(in size: CGSize) -> some View {
        let horizontal = size.width > size.height
        let tools = horizontal
            ? AnyLayout(HStackLayout(spacing: Spacing.small))
            : AnyLayout(VStackLayout(spacing: Spacing.small))
        let reveal: AnyTransition = reduceMotion ? .opacity :
            .opacity.combined(with: .scale(scale: 0.72, anchor: horizontal ? .trailing : .bottom))
        let other = fullMapStyle == .plan ? MapStyle.model : .plan
        return tools {
            if fullMapStyle == .model {
                mapTool("Camera View", symbol: cameraViewSymbol, active: showsCameraView) {
                    showsCameraView.toggle()
                }
                .accessibilityValue(showsCameraView ? Text("On") : Text("Off"))
                .accessibilityHint("Shows the camera image inside the 3D map.")
                .transition(reveal)
                mapTool("Follow", symbol: fullCamera.follow.systemImage, active: fullCamera.follow != .off) {
                    fullCamera.follow = fullCamera.follow.next
                }
                .accessibilityValue(fullCamera.follow.accessibilityValue)
                .accessibilityHint("Cycles between centring, following the heading, and free movement.")
                .transition(reveal)
            }
            mapTool(other.switchTitle, symbol: other.systemImage) {
                fullMapStyle = other
            }
            .accessibilityValue(fullMapStyle == .plan ? Text("2D") : Text("3D"))
        }
        .fixedSize()
    }

    private func mapTool(
        _ title: LocalizedStringKey, symbol: String, active: Bool = false, action: @escaping () -> Void,
    ) -> some View {
        Button {
            withAnimation(Motion.selection(reduceMotion: reduceMotion)) { action() }
        } label: {
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .frame(width: 22, height: 22)
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .contentTransition(.opacity)
                .frame(width: 48, height: 48)
                .contentShape(.circle)
        }
        .buttonStyle(.hudPanel(padding: 0))
        .accessibilityLabel(Text(title))
        .sensoryFeedback(.selection, trigger: symbol)
    }

    private func setMinimapExpanded(_ expanded: Bool) {
        withAnimation(Motion.panel(reduceMotion: reduceMotion)) {
            isMinimapExpanded = expanded
        }
    }
}

private struct CameraEdgeLight: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: .white.opacity(0.17), location: 0),
            .init(color: .white.opacity(0.08), location: 0.08),
            .init(color: .white.opacity(0.02), location: 0.16),
            .init(color: .clear, location: 0.25),
            .init(color: .clear, location: 0.75),
            .init(color: .white.opacity(0.02), location: 0.84),
            .init(color: .white.opacity(0.07), location: 0.92),
            .init(color: .white.opacity(0.14), location: 1),
        ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct CameraRulerBackdrop: View {
    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.9), location: 0),
                    .init(color: .black.opacity(0.73), location: 0.60),
                    .init(color: .clear, location: 1),
                ], startPoint: .bottom, endPoint: .top)
                    .frame(height: min(proxy.size.height * 0.88, insets.bottom + 310))
            }
            .ignoresSafeArea()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

#Preview {
    let spatial = SimulatedSpatialSession(maps: RoomMapLibrary(store: RoomMapStore(directory: .temporaryDirectory)))
    let sync = SyncClient(clientName: "Preview")
    HomeView(
        sync: sync,
        spatial: spatial,
        perception: Perception(sync: sync, spatial: spatial, modelURL: nil),
        robotAlert: .estopped,
        onOpenSidebar: {},
        onOpenSettings: {},
        onScanRoom: {},
    ) { _ in
        CameraBackdrop()
    }
}
