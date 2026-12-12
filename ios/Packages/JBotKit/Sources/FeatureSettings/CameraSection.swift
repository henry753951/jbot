import JBotSpatial
import SwiftUI

/// The camera settings the app starts with. They change live from the camera
/// controls on the home screen too; both edit the same saved settings.
struct CameraSection: View {
    let camera: any CameraControl

    var body: some View {
        Section {
            Picker("Tracking Format", selection: binding(\.tracking.formatID)) {
                Text("Default").tag(String?.none)
                ForEach(camera.capabilities.trackingFormats) { format in
                    Text(format.title).tag(Optional(format.id))
                }
            }
            if camera.capabilities.trackingFormats.contains(where: \.supportsHDR) {
                Toggle("Tracking HDR", isOn: binding(\.tracking.hdr))
            }
            if !camera.capabilities.lenses.isEmpty {
                Picker("Camera Mode Lens", selection: binding(\.capture.lensID)) {
                    Text("Default").tag(String?.none)
                    ForEach(camera.capabilities.lenses) { lens in
                        Text(lens.title).tag(Optional(lens.id))
                    }
                }
                Picker("Camera Mode Format", selection: binding(\.capture.formatID)) {
                    Text("Default").tag(String?.none)
                    ForEach(camera.capabilities.captureFormats) { format in
                        Text(format.title).tag(Optional(format.id))
                    }
                }
            }
            if camera.capabilities.supportsLowLatencyStabilization {
                Toggle("Camera Mode Stabilization", isOn: binding(\.capture.stabilizes))
            }
            Button("Reset Exposure, White Balance and Focus") {
                camera.settings.tracking.tuning = ImageTuning()
                camera.settings.capture.tuning = ImageTuning()
            }
            .disabled(
                camera.settings.tracking.tuning == ImageTuning() && camera.settings.capture
                    .tuning == ImageTuning(),
            )
        } header: {
            Text("Camera")
        } footer: {
            Text(
                "Tracking formats are the ones ARKit offers. Camera mode pauses tracking and shows the lens you pick here.",
            )
        }
    }

    private func binding<Value>(_ path: WritableKeyPath<CameraSettings, Value>) -> Binding<Value> {
        Binding { camera.settings[keyPath: path] } set: { camera.settings[keyPath: path] = $0 }
    }
}
