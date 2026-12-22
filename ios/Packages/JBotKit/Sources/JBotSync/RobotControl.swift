import JBotContracts
import Observation

/// Who the hub says is online, grouped by role, each group in connection order.
public struct PresenceSummary: Equatable, Sendable {
    public var robot: JBPeer?
    public var phone: JBPeer?
    public var services: [JBPeer] = []
    public var dashboards: [JBPeer] = []
    /// Phones other than this one.
    public var otherPhones: [JBPeer] = []

    /// `selfName` is this phone's `Hello.client_name`, left out of `otherPhones`.
    public init(_ presence: JBPresence?, selfName: String) {
        for peer in presence?.peers ?? [] {
            if peer.role == .phone, phone == nil { phone = peer }
            switch peer.role {
            case .robot where robot == nil: robot = peer
            case .service: services.append(peer)
            case .dashboard: dashboards.append(peer)
            case .phone where peer.name != selfName: otherPhones.append(peer)
            default: break
            }
        }
    }
}

/// The robot's control mode as the phone should show and offer it.
public struct ControlSummary: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        /// No `control/state` yet: the robot has never connected to this hub.
        case unknown
        case manual
        case autonomous(pilot: JBSender?)
        case calibrating
        case estopped(by: JBSender?, reason: String)
    }

    /// Why the mode cannot be switched now.
    public enum ModeLock: Equatable, Sendable {
        case notConnected
        case robotOffline
        case estopped
        case calibrating
    }

    /// Something on the robot that needs the user, shown even outside the control centre.
    public enum Alert: Equatable, Sendable {
        case estopped
        case robotOffline
    }

    public var mode: Mode
    public var presence: PresenceSummary
    public var isConnected: Bool
    public private(set) var isPilotOnline = false

    /// `state` and `presence` are the latest retained values; they are
    /// ignored while not connected, since they may be stale.
    public init(state: JBControlState?, presence: JBPresence?, isConnected: Bool, selfName: String) {
        self.isConnected = isConnected
        self.presence = PresenceSummary(isConnected ? presence : nil, selfName: selfName)
        guard isConnected, let state else {
            mode = .unknown
            return
        }
        if state.mode == .autonomous, state.hasPilot {
            isPilotOnline = presence?.peers
                .contains { $0.role == state.pilot.role && $0.name == state.pilot.name } == true
        }
        mode = switch state.mode {
        case .manual: .manual
        case .autonomous: .autonomous(pilot: state.hasPilot ? state.pilot : nil)
        case .calibration: .calibrating
        case .estopped: .estopped(by: state.hasEstoppedBy ? state.estoppedBy : nil, reason: state.estopReason)
        case .unspecified, .UNRECOGNIZED: .unknown
        }
    }

    public var isRobotOnline: Bool {
        presence.robot != nil
    }

    public var isEstopped: Bool {
        if case .estopped = mode { true } else { false }
    }

    public var modeLock: ModeLock? {
        if !isConnected { return .notConnected }
        if isEstopped { return .estopped }
        if !isRobotOnline { return .robotOffline }
        if mode == .calibrating { return .calibrating }
        return nil
    }

    /// Who may be named pilot for AUTONOMOUS: the services online now. Empty
    /// means AUTONOMOUS cannot be offered.
    public var pilots: [JBSender] {
        presence.services.map { peer in
            var sender = JBSender()
            sender.role = peer.role
            sender.name = peer.name
            return sender
        }
    }

    public var alert: Alert? {
        guard isConnected else { return nil }
        if isEstopped { return .estopped }
        if !isRobotOnline { return .robotOffline }
        return nil
    }
}

/// Follows `control/state` and `hub/presence` and sends the control commands.
/// The robot owns the mode; this only asks for changes and shows what the
/// robot reports back.
@MainActor
@Observable
public final class RobotControl {
    public private(set) var state: JBControlState?
    public private(set) var presence: JBPresence?
    /// `summary.alert`, stored so views that show only the alert are not
    /// invalidated by every presence update (round trips change every few seconds).
    public private(set) var alert: ControlSummary.Alert?

    @ObservationIgnored private let sync: SyncClient

    public static let estopReason = "Stopped from the phone"

    public init(sync: SyncClient) {
        self.sync = sync
    }

    public var summary: ControlSummary {
        ControlSummary(
            state: state,
            presence: presence,
            isConnected: sync.state == .connected,
            selfName: sync.clientName,
        )
    }

    /// The name this phone has on the hub, to recognise its own actions.
    public var selfName: String {
        sync.clientName
    }

    /// Follows the robot's state until cancelled.
    public func run() async {
        async let state: Void = followState()
        async let presence: Void = followPresence()
        async let alert: Void = followAlert()
        _ = await (state, presence, alert)
    }

    private func followState() async {
        for await state in sync.subscribe(Topics.controlState) {
            self.state = state
        }
    }

    private func followAlert() async {
        for await alert in Observations({ [unowned self] in summary.alert }) where alert != self.alert {
            self.alert = alert
        }
    }

    private func followPresence() async {
        for await presence in sync.subscribe(Topics.hubPresence) {
            self.presence = presence
        }
    }

    /// Whether the hub link is down but being re-established, so a command
    /// sent now waits for it rather than failing.
    public var isReconnecting: Bool {
        switch sync.state {
        case .connecting, .waitingToRetry: true
        case .connected, .disconnected, .tokenRejected: false
        }
    }

    /// Asks the robot to stop and latch. Anyone may; it succeeds once the robot
    /// accepts. While the link is reconnecting, or drops before the reply, it
    /// keeps trying for up to `patience`: one tap must not be lost to a blip.
    public func engageEstop(patience: Duration = .seconds(10)) async throws {
        var estop = JBSetEstop()
        estop.engaged = true
        estop.reason = Self.estopReason
        let deadline = ContinuousClock.now + patience
        while true {
            do {
                try await waitForConnection(until: deadline)
                try await sync.call(Topics.controlEstop, estop)
                return
            } catch {
                let isLinkError = error as? CallError == .notConnected || error as? CallError == .connectionLost
                guard isLinkError, isReconnecting, ContinuousClock.now < deadline else { throw error }
            }
        }
    }

    private func waitForConnection(until deadline: ContinuousClock.Instant) async throws {
        guard sync.state != .connected else { return }
        guard isReconnecting else { throw CallError.notConnected }
        try await withThrowingTaskGroup { group in
            group.addTask { await self.connection() }
            group.addTask {
                try await Task.sleep(until: deadline)
                throw CallError.notConnected
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    private func connection() async {
        let sync = sync
        for await connected in Observations({ sync.state == .connected }) where connected {
            return
        }
    }

    /// Clears the e-stop; the robot returns to MANUAL.
    public func releaseEstop() async throws {
        try await sync.call(Topics.controlEstop, JBSetEstop())
    }

    public func setManual() async throws {
        var request = JBSetControlMode()
        request.mode = .manual
        try await sync.call(Topics.controlSetMode, request)
    }

    /// Hands driving to `pilot`, one of `summary.pilots`.
    public func setAutonomous(pilot: JBSender) async throws {
        var request = JBSetControlMode()
        request.mode = .autonomous
        request.pilot = pilot
        try await sync.call(Topics.controlSetMode, request)
    }
}
