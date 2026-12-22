import JBotContracts
import JBotSync
import Testing

private func peer(_ role: JBRole, _ name: String, roundTripUs: UInt32 = 0) -> JBPeer {
    var peer = JBPeer()
    peer.role = role
    peer.name = name
    peer.roundTripUs = roundTripUs
    return peer
}

private func sender(_ role: JBRole, _ name: String) -> JBSender {
    var sender = JBSender()
    sender.role = role
    sender.name = name
    return sender
}

private func presence(_ peers: JBPeer...) -> JBPresence {
    var presence = JBPresence()
    presence.peers = peers
    return presence
}

private func controlState(_ mode: JBControlMode) -> JBControlState {
    var state = JBControlState()
    state.mode = mode
    return state
}

private let everyone = presence(
    peer(.robot, "jetbot"),
    peer(.phone, "me"),
    peer(.service, "inference"),
    peer(.dashboard, "laptop"),
    peer(.phone, "other phone"),
)

struct ControlSummaryTests {
    private func summary(
        _ state: JBControlState?,
        _ presence: JBPresence? = everyone,
        connected: Bool = true,
    ) -> ControlSummary {
        ControlSummary(state: state, presence: presence, isConnected: connected, selfName: "me")
    }

    @Test func `presence is grouped by role without this phone`() {
        let online = PresenceSummary(everyone, selfName: "me")
        #expect(online.robot?.name == "jetbot")
        #expect(online.services.map(\.name) == ["inference"])
        #expect(online.dashboards.map(\.name) == ["laptop"])
        #expect(online.otherPhones.map(\.name) == ["other phone"])
    }

    @Test func `manual with the robot online can switch`() {
        let control = summary(controlState(.manual))
        #expect(control.mode == .manual)
        #expect(control.modeLock == nil)
        #expect(control.alert == nil)
    }

    @Test func `online services are the pilots`() {
        #expect(summary(controlState(.manual)).pilots == [sender(.service, "inference")])
        let noServices = presence(peer(.robot, "jetbot"), peer(.dashboard, "laptop"))
        #expect(summary(controlState(.manual), noServices).pilots.isEmpty)
    }

    @Test func `autonomous names its pilot`() {
        var state = controlState(.autonomous)
        state.pilot = sender(.service, "inference")
        #expect(summary(state).mode == .autonomous(pilot: sender(.service, "inference")))
    }

    @Test func `an e-stop locks the mode and says who and why`() {
        var state = controlState(.estopped)
        state.estoppedBy = sender(.dashboard, "laptop")
        state.estopReason = "too close to the stairs"
        let control = summary(state, presence())
        #expect(control.mode == .estopped(by: sender(.dashboard, "laptop"), reason: "too close to the stairs"))
        #expect(control.modeLock == .estopped)
        #expect(control.alert == .estopped)
    }

    @Test func `a missing robot locks the mode and raises an alert`() {
        let control = summary(controlState(.manual), presence(peer(.service, "inference")))
        #expect(!control.isRobotOnline)
        #expect(control.modeLock == .robotOffline)
        #expect(control.alert == .robotOffline)
    }

    @Test func `calibration locks the mode`() {
        let control = summary(controlState(.calibration))
        #expect(control.mode == .calibrating)
        #expect(control.modeLock == .calibrating)
        #expect(control.alert == nil)
    }

    @Test func `stale state is ignored while disconnected`() {
        let control = summary(controlState(.estopped), connected: false)
        #expect(control.mode == .unknown)
        #expect(control.presence.robot == nil)
        #expect(control.modeLock == .notConnected)
        #expect(control.alert == nil)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RobotControlTests {
    let transport = InMemoryTransport()
    let client: SyncClient
    let control: RobotControl
    let endpoint = HubEndpoint(host: "hub.test", port: 8765)!

    init() {
        client = SyncClient(
            clientName: "test-phone",
            transport: transport,
            datagramTransport: InMemoryDatagramTransport(),
        )
        control = RobotControl(sync: client)
    }

    private func nextCall(_ hub: HubPeer) async throws -> JBCall {
        while let frame = try await hub.nextFrame() {
            if case let .call(call) = frame.body { return call }
        }
        throw CancellationError()
    }

    @Test func `engaging the e-stop asks the robot and shows its answer`() async throws {
        let following = Task { await control.run() }
        let hub = try await connectedHub(client, endpoint, transport)

        let engaging = Task { try await control.engageEstop() }
        let call = try await nextCall(hub)
        #expect(call.topic == Topics.controlEstop.name)
        let request = try JBSetEstop(serializedBytes: call.payload)
        #expect(request.engaged)
        #expect(request.reason == RobotControl.estopReason)
        try await hub.reply(to: call)
        try await engaging.value

        var state = controlState(.estopped)
        state.estoppedBy = sender(.phone, "test-phone")
        state.estopReason = request.reason
        try await hub.publish(Topics.controlState, state, seq: 1)
        await waitUntil { control.summary.isEstopped }
        #expect(control.summary.mode == .estopped(by: sender(.phone, control.selfName), reason: request.reason))
        await waitUntil { control.alert == .estopped }

        following.cancel()
        client.disconnect()
    }

    @Test func `the e-stop pressed while reconnecting is sent once the hub is back`() async throws {
        let client = SyncClient(
            clientName: "test-phone",
            transport: transport,
            datagramTransport: InMemoryDatagramTransport(),
            reconnectPolicy: ReconnectPolicy(initialDelay: .milliseconds(50), maxDelay: .milliseconds(50)),
        )
        let control = RobotControl(sync: client)
        transport.refuseConnections(3)
        client.connect(to: endpoint)
        await waitUntil { control.isReconnecting && client.lastError != nil }

        let engaging = Task { try await control.engageEstop() }
        var peers = transport.peers.makeAsyncIterator()
        let hub = try #require(await peers.next())
        let call = try await nextCall(hub)
        #expect(try JBSetEstop(serializedBytes: call.payload).engaged)
        try await hub.reply(to: call)
        try await engaging.value
        client.disconnect()
    }

    @Test func `the e-stop is resent when the link drops before the reply`() async throws {
        let client = SyncClient(
            clientName: "test-phone",
            transport: transport,
            datagramTransport: InMemoryDatagramTransport(),
            reconnectPolicy: ReconnectPolicy(initialDelay: .milliseconds(5), maxDelay: .milliseconds(20)),
        )
        let control = RobotControl(sync: client)
        let firstHub = try await connectedHub(client, endpoint, transport)

        let engaging = Task { try await control.engageEstop() }
        _ = try await nextCall(firstHub)
        await firstHub.fail()

        var peers = transport.peers.makeAsyncIterator()
        let secondHub = try #require(await peers.next())
        let call = try await nextCall(secondHub)
        try await secondHub.reply(to: call)
        try await engaging.value
        client.disconnect()
    }

    @Test func `the e-stop fails at once when the user disconnected`() async {
        await #expect(throws: CallError.notConnected) { try await control.engageEstop() }
    }

    @Test func `the e-stop gives up when the hub stays unreachable`() async {
        transport.refuseConnections(.max)
        client.connect(to: endpoint)
        await waitUntil { control.isReconnecting }
        await #expect(throws: CallError.notConnected) {
            try await control.engageEstop(patience: .milliseconds(100))
        }
        client.disconnect()
    }

    @Test func `releasing the e-stop sends a release and reports a refusal`() async throws {
        let hub = try await connectedHub(client, endpoint, transport)

        let releasing = Task { try await control.releaseEstop() }
        let call = try await nextCall(hub)
        #expect(call.topic == Topics.controlEstop.name)
        #expect(try !JBSetEstop(serializedBytes: call.payload).engaged)
        try await hub.reply(to: call, error: "robot is calibrating")
        await #expect(throws: CallError.rejected("robot is calibrating")) { try await releasing.value }
        client.disconnect()
    }

    @Test func `autonomous hands driving to the chosen pilot`() async throws {
        let hub = try await connectedHub(client, endpoint, transport)
        let pilot = sender(.service, "inference")

        let switching = Task { try await control.setAutonomous(pilot: pilot) }
        var call = try await nextCall(hub)
        #expect(call.topic == Topics.controlSetMode.name)
        var request = try JBSetControlMode(serializedBytes: call.payload)
        #expect(request.mode == .autonomous)
        #expect(request.pilot == pilot)
        try await hub.reply(to: call)
        try await switching.value

        let back = Task { try await control.setManual() }
        call = try await nextCall(hub)
        request = try JBSetControlMode(serializedBytes: call.payload)
        #expect(request.mode == .manual)
        #expect(!request.hasPilot)
        try await hub.reply(to: call)
        try await back.value
        client.disconnect()
    }

    @Test func `presence from the hub fills the summary`() async throws {
        let following = Task { await control.run() }
        let hub = try await connectedHub(client, endpoint, transport)

        try await hub.publish(Topics.hubPresence, presence(peer(.robot, "jetbot", roundTripUs: 900)), seq: 1)
        await waitUntil { control.summary.isRobotOnline }
        #expect(control.summary.presence.robot?.roundTripUs == 900)

        following.cancel()
        client.disconnect()
    }
}

extension ControlSummaryTests {
    @Test func `drive activity follows wheel output including stopped and missing samples`() {
        var state = JBDriveState()
        #expect(WheelAction(state) == .unavailable)
        state.applied = JBWheelDuty()
        #expect(WheelAction(state) == .idle)
        state.applied.left = 0.2
        #expect(WheelAction(state) == .turning)
        state.applied.right = 0.3
        #expect(WheelAction(state) == .forward)
        state.applied.left = -0.2
        #expect(WheelAction(state) == .turning)
        state.applied.right = -0.2
        #expect(WheelAction(state) == .reverse)
        state.timedOut = true
        #expect(WheelAction(state) == .timeout)
    }

    @Test func `scheduling and fitting extend beyond exclusive calibration mode`() {
        let manual = summary(controlState(.manual))
        var status = JBCalibrationStatus()
        status.phase = .scheduled
        #expect(RobotActivity(control: manual, calibration: status, wheels: nil) == .scheduled)
        #expect(RobotActivity(control: manual, calibration: status, wheels: .forward) == .manual(.forward))
        status.phase = .running
        status.progress = 0.42
        let recording = summary(controlState(.calibration))
        #expect(RobotActivity(control: recording, calibration: status, wheels: .turning) == .calibrating(0.42))
        status.progress = 1
        #expect(RobotActivity(control: manual, calibration: status, wheels: .idle) == .fitting)
        status.phase = .succeeded
        #expect(RobotActivity(control: manual, calibration: status, wheels: .idle) == .manual(.idle))
    }

    @Test func `disconnection and emergency stop override stale telemetry`() {
        var status = JBCalibrationStatus()
        status.phase = .scheduled
        let offline = summary(controlState(.manual), connected: false)
        let stop = summary(controlState(.estopped))
        #expect(RobotActivity(control: offline, calibration: status, wheels: .forward) == .offline)
        #expect(RobotActivity(control: stop, calibration: status, wheels: .forward) == .emergencyStop)
        var auto = controlState(.autonomous)
        auto.pilot = sender(.service, "other")
        #expect(RobotActivity(control: summary(auto), calibration: nil, wheels: .reverse) == .pilotOffline)
        auto.pilot = sender(.service, "inference")
        #expect(RobotActivity(control: summary(auto), calibration: nil, wheels: .reverse) == .autonomous(.reverse))
    }

    @Test func `trim and traction prompts expire on their own clocks and on robot replacement`() {
        let control = summary(controlState(.manual))
        var data = JBDriveObservation()
        data.capturedAtUnixNs = 100
        data.windows = 5
        #expect(data.isRecent(for: control, at: 1_500_000_099, trim: true))
        #expect(!data.isRecent(for: control, at: 1_500_000_100, trim: true))
        #expect(data.isRecent(for: control, at: 1_500_000_100))
        #expect(!data.isRecent(for: control, at: 30_000_000_100))
        #expect(!data.isRecent(for: control, at: 99))
        #expect(!data.isRecent(for: summary(nil, connected: false), at: 200))
        var replacement = peer(.robot, "jetbot")
        let noPhone = summary(controlState(.manual), presence(replacement))
        #expect(!data.isRecent(for: noPhone, at: 200))
        replacement.connectedAtUnixNs = 150
        #expect(!data.isRecent(for: summary(controlState(.manual), presence(replacement, peer(.phone, "me"))), at: 200))
    }
}
