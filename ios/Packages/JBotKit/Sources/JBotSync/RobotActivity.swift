import JBotContracts

/// Motor output is not odometry. A turn includes a stationary inner wheel.
public enum WheelAction: Equatable, Sendable {
    case idle, forward, reverse, turning, timeout, unavailable

    public init(_ state: JBDriveState) {
        if state.timedOut {
            self = .timeout
        } else if !state.hasApplied {
            self = .unavailable
        } else {
            let left = state.applied.left
            let right = state.applied.right
            if left == 0, right == 0 { self = .idle }
            else if left * right <= 0 { self = .turning }
            else { self = left > 0 ? .forward : .reverse }
        }
    }

    public var isMoving: Bool {
        self == .forward || self == .reverse || self == .turning
    }
}

public enum RobotActivity: Equatable, Sendable {
    case offline, emergencyStop, pilotOffline, waiting
    case scheduled, calibrating(Float?), fitting
    case manual(WheelAction?), autonomous(WheelAction?)

    public init(control: ControlSummary, calibration: JBCalibrationStatus?, wheels: WheelAction?) {
        guard control.isRobotOnline else { self = .offline; return }
        guard !control.isEstopped else { self = .emergencyStop; return }
        if case .autonomous = control.mode, !control.isPilotOnline {
            self = .pilotOffline
            return
        }
        // Scheduling starts before exclusive control, fitting continues after
        // release. A live motor command takes priority during either interval.
        if control.mode == .calibrating || wheels == nil || wheels == .idle {
            if let calibration, calibration.phase == .running {
                self = calibration.progress >= 1 ? .fitting : .calibrating(calibration.progress)
                return
            }
            if calibration?.phase == .scheduled {
                self = .scheduled
                return
            }
        }
        self = switch control.mode {
        case .manual: .manual(wheels)
        case .autonomous: .autonomous(wheels)
        case .calibrating: .calibrating(nil)
        case .estopped: .emergencyStop
        case .unknown: .waiting
        }
    }
}

public extension JBDriveObservation {
    /// The observation clock and the peer join timestamp are both in hub time.
    func isRecent(for control: ControlSummary, at now: UInt64, trim: Bool = false) -> Bool {
        guard let robot = control.presence.robot, let phone = control.presence.phone, windows > 0,
              capturedAtUnixNs >= max(robot.connectedAtUnixNs, phone.connectedAtUnixNs),
              capturedAtUnixNs > 0, now >= capturedAtUnixNs else { return false }
        return now - capturedAtUnixNs < (trim ? 1_500_000_000 : 30_000_000_000)
    }
}
