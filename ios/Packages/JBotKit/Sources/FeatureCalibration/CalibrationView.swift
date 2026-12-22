import JBotContracts
import JBotDesign
import JBotSync
import SwiftUI

/// Starts, schedules and follows the robot's drive self-calibration. Meant to
/// be set up with the phone in hand before strapping it to the robot. Present
/// it in a sheet.
public struct CalibrationView: View {
    @State private var model: CalibrationModel
    @State private var delay = StartDelay.thirtySeconds
    @State private var customDelaySeconds = 90
    @State private var pendingStart: PendingStart?
    @Environment(\.dismiss) private var dismiss

    public init(sync: SyncClient, control: RobotControl) {
        _model = State(initialValue: CalibrationModel(sync: sync, control: control))
    }

    public var body: some View {
        NavigationStack {
            Group {
                if model.isActive, let status = model.status {
                    CalibrationProgressView(
                        status: status,
                        startDate: model.scheduledStart,
                        isCancelling: model.isSending,
                        onCancel: { Task { await model.cancel() } },
                    )
                    .transition(.opacity)
                } else {
                    form
                        .transition(.opacity)
                }
            }
            .animation(.default, value: model.isActive)
            .navigationTitle("Calibration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
            .confirmationDialog(
                "The robot will move on its own",
                isPresented: Binding(get: { pendingStart != nil }, set: { if !$0 { pendingStart = nil } }),
                titleVisibility: .visible,
                presenting: pendingStart,
            ) { start in
                Button(start.confirmTitle) {
                    Task { await model.start(after: start.delay) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(
                    "It drives short straight runs and turns in place. Mount the phone and clear about a metre around the robot.",
                )
            }
            .alert(
                "Calibration Request Failed",
                isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } }),
                presenting: model.failure,
            ) { _ in
                Button("OK") {}
            } message: { failure in
                Text(failure)
            }
        }
        .task { await model.followStatus() }
    }

    private var form: some View {
        Form {
            Section("Status") {
                LabeledContent("Robot") {
                    if !model.control.summary.isRobotOnline {
                        StatusLabel(
                            model.control.summary.isConnected ? "Robot offline" : "Hub disconnected",
                            tone: .negative,
                        )
                    } else if model.control.summary.isEstopped {
                        StatusLabel("Emergency stop", tone: .negative)
                    } else { StatusLabel(
                        model.status?.phase.title ?? String(localized: "Unknown"),
                        tone: model.status?.phase.tone ?? .neutral,
                    ) }
                }
                if model.control.summary.isRobotOnline, let message = model.status?.message, !message.isEmpty {
                    Text(message)
                        .foregroundStyle(.secondary)
                }
            }

            WheelResponse(sync: model.sync, control: model.control)
            if model.control.summary.isRobotOnline, model.status?.phase == .succeeded {
                CalibrationResultSection(sync: model.sync)
            }

            Section {
                Picker("Start in", selection: $delay) {
                    ForEach(StartDelay.allCases, id: \.self) { delay in
                        Text(delay.title).tag(delay)
                    }
                }
                if delay == .custom {
                    Stepper(value: $customDelaySeconds, in: 5 ... 600, step: 5) {
                        LabeledContent("Delay", value: selectedDelay.formatted(.delay))
                            .monospacedDigit()
                    }
                }
                Button {
                    pendingStart = PendingStart(delay: selectedDelay)
                } label: {
                    Label("Start in \(selectedDelay.formatted(.delay))", systemImage: "timer")
                }
                .disabled(!model.canStart || !model.sync.clock.isSynchronized)
                Button {
                    pendingStart = PendingStart(delay: nil)
                } label: {
                    Label("Start Now", systemImage: "play.fill")
                }
                .disabled(!model.canStart)
            } header: {
                Text("Start")
            } footer: {
                if model.control.summary.isEstopped { Text("Release the emergency stop before starting calibration.") }
                else if model.sync.state == .connected,
                        !model.control.summary.isRobotOnline { Text("Connect the robot to start calibration.") }
                else if model.sync.state == .connected {
                    Text("Schedule a start, then strap the phone to the robot. The countdown stays on screen.")
                } else {
                    Text(
                        "Connect to the hub in Settings to calibrate. The robot runs the calibration and needs this phone's position while it moves.",
                    )
                }
            }
        }
    }

    private var selectedDelay: Duration {
        delay.duration ?? .seconds(customDelaySeconds)
    }
}

private struct PendingStart {
    /// Nil starts immediately.
    let delay: Duration?

    var confirmTitle: String {
        guard let delay else { return String(localized: "Start Now") }
        return String(localized: "Start in \(delay.formatted(.delay))")
    }
}

private enum StartDelay: CaseIterable {
    case fifteenSeconds
    case thirtySeconds
    case oneMinute
    case custom

    var duration: Duration? {
        switch self {
        case .fifteenSeconds: .seconds(15)
        case .thirtySeconds: .seconds(30)
        case .oneMinute: .seconds(60)
        case .custom: nil
        }
    }

    var title: String {
        duration?.formatted(.delay) ?? String(localized: "Custom")
    }
}

private extension FormatStyle where Self == Duration.UnitsFormatStyle {
    static var delay: Duration.UnitsFormatStyle {
        .units(allowed: [.minutes, .seconds], width: .abbreviated)
    }
}

extension JBCalibrationPhase {
    var title: String {
        switch self {
        case .unspecified, .UNRECOGNIZED: String(localized: "Unknown")
        case .idle: String(localized: "Idle")
        case .scheduled: String(localized: "Scheduled")
        case .running: String(localized: "Running")
        case .succeeded: String(localized: "Calibrated")
        case .failed: String(localized: "Failed")
        }
    }

    var tone: StatusTone {
        switch self {
        case .unspecified, .UNRECOGNIZED, .idle: .neutral
        case .scheduled, .running: .pending
        case .succeeded: .positive
        case .failed: .negative
        }
    }
}

private struct WheelResponse: View {
    let sync: SyncClient
    let control: RobotControl
    @State private var params: JBDriveParams?
    @State private var reading: JBDriveObservation?

    var body: some View {
        Section {
            Toggle("Adaptive trim", isOn: Binding(get: { params?.adaptiveTrim ?? false }, set: { enabled in
                guard control.summary.isRobotOnline, var latest = sync.latest(Topics.driveParams) else { return }
                latest.adaptiveTrim = enabled
                sync.publish(Topics.driveParams, latest)
            }))
            .disabled(!control.summary.isRobotOnline || params == nil)
            TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                let now = sync.clock.hubTime(at: timeline.date)
                if let reading, sync.clock.isSynchronized, reading.isRecent(for: control.summary, at: now) {
                    LabeledContent(
                        "Left / right",
                        value: String(
                            format: "%+.1f%% / %+.1f%%",
                            (reading.leftRatio - 1) * 100,
                            (reading.rightRatio - 1) * 100,
                        ),
                    )
                    Text("\(reading.windows) samples · spread \(reading.spread * 100, specifier: "%.1f")%")
                    if params?.adaptiveTrim == true, reading.leftTrim > 0 || reading.rightTrim > 0,
                       reading.isRecent(for: control.summary, at: now, trim: true)
                    {
                        LabeledContent(
                            "Latest forward trim · L / R",
                            value: String(format: "%.1f%% / %.1f%%", reading.leftTrim * 100, reading.rightTrim * 100),
                        )
                    }
                    if reading.checkCalibration {
                        Label("Check wheel grip and phone mount.", systemImage: "exclamationmark.triangle")
                    } else if reading.windows < 5 || reading.spread > 0.04 {
                        Text("Waiting for consistent readings")
                    } else if max(abs(reading.leftRatio - 1), abs(reading.rightRatio - 1)) > 0.08 {
                        Text("Wheel response differs from the model.")
                    } else {
                        Text("Monitoring wheel response")
                    }
                } else {
                    Text("Requires a calibrated phone mount and steady forward travel with tracking.")
                }
            }
            .font(.subheadline)
        } header: { Text("Wheel response") } footer: {
            Text(
                "Adaptive trim can reduce the faster wheel’s output above deadband by up to 4% during straight forward travel. It preserves the calibrated model.",
            )
        }
        .task { for await value in sync.subscribe(Topics.driveParams) { params = value } }
        .task { for await value in sync.subscribe(Topics.calibrationObservation) { reading = value } }
    }
}
