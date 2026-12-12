import JBotContracts
import JBotPerception
import JBotSync
import SwiftUI

/// `perception/config`, shared with the dashboard and the inference service,
/// and the phone's own choice of frame format.
struct PerceptionSection: View {
    let sync: SyncClient
    @Bindable var perception: Perception

    var body: some View {
        SyncedStateSection(
            "Object Detection",
            topic: Topics.perceptionConfig,
            sync: sync,
            footer: "Shared with the dashboard and the inference server. Zero frame rate or size means the default.",
            isValid: { config in
                (0 ... 1).contains(config.confidenceThreshold) && (0 ... 1).contains(config.frameQuality)
            },
        ) { config in
            Picker("Runs On", selection: backend(config)) {
                Text("Off").tag(InferenceBackend.off)
                Text("iPhone").tag(InferenceBackend.onDevice)
                Text("Server").tag(InferenceBackend.remote)
            }
            NumberRow("Confidence", value: config.confidenceThreshold)
            NumberRow("Max Frame Rate", value: float(config.maxFps), unit: "fps")
            NumberRow("Frame Size", value: float(config.frameMaxSide), unit: "px")
            NumberRow("Frame Quality", value: config.frameQuality)
        }
        Section {
            Picker("Frame Format", selection: $perception.imageFormat) {
                Text("JPEG").tag(ImageFormat.jpeg)
                Text("HEIC").tag(ImageFormat.heic)
            }
        } footer: {
            Text(
                "Format of the frames this iPhone sends to the inference server. HEIC is about half the size; JPEG decodes faster.",
            )
        }
    }

    private func backend(_ config: Binding<JBPerceptionConfig>) -> Binding<InferenceBackend> {
        Binding(
            get: { InferenceBackend(config.wrappedValue.backend) },
            set: { config.wrappedValue.backend = $0.contract },
        )
    }

    private func float(_ value: Binding<UInt32>) -> Binding<Float> {
        Binding(
            get: { Float(value.wrappedValue) },
            set: { value.wrappedValue = UInt32(clamping: Int(max($0, 0).rounded())) },
        )
    }
}
