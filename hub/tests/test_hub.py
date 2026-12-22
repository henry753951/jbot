from pathlib import Path

import pytest

import jbot_hub.sync.hub
from jbot import topics
from jbot.topics import Kind, Owner, Topic
from jbot.v1.calibration_pb2 import StartCalibration
from jbot.v1.control_pb2 import ControlState, SetEstop
from jbot.v1.drive_pb2 import DriveCommand, DriveParams, DriveState
from jbot.v1.hub_pb2 import Peer, Presence
from jbot.v1.perception_pb2 import CameraFrame, Detections
from jbot.v1.spatial_pb2 import PhonePose
from jbot.v1.sync_pb2 import (
    CLOSE_CODE_SERVE_CONFLICT,
    CLOSE_CODE_TOKEN_REJECTED,
    ROLE_DASHBOARD,
    ROLE_PHONE,
    ROLE_ROBOT,
    ROLE_SERVICE,
    ROLE_UNSPECIFIED,
    AttachDatagram,
    Call,
    Frame,
    Hello,
    Publish,
    Reply,
    Role,
    Sender,
    Serve,
    Subscribe,
    TimeSync,
    Welcome,
)
from jbot_hub.sync import (
    MAX_DATAGRAM_BYTES,
    DatagramChannel,
    Hub,
    ProtocolError,
    hub_now_ns,
)


class Client:
    def __init__(self, hub: Hub, name: str = "test") -> None:
        self.name = name
        self.received: list[Frame] = []
        self.streams: list[str | None] = []
        """For each received frame, the stream it supersedes older frames of."""
        self.closed: tuple[int, str] | None = None
        """The close code and reason the hub closed the connection with."""
        self.session = hub.connect(self._receive, self._close)

    def _receive(self, data: bytes, stream: str | None) -> None:
        self.received.append(Frame.FromString(data))
        self.streams.append(stream)

    def _close(self, code: int, reason: str) -> None:
        self.closed = (code, reason)

    async def send(self, frame: Frame) -> None:
        await self.session.receive(frame.SerializeToString())

    async def hello(self, role: Role, token: str = "") -> Frame | None:
        """Say Hello and return the hub's Welcome, or None when the hub refused it."""
        await self.send(Frame(hello=Hello(role=role, client_name=self.name, token=token)))
        return self.received.pop() if self.received else None

    async def subscribe(self, *names: str) -> None:
        await self.send(Frame(subscribe=Subscribe(topics=names)))

    async def publish(self, name: str, payload: bytes, seq: int = 1) -> None:
        await self.send(Frame(publish=Publish(topic=name, seq=seq, payload=payload)))

    async def call(self, name: str, payload: bytes, call_id: int = 1) -> None:
        await self.send(Frame(call=Call(call_id=call_id, topic=name, payload=payload)))

    def published(self, name: str) -> list[bytes]:
        return [f.publish.payload for f in self.received if f.publish.topic == name]

    def publishes(self, name: str) -> list[Publish]:
        return [f.publish for f in self.received if f.publish.topic == name]

    def frames(self, body: str) -> list[Frame]:
        return [f for f in self.received if f.WhichOneof("body") == body]


@pytest.fixture
def hub(tmp_path: Path) -> Hub:
    return Hub(tmp_path)


async def connected(hub: Hub, role: Role, name: str = "test", token: str = "") -> Client:
    client = Client(hub, name)
    assert await client.hello(role, token) is not None
    return client


async def welcome(client: Client, role: Role, token: str = "") -> Welcome:
    frame = await client.hello(role, token)
    assert frame is not None
    return frame.welcome


PARAMS = DriveParams(max_duty=0.3, command_timeout_ms=250)


async def test_late_subscribers_get_the_retained_state(hub: Hub) -> None:
    dashboard = await connected(hub, ROLE_DASHBOARD)
    await dashboard.publish("drive/params", PARAMS.SerializeToString())

    phone = await connected(hub, ROLE_PHONE)
    await phone.subscribe("drive/params")

    assert phone.published("drive/params") == [PARAMS.SerializeToString()]
    assert hub.retained(topics.DRIVE_PARAMS) == PARAMS


async def test_publishes_fan_out_to_subscribers_but_not_back_to_the_sender(hub: Hub) -> None:
    phone = await connected(hub, ROLE_PHONE)
    dashboard = await connected(hub, ROLE_DASHBOARD)
    robot = await connected(hub, ROLE_ROBOT)
    for client in (phone, dashboard, robot):
        await client.subscribe("spatial/phone_pose")

    pose = PhonePose(captured_at_unix_ns=42)
    await phone.publish("spatial/phone_pose", pose.SerializeToString())

    assert dashboard.published("spatial/phone_pose") == [pose.SerializeToString()]
    assert robot.published("spatial/phone_pose") == [pose.SerializeToString()]
    assert phone.published("spatial/phone_pose") == []


async def test_delivered_publishes_name_their_sender_whatever_it_claimed(hub: Hub) -> None:
    phone = await connected(hub, ROLE_PHONE, name="iphone")
    robot = await connected(hub, ROLE_ROBOT, name="jetbot")
    await robot.subscribe("drive/command", "drive/params")

    forged = Sender(role=ROLE_DASHBOARD, name="dashboard")
    command = DriveCommand().SerializeToString()
    await phone.send(
        Frame(publish=Publish(topic="drive/command", seq=1, payload=command, sender=forged))
    )
    await phone.publish("drive/params", PARAMS.SerializeToString())
    late = await connected(hub, ROLE_DASHBOARD)
    await late.subscribe("drive/params")

    iphone = Sender(role=ROLE_PHONE, name="iphone")
    assert [p.sender for p in robot.publishes("drive/command")] == [iphone]
    assert [p.sender for p in robot.publishes("drive/params")] == [iphone]
    assert [p.sender for p in late.publishes("drive/params")] == [iphone]


async def test_publishes_from_roles_other_than_the_owner_are_rejected(hub: Hub) -> None:
    dashboard = await connected(hub, ROLE_DASHBOARD)
    with pytest.raises(ProtocolError, match="may not publish"):
        await dashboard.publish("spatial/phone_pose", PhonePose().SerializeToString())
    with pytest.raises(ProtocolError, match="dashboard may not publish hub/presence"):
        await dashboard.publish("hub/presence", Presence().SerializeToString())
    robot = await connected(hub, ROLE_ROBOT)
    with pytest.raises(ProtocolError, match="robot may not publish camera/frame"):
        await robot.publish("camera/frame", CameraFrame().SerializeToString())


async def test_unknown_topics_are_rejected(hub: Hub) -> None:
    phone = await connected(hub, ROLE_PHONE)
    with pytest.raises(ProtocolError, match="unknown topic"):
        await phone.subscribe("drive/nonexistent")
    with pytest.raises(ProtocolError, match="unknown topic"):
        await phone.publish("drive/nonexistent", b"")
    unregistered = Topic("drive/nonexistent", DriveParams, Kind.STATE, Owner.ANY)
    with pytest.raises(ProtocolError, match="registry"):
        hub.retained(unregistered)


async def test_clients_must_say_hello_with_a_role_first(hub: Hub) -> None:
    client = Client(hub)
    with pytest.raises(ProtocolError, match="Hello"):
        await client.subscribe("drive/params")
    with pytest.raises(ProtocolError, match="ROLE_UNSPECIFIED"):
        await client.hello(ROLE_UNSPECIFIED)


async def test_services_publish_their_own_topics_and_not_the_phones(hub: Hub) -> None:
    service = await connected(hub, ROLE_SERVICE)
    dashboard = await connected(hub, ROLE_DASHBOARD)
    await dashboard.subscribe("perception/detections")

    detections = Detections(frame_id=3, model="yolo26n").SerializeToString()
    await service.publish("perception/detections", detections)
    with pytest.raises(ProtocolError, match="service may not publish camera/frame"):
        await service.publish("camera/frame", CameraFrame().SerializeToString())

    assert dashboard.published("perception/detections") == [detections]


async def test_stream_frames_are_marked_supersedable_and_the_rest_are_not(hub: Hub) -> None:
    robot = await connected(hub, ROLE_ROBOT)
    dashboard = await connected(hub, ROLE_DASHBOARD)
    await dashboard.subscribe("drive/params", "drive/state")
    dashboard.received.clear()
    dashboard.streams.clear()

    await robot.publish("drive/state", DriveState().SerializeToString())
    await robot.publish("drive/params", PARAMS.SerializeToString())
    await dashboard.send(Frame(time_sync=TimeSync(client_sent_ns=1)))

    assert dashboard.streams == ["drive/state", None, None]


async def test_stale_stream_samples_are_dropped(hub: Hub) -> None:
    phone = await connected(hub, ROLE_PHONE)
    dashboard = await connected(hub, ROLE_DASHBOARD)
    await dashboard.subscribe("spatial/phone_pose")

    for seq in (2, 1, 2, 3):
        pose = PhonePose(captured_at_unix_ns=seq)
        await phone.publish("spatial/phone_pose", pose.SerializeToString(), seq=seq)

    received = [PhonePose.FromString(p) for p in dashboard.published("spatial/phone_pose")]
    assert [pose.captured_at_unix_ns for pose in received] == [2, 3]


async def test_persisted_state_survives_a_restart(tmp_path: Path) -> None:
    dashboard = await connected(Hub(tmp_path), ROLE_DASHBOARD)
    await dashboard.publish("drive/params", PARAMS.SerializeToString())

    restarted = Hub(tmp_path)
    phone = await connected(restarted, ROLE_PHONE)
    await phone.subscribe("drive/params")

    assert restarted.retained(topics.DRIVE_PARAMS) == PARAMS
    [restored] = phone.publishes("drive/params")
    assert restored.payload == PARAMS.SerializeToString()
    assert restored.sender == Sender()


async def test_a_damaged_persisted_value_is_not_restored(tmp_path: Path) -> None:
    dashboard = await connected(Hub(tmp_path), ROLE_DASHBOARD)
    await dashboard.publish("drive/params", PARAMS.SerializeToString())
    (tmp_path / "control").mkdir()
    (tmp_path / "control" / "state.pb").write_bytes(b"\xff\xff\xff")

    restarted = Hub(tmp_path)
    robot = await connected(restarted, ROLE_ROBOT)
    await robot.subscribe("control/state", "drive/params")

    assert restarted.retained(topics.CONTROL_STATE) is None
    assert robot.published("control/state") == []
    assert restarted.retained(topics.DRIVE_PARAMS) == PARAMS


async def test_calls_are_relayed_to_the_server_with_the_caller_and_replied(hub: Hub) -> None:
    robot = await connected(hub, ROLE_ROBOT, name="jetbot")
    await robot.send(Frame(serve=Serve(topics=["control/estop", "calibration/start"])))
    dashboard = await connected(hub, ROLE_DASHBOARD, name="dash")
    phone = await connected(hub, ROLE_PHONE, name="iphone")

    engage = SetEstop(engaged=True).SerializeToString()
    await dashboard.call("control/estop", engage, call_id=5)
    await phone.call("control/estop", b"", call_id=5)
    first, second = (f.call for f in robot.frames("call"))
    assert (first.topic, first.payload, first.sender) == (
        "control/estop",
        engage,
        Sender(role=ROLE_DASHBOARD, name="dash"),
    )
    assert second.sender == Sender(role=ROLE_PHONE, name="iphone")
    assert first.call_id != second.call_id

    await robot.send(Frame(reply=Reply(call_id=second.call_id, ok=False, error="no")))
    await robot.send(Frame(reply=Reply(call_id=first.call_id, ok=True)))

    assert [f.reply for f in dashboard.frames("reply")] == [Reply(call_id=5, ok=True)]
    assert [f.reply for f in phone.frames("reply")] == [Reply(call_id=5, ok=False, error="no")]
    with pytest.raises(ProtocolError, match="not forwarded"):
        await robot.send(Frame(reply=Reply(call_id=first.call_id, ok=True)))


async def test_a_call_nobody_serves_is_refused_by_the_hub(hub: Hub) -> None:
    dashboard = await connected(hub, ROLE_DASHBOARD)

    await dashboard.call("calibration/start", StartCalibration().SerializeToString(), call_id=3)

    [reply] = dashboard.frames("reply")
    assert reply.reply == Reply(
        call_id=3, ok=False, error="nothing serves calibration/start; is the robot connected?"
    )


async def test_pending_calls_fail_when_the_server_goes_away(hub: Hub) -> None:
    robot = await connected(hub, ROLE_ROBOT, name="jetbot")
    await robot.send(Frame(serve=Serve(topics=["control/estop"])))
    dashboard = await connected(hub, ROLE_DASHBOARD)
    await dashboard.call("control/estop", b"", call_id=9)

    robot.session.close()
    await dashboard.call("control/estop", b"", call_id=10)

    replies = [f.reply for f in dashboard.frames("reply")]
    assert replies == [
        Reply(call_id=9, ok=False, error="jetbot went away"),
        Reply(call_id=10, ok=False, error="nothing serves control/estop; is the robot connected?"),
    ]


async def test_a_second_identity_may_not_serve_a_command_that_is_served(hub: Hub) -> None:
    first = await connected(hub, ROLE_ROBOT, name="jetbot")
    await first.send(Frame(serve=Serve(topics=["control/estop", "calibration/start"])))
    second = await connected(hub, ROLE_ROBOT, name="laptop")
    dashboard = await connected(hub, ROLE_DASHBOARD)
    await dashboard.subscribe("hub/presence", "control/state")

    await second.send(Frame(serve=Serve(topics=["control/set_mode", "control/estop"])))
    await second.publish("control/state", ControlState().SerializeToString())
    await dashboard.call("control/estop", b"")
    await dashboard.call("control/set_mode", b"", call_id=2)

    assert second.closed == (
        CLOSE_CODE_SERVE_CONFLICT,
        "another robot 'jetbot' is already connected to this hub",
    )
    assert first.closed is None
    assert [f.call.topic for f in first.frames("call")] == ["control/estop"]
    assert second.frames("call") == []
    assert dashboard.published("control/state") == []
    presence = hub.retained(topics.HUB_PRESENCE)
    assert presence is not None
    assert [peer.name for peer in presence.peers] == ["jetbot", "test"]
    assert [f.reply.error for f in dashboard.frames("reply")] == [
        "nothing serves control/set_mode; is the robot connected?"
    ]


async def test_the_same_identity_serving_again_replaces_its_old_connection(hub: Hub) -> None:
    old = await connected(hub, ROLE_ROBOT, name="jetbot")
    await old.send(Frame(serve=Serve(topics=["control/estop"])))
    dashboard = await connected(hub, ROLE_DASHBOARD)
    await dashboard.call("control/estop", b"", call_id=1)

    new = await connected(hub, ROLE_ROBOT, name="jetbot")
    await new.send(Frame(serve=Serve(topics=["control/estop"])))
    await old.send(Frame(reply=Reply(call_id=old.frames("call")[0].call.call_id, ok=True)))
    await dashboard.call("control/estop", b"", call_id=2)

    assert old.closed == (
        CLOSE_CODE_SERVE_CONFLICT,
        "a newer connection of robot 'jetbot' replaced this one",
    )
    assert new.closed is None
    assert len(new.frames("call")) == 1
    assert [f.reply for f in dashboard.frames("reply")] == [
        Reply(call_id=1, ok=False, error="jetbot went away")
    ]
    presence = hub.retained(topics.HUB_PRESENCE)
    assert presence is not None
    assert [peer.name for peer in presence.peers] == ["test", "jetbot"]


async def test_only_the_owner_role_may_serve_a_command(hub: Hub) -> None:
    phone = await connected(hub, ROLE_PHONE)
    with pytest.raises(ProtocolError, match="only the robot may serve control/estop"):
        await phone.send(Frame(serve=Serve(topics=["control/estop"])))
    robot = await connected(hub, ROLE_ROBOT)
    with pytest.raises(ProtocolError, match="not a command"):
        await robot.send(Frame(serve=Serve(topics=["control/state"])))


async def test_presence_lists_connected_peers_and_their_round_trips(hub: Hub) -> None:
    dashboard = await connected(hub, ROLE_DASHBOARD, name="dash")
    await dashboard.subscribe("hub/presence")
    before = hub_now_ns()
    robot = await connected(hub, ROLE_ROBOT, name="jetbot")
    await robot.send(Frame(time_sync=TimeSync(client_sent_ns=1, round_trip_us=1500)))
    phone = await connected(hub, ROLE_PHONE, name="iphone")
    phone.session.close()

    states = [Presence.FromString(p) for p in dashboard.published("hub/presence")]
    assert [[(p.role, p.name) for p in s.peers] for s in states] == [
        [(ROLE_DASHBOARD, "dash")],
        [(ROLE_DASHBOARD, "dash"), (ROLE_ROBOT, "jetbot")],
        [(ROLE_DASHBOARD, "dash"), (ROLE_ROBOT, "jetbot")],
        [(ROLE_DASHBOARD, "dash"), (ROLE_ROBOT, "jetbot"), (ROLE_PHONE, "iphone")],
        [(ROLE_DASHBOARD, "dash"), (ROLE_ROBOT, "jetbot")],
    ]
    jetbot = states[-1].peers[1]
    assert jetbot.round_trip_us == 1500
    assert before <= jetbot.connected_at_unix_ns <= hub_now_ns()
    assert states[1].peers[1] == Peer(
        role=ROLE_ROBOT, name="jetbot", connected_at_unix_ns=jetbot.connected_at_unix_ns
    )
    assert hub.retained(topics.HUB_PRESENCE) == states[-1]


async def test_a_session_that_never_said_hello_is_not_present(hub: Hub) -> None:
    Client(hub).session.close()
    assert hub.retained(topics.HUB_PRESENCE) == Presence()


async def test_time_sync_echoes_the_client_clock_with_the_hub_clock(hub: Hub) -> None:
    phone = await connected(hub, ROLE_PHONE)
    before = hub_now_ns()
    await phone.send(Frame(time_sync=TimeSync(client_sent_ns=123)))
    after = hub_now_ns()

    [frame] = phone.frames("time_sync")
    assert frame.time_sync.client_sent_ns == 123
    assert before <= frame.time_sync.hub_unix_ns <= after


async def test_hello_is_answered_with_a_session_token_and_the_udp_port(hub: Hub) -> None:
    without_udp = await welcome(Client(hub), ROLE_PHONE)
    assert without_udp.udp_port == 0

    hub.open_datagrams(9999, lambda _frame, _address: None)
    first = await welcome(Client(hub), ROLE_PHONE)
    second = await welcome(Client(hub), ROLE_DASHBOARD)
    assert first.udp_port == 9999
    assert 0 != first.session_token != second.session_token != 0


class Datagrams:
    """The far side of a datagram channel: what the hub sent to which address."""

    def __init__(self, hub: Hub) -> None:
        self.sent: list[tuple[str, Frame]] = []
        self.channel: DatagramChannel[str] = hub.open_datagrams(
            9999, lambda data, address: self.sent.append((address, Frame.FromString(data)))
        )

    def attach(self, address: str, token: int) -> None:
        frame = Frame(attach_datagram=AttachDatagram(session_token=token))
        self.channel.receive(frame.SerializeToString(), address)

    def publish(self, address: str, name: str, payload: bytes, seq: int) -> None:
        frame = Frame(publish=Publish(topic=name, seq=seq, payload=payload))
        self.channel.receive(frame.SerializeToString(), address)


async def pose_watcher(hub: Hub) -> Client:
    watcher = await connected(hub, ROLE_DASHBOARD, name="watcher")
    await watcher.subscribe("spatial/phone_pose")
    return watcher


async def test_attached_sessions_exchange_streams_by_datagram(hub: Hub) -> None:
    datagrams = Datagrams(hub)
    phone = Client(hub, name="iphone")
    token = (await welcome(phone, ROLE_PHONE)).session_token
    await phone.subscribe("drive/state", "drive/params")
    phone.received.clear()
    robot = await connected(hub, ROLE_ROBOT)
    watcher = await pose_watcher(hub)

    pose = PhonePose(captured_at_unix_ns=7).SerializeToString()
    datagrams.publish("phone:1", "spatial/phone_pose", pose, seq=1)
    assert watcher.published("spatial/phone_pose") == []

    datagrams.attach("phone:1", token)
    datagrams.publish("phone:1", "spatial/phone_pose", pose, seq=2)
    datagrams.publish("phone:1", "spatial/phone_pose", pose, seq=2)
    datagrams.publish("phone:1", "drive/params", PARAMS.SerializeToString(), seq=3)
    assert watcher.publishes("spatial/phone_pose") == [
        Publish(
            topic="spatial/phone_pose",
            seq=1,
            payload=pose,
            sender=Sender(role=ROLE_PHONE, name="iphone"),
        )
    ]
    assert hub.retained(topics.DRIVE_PARAMS) is None

    await robot.publish("drive/state", DriveState(timed_out=True).SerializeToString())
    await robot.publish("drive/params", PARAMS.SerializeToString())
    assert [(address, f.publish.topic) for address, f in datagrams.sent] == [
        ("phone:1", "drive/state")
    ]
    assert phone.published("drive/params") == [PARAMS.SerializeToString()]
    assert phone.published("drive/state") == []


async def test_stream_frames_too_large_for_a_datagram_take_the_session(hub: Hub) -> None:
    datagrams = Datagrams(hub)
    phone = await connected(hub, ROLE_PHONE)
    service = Client(hub)
    token = (await welcome(service, ROLE_SERVICE)).session_token
    await service.subscribe("camera/frame")
    datagrams.attach("service:1", token)

    small = CameraFrame(frame_id=1, data=bytes(100)).SerializeToString()
    large = CameraFrame(frame_id=2, data=bytes(MAX_DATAGRAM_BYTES)).SerializeToString()
    await phone.publish("camera/frame", small, seq=1)
    await phone.publish("camera/frame", large, seq=2)

    assert [(a, f.publish.payload) for a, f in datagrams.sent] == [("service:1", small)]
    assert service.published("camera/frame") == [large]
    assert all(len(f.SerializeToString()) <= MAX_DATAGRAM_BYTES for _, f in datagrams.sent)


async def test_datagrams_from_unknown_tokens_and_garbage_are_dropped(hub: Hub) -> None:
    datagrams = Datagrams(hub)
    await connected(hub, ROLE_PHONE)
    watcher = await pose_watcher(hub)

    datagrams.attach("stranger:1", token=12345)
    datagrams.channel.receive(b"\xff\xff not a frame", "stranger:1")
    datagrams.publish("stranger:1", "spatial/phone_pose", PhonePose().SerializeToString(), seq=1)

    assert watcher.published("spatial/phone_pose") == []


async def test_datagram_publishes_follow_the_owner_rules(hub: Hub) -> None:
    datagrams = Datagrams(hub)
    dashboard = Client(hub)
    token = (await welcome(dashboard, ROLE_DASHBOARD)).session_token
    watcher = await pose_watcher(hub)

    datagrams.attach("dashboard:1", token)
    datagrams.publish("dashboard:1", "spatial/phone_pose", PhonePose().SerializeToString(), seq=1)

    assert watcher.published("spatial/phone_pose") == []


async def test_streams_fall_back_to_the_session_when_the_binding_expires(
    hub: Hub, monkeypatch: pytest.MonkeyPatch
) -> None:
    datagrams = Datagrams(hub)
    phone = Client(hub)
    token = (await welcome(phone, ROLE_PHONE)).session_token
    await phone.subscribe("drive/state")
    robot = await connected(hub, ROLE_ROBOT)
    monkeypatch.setattr(jbot_hub.sync.hub, "DATAGRAM_BINDING_TIMEOUT_S", 0.0)

    datagrams.attach("phone:1", token)
    await robot.publish("drive/state", DriveState().SerializeToString())

    assert datagrams.sent == []
    assert phone.published("drive/state") == [DriveState().SerializeToString()]


async def test_closing_a_session_releases_its_datagram_address(hub: Hub) -> None:
    datagrams = Datagrams(hub)
    phone = Client(hub)
    token = (await welcome(phone, ROLE_PHONE)).session_token
    datagrams.attach("phone:1", token)
    phone.session.close()
    watcher = await pose_watcher(hub)

    datagrams.publish("phone:1", "spatial/phone_pose", PhonePose().SerializeToString(), seq=1)
    datagrams.attach("phone:1", token)
    datagrams.publish("phone:1", "spatial/phone_pose", PhonePose().SerializeToString(), seq=2)

    assert watcher.published("spatial/phone_pose") == []


TOKEN = "s3cret"


@pytest.fixture
def guarded(tmp_path: Path) -> Hub:
    return Hub(tmp_path, token=TOKEN)


async def test_a_hub_with_a_token_admits_only_clients_that_present_it(guarded: Hub) -> None:
    dashboard = await connected(guarded, ROLE_DASHBOARD, name="dash", token=TOKEN)
    await dashboard.subscribe("hub/presence")
    without = Client(guarded, name="nobody")
    wrong = Client(guarded, name="guesser")

    assert await without.hello(ROLE_ROBOT) is None
    assert await wrong.hello(ROLE_ROBOT, token="s3cres") is None
    await wrong.publish("drive/state", DriveState().SerializeToString())
    await wrong.send(Frame(serve=Serve(topics=["control/estop"])))
    await dashboard.call("control/estop", b"")

    assert without.closed == (CLOSE_CODE_TOKEN_REJECTED, "this hub requires an access token")
    assert wrong.closed == (CLOSE_CODE_TOKEN_REJECTED, "access token rejected")
    assert dashboard.closed is None
    states = [Presence.FromString(p) for p in dashboard.published("hub/presence")]
    assert [[peer.name for peer in state.peers] for state in states] == [["dash"]]
    assert [f.reply.error for f in dashboard.frames("reply")] == [
        "nothing serves control/estop; is the robot connected?"
    ]


async def test_a_client_presents_the_token_again_after_reconnecting(guarded: Hub) -> None:
    first = await connected(guarded, ROLE_PHONE, name="iphone", token=TOKEN)
    first.session.close()

    again = await connected(guarded, ROLE_PHONE, name="iphone", token=TOKEN)

    assert again.closed is None
    presence = guarded.retained(topics.HUB_PRESENCE)
    assert presence is not None
    assert [peer.name for peer in presence.peers] == ["iphone"]


async def test_a_hub_without_a_token_admits_any_hello(hub: Hub) -> None:
    client = await connected(hub, ROLE_PHONE, token="whatever")
    assert client.closed is None


async def test_streams_by_datagram_need_a_session_that_presented_the_token(guarded: Hub) -> None:
    datagrams = Datagrams(guarded)
    phone = Client(guarded, name="iphone")
    token = (await welcome(phone, ROLE_PHONE, TOKEN)).session_token
    watcher = await connected(guarded, ROLE_DASHBOARD, name="watcher", token=TOKEN)
    await watcher.subscribe("spatial/phone_pose")
    refused = Client(guarded)
    await refused.hello(ROLE_PHONE)

    datagrams.attach("phone:1", token)
    datagrams.publish("phone:1", "spatial/phone_pose", PhonePose().SerializeToString(), seq=1)
    for guess in (0, token + 1):
        datagrams.attach("stranger:1", guess)
    datagrams.publish("stranger:1", "spatial/phone_pose", PhonePose().SerializeToString(), seq=1)

    assert len(watcher.published("spatial/phone_pose")) == 1


async def test_pausing_video_only_affects_the_requesting_subscriber(hub: Hub) -> None:
    phone = await connected(hub, ROLE_PHONE)
    dashboard = await connected(hub, ROLE_DASHBOARD)
    service = await connected(hub, ROLE_SERVICE)
    name = topics.CAMERA_FRAME.name
    await dashboard.subscribe(name)
    await service.subscribe(name)
    for _ in range(2):
        await dashboard.send(Frame(subscribe=Subscribe(remove_streams=[name])))
    first = CameraFrame(frame_id=1).SerializeToString()
    second = CameraFrame(frame_id=2).SerializeToString()
    await phone.publish(name, first)
    await dashboard.subscribe(name)
    await phone.publish(name, second, seq=2)
    assert dashboard.published(name) == [second]
    assert service.published(name) == [first, second]
