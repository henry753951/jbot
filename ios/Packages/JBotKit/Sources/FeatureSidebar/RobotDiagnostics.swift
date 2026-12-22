import JBotContracts
import JBotDesign
import JBotSync
import SwiftUI

struct RobotDiagnostics: View {
    let sync: SyncClient
    let control: RobotControl
    @State private var params: JBDriveParams?
    @State private var reading: JBDriveObservation?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if control.summary.isRobotOnline {
            VStack(alignment: .leading, spacing: Spacing.medium) {
                if let params {
                    if let reading, reading.windows > 0, sync.clock.isSynchronized {
                        TimelineView(.periodic(from: .now, by: 0.25)) { context in
                            let now = sync.clock.hubTime(at: context.date)
                            wheels(
                                params,
                                sample: reading.isRecent(for: control.summary, at: now) ? reading : nil,
                                freshTrim: reading.isRecent(for: control.summary, at: now, trim: true),
                            )
                        }
                    } else {
                        wheels(params, sample: nil, freshTrim: false)
                    }
                    VStack(spacing: Spacing.small) {
                        LabeledContent("Track width") { Text("\(params.trackWidthM * 100, specifier: "%.1f") cm") }
                        LabeledContent("Max duty") { Text("\(params.maxDuty * 100, specifier: "%.0f")%") }
                        LabeledContent("Command timeout") { Text("\(params.commandTimeoutMs) ms") }
                    }
                } else {
                    Text("Waiting for the drive model…").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.small)
            .font(.footnote)
            .monospacedDigit()
            .task {
                for await value in sync.subscribe(Topics.driveParams) { params = value }
            }
            .task {
                for await value in sync.subscribe(Topics.calibrationObservation) { reading = value }
            }
        }
    }

    private func wheels(_ model: JBDriveParams, sample: JBDriveObservation?, freshTrim: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            Grid(alignment: .trailing, horizontalSpacing: Spacing.medium, verticalSpacing: Spacing.small) {
                if !typeSize.isAccessibilitySize {
                    GridRow {
                        Text("Wheel model")
                            .gridColumnAlignment(.leading)
                        Text("Left")
                        Text("Right")
                    }
                    .fontWeight(.semibold)
                }
                metric("Speed per duty (m/s)", model.leftMpsPerDuty, model.rightMpsPerDuty, format: "%.3f")
                metric("Deadband", model.leftDeadband * 100, model.rightDeadband * 100, format: "%.1f%%")
                if let sample {
                    metric(
                        "Response vs. model",
                        (sample.leftRatio - 1) * 100,
                        (sample.rightRatio - 1) * 100,
                        format: "%+.1f%%",
                    )
                    if model.adaptiveTrim, freshTrim, sample.leftTrim > 0 || sample.rightTrim > 0 {
                        metric("Trim reduction", sample.leftTrim * 100, sample.rightTrim * 100, format: "%.1f%%")
                    }
                }
            }
            Group {
                if let sample {
                    Text("\(sample.windows) samples · spread \(sample.spread * 100, specifier: "%.1f")%")
                } else {
                    Text("Waiting for steady forward travel with tracking.")
                }
                if !model.adaptiveTrim {
                    Text("Adaptive trim off")
                } else if !freshTrim || sample == nil || (sample?.leftTrim == 0 && sample?.rightTrim == 0) {
                    Text("Adaptive trim on")
                }
            }
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func metric(
        _ title: LocalizedStringKey,
        _ left: Float,
        _ right: Float,
        format: String,
    ) -> some View {
        let lhs = String(format: format, left)
        let rhs = String(format: format, right)
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                Text(title).foregroundStyle(.secondary)
                Text("Left \(lhs)")
                Text("Right \(rhs)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            GridRow {
                Text(title).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                Text(lhs).accessibilityLabel("Left \(lhs)")
                Text(rhs).accessibilityLabel("Right \(rhs)")
            }
            .accessibilityElement(children: .combine)
        }
    }
}
