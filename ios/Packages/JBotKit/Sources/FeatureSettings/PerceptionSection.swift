import JBotPerception
import SwiftUI

struct PerceptionSection: View {
    @Bindable var perception: Perception

    var body: some View {
        let options = perception.options
        Section {
            Picker("Runs On", selection: Binding(get: { perception.options.backend }, set: perception.select)) {
                Text("Off").tag(InferenceBackend.off)
                Text("iPhone").tag(InferenceBackend.onDevice).disabled(perception.onDeviceUnavailableReason != nil)
                Text("Server").tag(InferenceBackend.remote).disabled(perception.serverUnavailableReason != nil)
            }.pickerStyle(.segmented)
        } footer: {
            if options.backend == .remote {
                Text(perception.serverUnavailableReason ?? "Sends camera images to the inference server.")
            } else if let reason = perception.onDeviceUnavailableReason {
                Text(reason)
            } else {
                Text("iPhone detects locally. Server sends camera images for processing.")
            }
        }
        Section {
            TuningSlider(
                title: "Confidence",
                value: Double(options.confidenceThreshold) * 100,
                range: 5 ... 95,
                step: 5,
                unit: "%",
            ) { value in
                perception.adjust { $0.confidenceThreshold = Float(value / 100) }
            }
            if options.backend != .off {
                let local = options.backend == .onDevice
                TuningSlider(
                    title: local ? "iPhone Detection" : "Server Upload",
                    value: options.maxFPS,
                    range: 1 ... (local ? PerceptionOptions.localMaxFPS : PerceptionOptions.phoneMaxFPS),
                    step: 1,
                    unit: " fps",
                ) { value in
                    perception.adjust { config in
                        if local { config.onDeviceMaxFps = UInt32(value) } else { config.maxFps = UInt32(value) }
                    }
                }
            }
        } footer: {
            Text(
                "Higher confidence hides uncertain matches. Lower frame rates reduce power use. Changes are shared with the dashboard when connected.",
            )
        }
        if options.backend == .remote {
            Section {
                DisclosureGroup("Server Image Settings") {
                    TuningSlider(
                        title: "Frame Size",
                        value: Double(options.frameMaxSide),
                        range: 320 ... 1920,
                        step: 32,
                        unit: " px",
                    ) { value in
                        perception.adjust { $0.frameMaxSide = UInt32(value) }
                    }
                    TuningSlider(
                        title: "Quality",
                        value: options.frameQuality * 100,
                        range: 5 ... 100,
                        step: 5,
                        unit: "%",
                    ) { value in
                        perception.adjust { $0.frameQuality = Float(value / 100) }
                    }
                    Picker("Frame Format", selection: $perception.imageFormat) {
                        Text("JPEG").tag(ImageFormat.jpeg)
                        Text("HEIC").tag(ImageFormat.heic)
                    }
                }
            }
        }
    }
}

private struct TuningSlider: View {
    let title: LocalizedStringKey
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    let commit: (Double) -> Void
    @State private var draft: Double?

    var body: some View {
        VStack {
            LabeledContent(title) { Text("\(Int((draft ?? value).rounded()))\(unit)").monospacedDigit() }
            Slider(
                value: Binding(
                    get: { draft ?? min(range.upperBound, max(range.lowerBound, value)) },
                    set: { draft = $0 },
                ),
                in: range,
                step: step,
            ) {
                Text(title)
            } onEditingChanged: { editing in
                if !editing, let draft {
                    commit(draft)
                    self.draft = nil
                }
            }
        }
    }
}
