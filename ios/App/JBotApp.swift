import FeatureCalibration
import FeatureHome
import FeatureScan
import FeatureSettings
import FeatureSidebar
import JBotDesign
import JBotPerception
import JBotSpatial
import JBotSync
import SwiftUI
import UIKit

@main
struct JBotApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var sync: SyncClient
    @State private var connector: HubConnector
    @State private var control: RobotControl
    @State private var spatial: any SpatialSession
    @State private var perception: Perception

    init() {
        let sync = SyncClient(clientName: "JBot iPhone")
        let spatial = Self.makeSpatialSession()
        _sync = State(initialValue: sync)
        _connector = State(initialValue: HubConnector(
            sync: sync,
            discovery: BonjourHubDiscovery(),
            tokens: KeychainHubTokenStore(),
        ))
        _control = State(initialValue: RobotControl(sync: sync))
        _spatial = State(initialValue: spatial)
        // Xcode compiles the bundled yolo26n.mlpackage to yolo26n.mlmodelc.
        let modelURL = Bundle.main.url(forResource: "yolo26n", withExtension: "mlmodelc")
        _perception = State(initialValue: Perception(sync: sync, spatial: spatial, modelURL: modelURL))
    }

    var body: some Scene {
        WindowGroup {
            RootView(
                sync: sync,
                connector: connector,
                control: control,
                spatial: spatial,
                perception: perception,
                orientationLock: appDelegate.orientationLock,
            )
        }
    }

    /// ARKit does not run in the simulator; there the camera shows the bundled
    /// test images.
    @MainActor
    private static func makeSpatialSession() -> any SpatialSession {
        #if targetEnvironment(simulator)
            SimulatedSpatialSession(
                maps: RoomMapLibrary(),
                cameraImages: Bundle.main.urls(forResourcesWithExtension: "jpg", subdirectory: "SimulatorFrames") ?? [],
            )
        #else
            ARKitSpatialSession(maps: RoomMapLibrary())
        #endif
    }
}

private struct RootView: View {
    let sync: SyncClient
    let connector: HubConnector
    let control: RobotControl
    let spatial: any SpatialSession
    let perception: Perception
    let orientationLock: OrientationLock

    @State private var isSidebarPresented = false
    @State private var isConnectionPresented = false
    @State private var isSettingsPresented = false
    @State private var isCalibrationPresented = false
    @State private var isMapsPresented = false
    @State private var isScanPresented = false
    /// Set when Saved Maps asks for a scan; the scan opens once the sheet is gone.
    @State private var scanAfterMaps = false

    var body: some View {
        SidebarContainer(
            isPresented: $isSidebarPresented,
            sync: sync,
            connector: connector,
            control: control,
            spatial: spatial,
            onOpenConnection: { isConnectionPresented = true },
            onOpenCalibration: { isCalibrationPresented = true },
            onScanRoom: scanRoom,
            onManageMaps: { isMapsPresented = true },
        ) {
            HomeView(
                sync: sync,
                spatial: spatial,
                perception: perception,
                robotAlert: control.alert,
                onOpenSidebar: { isSidebarPresented = true },
                onOpenSettings: { isSettingsPresented = true },
                onScanRoom: scanRoom,
            ) { isShown in
                CameraFeed(spatial: spatial, isActive: isShown && !isScanPresented)
            }
        }
        // UIKit owns the interactive transition, including the presenting camera.
        .sheet(isPresented: $isConnectionPresented) {
            ConnectionSheet(connector: connector, sync: sync)
                .presentationBackground(Color(uiColor: .systemGroupedBackground))
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isSettingsPresented) {
            SettingsView(
                sync: sync,
                connector: connector,
                camera: spatial.camera,
                perception: perception,
                orientationLock: orientationLock,
            )
            .presentationBackground(Color(uiColor: .systemGroupedBackground))
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isCalibrationPresented) {
            CalibrationView(sync: sync, control: control)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isMapsPresented, onDismiss: {
            if scanAfterMaps {
                scanAfterMaps = false
                isScanPresented = true
            }
        }) {
            RoomMapsView(spatial: spatial, onScanRoom: scanRoom.map { _ in
                {
                    scanAfterMaps = true
                    isMapsPresented = false
                }
            })
            .presentationBackground(Color(uiColor: .systemGroupedBackground))
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $isScanPresented) {
            ScanFlowView(spatial: spatial) { isScanPresented = false }
        }
        .task { await connector.run() }
        // Lets a Mac hand over the hub's token when it launches the app on a phone that is
        // already mounted, e.g. with `devicectl`; like the other clients, from JBOT_HUB_TOKEN.
        .onChange(of: connector.status, initial: true) { _, status in
            if status == .tokenRequired, let token = ProcessInfo.processInfo.environment["JBOT_HUB_TOKEN"] {
                connector.setToken(token)
            }
        }
        .task { await control.run() }
        .task { await spatial.start() }
        .task { await PosePublisher.run(from: spatial.poseSource, to: sync) }
        .task { await RoomMapPublisher.run(from: spatial.maps, to: sync) }
        .task { await perception.run() }
        .task { await SurfacePublisher().run(from: spatial, to: sync) }
        // The phone rides on the robot; a locked screen would stop the pose stream.
        // Finding the map takes a while of looking around without touching the screen.
        .onChange(of: sync.state == .connected || spatial.tracking == .relocalizing, initial: true) { _, staysAwake in
            UIApplication.shared.isIdleTimerDisabled = staysAwake
        }
    }

    private var scanRoom: (() -> Void)? {
        spatial.scanUnavailableReason == nil ? { isScanPresented = true } : nil
    }
}

/// The live camera; a still backdrop where there is none.
private struct CameraFeed: View {
    let spatial: any SpatialSession
    let isActive: Bool

    var body: some View {
        switch spatial.state {
        case .unsupported, .cameraDenied:
            CameraBackdrop()
        case .starting, .running, .interrupted, .failed:
            SpatialCameraView(spatial: spatial, isActive: isActive)
                .background { CameraBackdrop() }
        }
    }
}
