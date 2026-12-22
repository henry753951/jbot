import Foundation
import JBotContracts
import JBotSync
import Observation

@MainActor
@Observable
final class CalibrationModel {
    private(set) var status: JBCalibrationStatus?
    private(set) var isSending = false
    /// The last failed request, shown until dismissed.
    var failure: String?

    let sync: SyncClient

    let control: RobotControl

    init(sync: SyncClient, control: RobotControl) {
        self.control = control
        self.sync = sync
    }

    /// A countdown or a run is in progress on the robot.
    var isActive: Bool {
        control.summary.isRobotOnline && !control.summary
            .isEstopped && (status?.phase == .scheduled || status?.phase == .running)
    }

    var canStart: Bool {
        control.summary.modeLock == nil && control.summary.mode != .unknown && status != nil && !isSending && !isActive
    }

    /// The local date the hub will start at, while scheduled.
    var scheduledStart: Date? {
        guard let status, status.phase == .scheduled, status.startAtUnixNs != 0 else { return nil }
        return sync.clock.date(atHubTime: status.startAtUnixNs)
    }

    func followStatus() async {
        for await status in sync.subscribe(Topics.calibrationStatus) {
            self.status = status
        }
    }

    /// Starts now, or after `delay` on the hub's clock.
    func start(after delay: Duration?) async {
        guard canStart else { return }
        var request = JBStartCalibration()
        if let delay {
            request.startAtUnixNs = sync.clock.hubTime(at: .now.addingTimeInterval(delay / .seconds(1)))
        }
        await send { try await $0.call(Topics.calibrationStart, request) }
    }

    func cancel() async {
        await send { try await $0.call(Topics.calibrationCancel, JBCancelCalibration()) }
    }

    private func send(_ request: (SyncClient) async throws -> Void) async {
        isSending = true
        defer { isSending = false }
        do {
            try await request(sync)
        } catch {
            failure = error.localizedDescription
        }
    }
}
