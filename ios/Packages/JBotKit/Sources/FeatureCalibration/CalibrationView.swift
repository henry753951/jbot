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

    public init(sync: SyncClient) {
        _model = State(initialValue: CalibrationModel(sync: sync))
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
                    StatusLabel(
                        model.status?.phase.title ?? String(localized: "Unknown"),
                        tone: model.status?.phase.tone ?? .neutral,
                    )
                }
                if let message = model.status?.message, !message.isEmpty {
                    Text(message)
                        .foregroundStyle(.secondary)
                }
            }

            if model.status?.phase == .succeeded {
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
                if model.sync.state == .connected {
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
