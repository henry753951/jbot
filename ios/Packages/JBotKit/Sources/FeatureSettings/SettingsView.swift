import JBotDesign
import JBotPerception
import JBotSpatial
import JBotSync
import SwiftUI

/// Hub connection and synced robot settings. Present it in a sheet.
public struct SettingsView: View {
    private let sync: SyncClient
    private let connector: HubConnector
    private let camera: any CameraControl
    private let perception: Perception
    @Bindable private var orientationLock: OrientationLock
    @Environment(\.dismiss) private var dismiss

    public init(
        sync: SyncClient,
        connector: HubConnector,
        camera: any CameraControl,
        perception: Perception,
        orientationLock: OrientationLock,
    ) {
        self.sync = sync
        self.connector = connector
        self.camera = camera
        self.perception = perception
        self.orientationLock = orientationLock
    }

    private var backendName: LocalizedStringKey {
        switch perception.options.backend {
        case .off: "Off"
        case .onDevice: "iPhone"
        case .remote: "Server"
        }
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    let hub = HubSection(connector: connector, sync: sync)
                    NavigationLink {
                        Form { hub }.navigationTitle("Connection")
                    } label: {
                        LabeledContent {
                            StatusLabel(hub.statusTitle, tone: hub.statusTone)
                        } label: {
                            Label("Hub", systemImage: "network")
                        }
                    }
                    Picker(selection: $orientationLock.mode) {
                        Text("Automatic").tag(OrientationLock.Mode.automatic)
                        Text("Portrait").tag(OrientationLock.Mode.portrait)
                        Text("Landscape Left").tag(OrientationLock.Mode.landscapeLeft)
                        Text("Landscape Right").tag(OrientationLock.Mode.landscapeRight)
                        if orientationLock.mode == .upsideDown {
                            Text("Upside Down").tag(OrientationLock.Mode.upsideDown)
                        }
                    } label: {
                        Label("Orientation", systemImage: "rotate.right")
                    }
                } footer: {
                    if orientationLock.mode == .automatic {
                        Text("If the screen stays upright, turn off Portrait Orientation Lock in Control Center.")
                    } else {
                        Text("JBot stays in this orientation. Choose Automatic to follow your iPhone.")
                    }
                }
                Section {
                    NavigationLink {
                        Form { PerceptionSection(perception: perception) }
                            .navigationTitle("Object Detection")
                    } label: {
                        LabeledContent {
                            Text(backendName)
                        } label: {
                            Label("Object Detection", systemImage: "viewfinder.rectangular")
                        }
                    }
                    NavigationLink {
                        Form { CameraSection(camera: camera) }.navigationTitle("Camera")
                    } label: {
                        Label("Camera", systemImage: "camera")
                    }
                }
                Section("Advanced") {
                    NavigationLink {
                        Form { DriveParamsSection(sync: sync) }.navigationTitle("Drive")
                    } label: {
                        Label("Drive Parameters", systemImage: "speedometer")
                    }
                    NavigationLink {
                        Form { PhoneMountSection(sync: sync) }.navigationTitle("Phone Position on Robot")
                    } label: {
                        Label("Phone Position on Robot", systemImage: "iphone")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
    }
}
