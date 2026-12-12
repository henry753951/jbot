import JBotContracts
import JBotDesign
import SwiftUI

/// Countdown and run progress, sized to be read from a few metres away with
/// the phone mounted on the robot.
struct CalibrationProgressView: View {
    let status: JBCalibrationStatus
    /// Local start time while scheduled.
    let startDate: Date?
    let isCancelling: Bool
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: Spacing.large) {
            Spacer(minLength: 0)
            Text(status.phase == .running ? "Calibrating" : "Starting in")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.secondary)
            readout
                .font(.system(size: 200, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.2)
                .contentTransition(.numericText(countsDown: true))
            if status.phase == .running {
                ProgressView(value: Double(status.progress))
                    .frame(maxWidth: 360)
            }
            (status.message.isEmpty ? Text(caption) : Text(verbatim: status.message))
                .font(.title3)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(role: .destructive, action: onCancel) {
                Label("Cancel Calibration", systemImage: "stop.fill")
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: 360)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .disabled(isCancelling)
        }
        .padding(Spacing.xLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var readout: some View {
        if status.phase == .running {
            Text(Double(status.progress), format: .percent.precision(.fractionLength(0)))
        } else if let startDate {
            Text(timerInterval: Date.now ... max(startDate, .now), countsDown: true, showsHours: false)
        } else {
            Text(verbatim: "–")
        }
    }

    private var caption: LocalizedStringKey {
        status.phase == .running ? "Keep clear of the robot." : "Put the phone on the robot and step back."
    }
}
