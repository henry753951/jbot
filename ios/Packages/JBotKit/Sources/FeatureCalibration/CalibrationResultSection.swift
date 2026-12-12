import JBotContracts
import JBotSync
import SwiftUI

/// The values the last calibration wrote, as the hub retains them.
struct CalibrationResultSection: View {
    let sync: SyncClient
    @State private var params: JBDriveParams?
    @State private var mount: JBPhoneMount?

    var body: some View {
        Section {
            if let params {
                ValueRow("Left speed per duty", params.leftMpsPerDuty, unit: "m/s")
                ValueRow("Right speed per duty", params.rightMpsPerDuty, unit: "m/s")
                ValueRow("Left deadband", params.leftDeadband)
                ValueRow("Right deadband", params.rightDeadband)
                ValueRow("Track width", params.trackWidthM, unit: "m")
            }
            if let mount {
                ValueRow("Phone forward", mount.forwardM, unit: "m")
                ValueRow("Phone left", mount.leftM, unit: "m")
                ValueRow("Phone yaw", mount.yawRad * 180 / .pi, unit: "°")
            }
        } header: {
            Text("Result")
        } footer: {
            Text("Saved on the robot. Adjust them by hand in Settings.")
        }
        .task {
            for await params in sync.subscribe(Topics.driveParams) {
                self.params = params
            }
        }
        .task {
            for await mount in sync.subscribe(Topics.spatialPhoneMount) {
                self.mount = mount
            }
        }
    }
}

private struct ValueRow: View {
    let title: LocalizedStringKey
    let value: Float
    let unit: String?

    init(_ title: LocalizedStringKey, _ value: Float, unit: String? = nil) {
        self.title = title
        self.value = value
        self.unit = unit
    }

    var body: some View {
        LabeledContent(title) {
            Text("\(value.formatted(.number.precision(.fractionLength(0 ... 3)))) \(unit ?? "")")
                .monospacedDigit()
        }
    }
}
