import JBotContracts
import JBotDesign
import JBotSync
import SwiftUI

struct ActivityLabel: View {
    let control: RobotControl
    let sync: SyncClient
    let isVisible: Bool
    @Binding var wheels: WheelAction?
    @State private var calibration: JBCalibrationStatus?

    var body: some View {
        let activity = RobotActivity(control: control.summary, calibration: calibration, wheels: wheels)
        StatusLabel(activity.title, tone: activity.tone)
            .monospacedDigit()
            .task(id: isVisible) {
                guard isVisible else { calibration = nil; return }
                for await value in sync.subscribe(Topics.calibrationStatus) {
                    calibration = value
                }
            }
    }
}

private extension RobotActivity {
    var tone: StatusTone {
        switch self {
        case .offline, .emergencyStop, .pilotOffline: .negative
        case .calibrating, .fitting, .scheduled, .waiting: .pending
        case let .manual(action), let .autonomous(action):
            action == .timeout || action == .unavailable ? .pending : .positive
        }
    }

    var title: String {
        switch self {
        case .offline: String(localized: "Robot Offline")
        case .emergencyStop: String(localized: "Emergency stop")
        case .pilotOffline: String(localized: "Pilot offline")
        case .waiting: String(localized: "Waiting for state")
        case .scheduled: String(localized: "Calibration scheduled")
        case .fitting: String(localized: "Fitting calibration")
        case .calibrating(nil): String(localized: "Calibrating")
        case let .calibrating(.some(progress)):
            String(localized: "Calibrating · \(progress.formatted(.percent.precision(.fractionLength(0))))")
        case .manual(nil): String(localized: "Manual control")
        case .autonomous(nil): String(localized: "Pilot control")
        case let .manual(.some(action)): String(localized: "Manual · \(action.title)")
        case let .autonomous(.some(action)): String(localized: "Auto · \(action.title)")
        }
    }
}

private extension WheelAction {
    var title: String {
        switch self {
        case .idle: String(localized: "Idle")
        case .forward: String(localized: "Forward")
        case .reverse: String(localized: "Reverse")
        case .turning: String(localized: "Turning")
        case .timeout: String(localized: "Command timeout")
        case .unavailable: String(localized: "No wheel data")
        }
    }
}

struct WheelCheck: View {
    let sync: SyncClient
    let control: RobotControl
    @State private var reading: JBDriveObservation?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reading, reading.checkCalibration {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if sync.clock.isSynchronized, reading.isRecent(
                        for: control.summary,
                        at: sync.clock.hubTime(at: context.date),
                    ) {
                        Label("Check wheel grip and phone mount.", systemImage: "exclamationmark.triangle")
                    }
                }
            }
        }
        .task {
            for await value in sync.subscribe(Topics.calibrationObservation) {
                reading = value
            }
        }
    }
}
