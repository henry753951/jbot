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

    public var body: some View {
        NavigationStack {
            Form {
                HubSection(connector: connector, sync: sync)
                Section {
                    Toggle("Lock Rotation", isOn: $orientationLock.isLocked)
                } footer: {
                    Text("Keeps the current orientation while the phone rides on the robot.")
                }
                CameraSection(camera: camera)
                PerceptionSection(sync: sync, perception: perception)
                DriveParamsSection(sync: sync)
                PhoneMountSection(sync: sync)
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
