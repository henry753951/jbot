import JBotContracts
import JBotDesign
import JBotSync
import SwiftUI

struct DriveParamsSection: View {
    let sync: SyncClient

    var body: some View {
        SyncedStateSection(
            "Drive Parameters",
            topic: Topics.driveParams,
            sync: sync,
            footer: "Written by calibration. Changes apply to the robot as soon as you send them.",
            prepare: { draft in
                var value = draft
                // The Calibration sheet owns adaptive trim, even while a settings draft is open.
                if let latest = sync.latest(Topics.driveParams) { value.adaptiveTrim = latest.adaptiveTrim }
                return value
            },
            isValid: { params in
                (0 ... 1).contains(params.maxDuty)
                    && (0 ..< 1).contains(params.leftDeadband)
                    && (0 ..< 1).contains(params.rightDeadband)
                    && params.trackWidthM > 0
                    && params.commandTimeoutMs > 0
            },
        ) { params in
            NumberRow("Max duty", value: params.maxDuty)
            NumberRow("Left speed per duty", value: params.leftMpsPerDuty, unit: "m/s")
            NumberRow("Right speed per duty", value: params.rightMpsPerDuty, unit: "m/s")
            NumberRow("Left deadband", value: params.leftDeadband)
            NumberRow("Right deadband", value: params.rightDeadband)
            NumberRow("Track width", value: params.trackWidthM, unit: "m")
            LabeledContent("Command timeout") {
                HStack(spacing: Spacing.xSmall) {
                    TextField("Command timeout", value: params.commandTimeoutMs, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                    Text("ms")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
