import asyncio
import time
from collections.abc import AsyncGenerator, AsyncIterator

import pytest

from jbot import topics
from jbot.v1.calibration_pb2 import StartCalibration
from jbot.v1.control_pb2 import SetEstop
from jbot.v1.perception_pb2 import (
    INFERENCE_BACKEND_OFF,
    INFERENCE_BACKEND_REMOTE,
    CameraFrame,
    PerceptionConfig,
)
from jbot.v1.spatial_pb2 import PhonePose
from jbot.v1.sync_pb2 import (
    CLOSE_CODE_TOKEN_REJECTED,
    ROLE_DASHBOARD,
    ROLE_PHONE,
    ROLE_ROBOT,
    ROLE_SERVICE,
    Reply,
    Sender,
)
from jbot_client import (
    MAX_DATAGRAM_BYTES,
    CallError,
    Delivery,
    HubClient,
    HubDisconnectedError,
    HubRefusedError,
)
from tests.fake_hub import SESSION_TOKEN, FakeHub

TIMEOUT_S = 5


@pytest.fixture
async def hub() -> AsyncGenerator[FakeHub]:
    async with FakeHub(clock_offset_ns=3_600 * 10**9) as hub:
        yield hub


@pytest.fixture
async def client(hub: FakeHub) -> AsyncGenerator[HubClient]:
    async with HubClient(hub.url, ROLE_SERVICE, "test") as client:
        async with asyncio.timeout(TIMEOUT_S):
            await client.wait_connected()
        yield client


async def next_within[T](messages: AsyncIterator[T], seconds: float = TIMEOUT_S) -> T:
    async with asyncio.timeout(seconds):
        return await anext(messages)


def config(threshold: float) -> PerceptionConfig:
    return PerceptionConfig(backend=INFERENCE_BACKEND_REMOTE, confidence_threshold=threshold)


async def test_it_says_hello_with_its_role_and_adopts_the_hub_clock(
    hub: FakeHub, client: HubClient
) -> None:
    [hello] = hub.frames("hello")
    assert hello.hello.role == ROLE_SERVICE
    assert hello.hello.client_name == "test"
    assert client.clock.synced
    offset_ns = client.clock.now_ns() - time.monotonic_ns()
    assert abs(offset_ns - 3_600 * 10**9) < 50_000_000


async def test_publishes_carry_the_topic_an_increasing_seq_and_hub_time(
    hub: FakeHub, client: HubClient
) -> None:
    await client.publish(topics.PERCEPTION_CONFIG, config(0.3))
    await client.publish(topics.PERCEPTION_CONFIG, config(0.6))
    await client.retained(topics.PERCEPTION_CONFIG)

    first, second = (frame.publish for frame in hub.frames("publish"))
    assert first.topic == second.topic == "perception/config"
    assert first.seq < second.seq
    assert PerceptionConfig.FromString(second.payload) == config(0.6)
    assert abs(second.sent_at_unix_ns - client.clock.now_ns()) < 1_000_000_000


async def test_stream_subscribers_hold_only_the_newest_unread_sample(
    hub: FakeHub, client: HubClient
) -> None:
    frames = client.subscribe(topics.CAMERA_FRAME)
    first = asyncio.create_task(next_within(frames))
    await client.retained(topics.PERCEPTION_CONFIG)
    await hub.push("camera/frame", CameraFrame(frame_id=1).SerializeToString(), seq=1)
    assert (await first).frame_id == 1

    for seq in range(2, 11):
        await hub.push("camera/frame", CameraFrame(frame_id=seq).SerializeToString(), seq=seq)
    await client.retained(topics.PERCEPTION_CONFIG)

    assert (await next_within(frames)).frame_id == 10
    with pytest.raises(TimeoutError):
        await next_within(frames, seconds=0.1)


async def test_a_timed_out_wait_does_not_end_the_subscription(
    hub: FakeHub, client: HubClient
) -> None:
    configs = client.subscribe(topics.PERCEPTION_CONFIG)
    with pytest.raises(TimeoutError):
        await next_within(configs, seconds=0.1)

    await hub.push("perception/config", config(0.2).SerializeToString(), seq=1)

    assert await next_within(configs) == config(0.2)


async def test_stale_stream_samples_are_dropped(hub: FakeHub, client: HubClient) -> None:
    poses = client.subscribe(topics.SPATIAL_PHONE_POSE)
    first = asyncio.create_task(next_within(poses))
    await client.retained(topics.PERCEPTION_CONFIG)
    await hub.push("spatial/phone_pose", PhonePose(captured_at_unix_ns=5).SerializeToString(), 5)
    assert (await first).captured_at_unix_ns == 5

    await hub.push("spatial/phone_pose", PhonePose(captured_at_unix_ns=3).SerializeToString(), 3)
    await client.retained(topics.PERCEPTION_CONFIG)
    with pytest.raises(TimeoutError):
        await next_within(poses, seconds=0.1)


async def test_state_subscribers_get_the_retained_value_then_every_change(
    hub: FakeHub, client: HubClient
) -> None:
    hub.retained["perception/config"] = config(0.1).SerializeToString()
    configs = client.subscribe(topics.PERCEPTION_CONFIG)
    assert await next_within(configs) == config(0.1)

    for seq, threshold in enumerate((0.2, 0.3, 0.4), start=2):
        await hub.push("perception/config", config(threshold).SerializeToString(), seq)

    assert [await next_within(configs) for _ in range(3)] == [config(0.2), config(0.3), config(0.4)]


async def test_own_state_publishes_are_retained_and_reach_own_subscribers(
    client: HubClient,
) -> None:
    configs = client.subscribe(topics.PERCEPTION_CONFIG)
    receiving = asyncio.create_task(next_within(configs))
    await client.retained(topics.PERCEPTION_CONFIG)

    await client.publish(topics.PERCEPTION_CONFIG, config(0.7))

    assert await receiving == config(0.7)
    assert await client.retained(topics.PERCEPTION_CONFIG) == config(0.7)


async def test_retained_is_what_the_hub_holds(hub: FakeHub, client: HubClient) -> None:
    assert await client.retained(topics.PERCEPTION_CONFIG) is None

    hub.retained["drive/params"] = b""
    assert await client.retained(topics.DRIVE_PARAMS) is not None


async def test_calls_complete_or_raise_the_owners_refusal(hub: FakeHub, client: HubClient) -> None:
    await client.call(topics.CALIBRATION_START, StartCalibration())

    hub.refusals["calibration/start"] = "already running"
    with pytest.raises(CallError, match="already running"):
        await client.call(topics.CALIBRATION_START, StartCalibration())


async def test_a_call_fails_when_the_connection_ends_before_the_reply(
    hub: FakeHub, client: HubClient
) -> None:
    hub.answer_calls = False
    calling = asyncio.create_task(client.call(topics.CALIBRATION_START, StartCalibration()))
    await client.retained(topics.PERCEPTION_CONFIG)
    await hub.stop()

    with pytest.raises(HubDisconnectedError):
        await calling


async def test_it_reconnects_renews_subscriptions_and_delivers_waiting_state(
    hub: FakeHub, client: HubClient
) -> None:
    frames = client.subscribe(topics.CAMERA_FRAME)
    receiving = asyncio.create_task(next_within(frames, seconds=10))
    await client.retained(topics.PERCEPTION_CONFIG)
    await hub.stop()

    await client.publish(topics.CAMERA_FRAME, CameraFrame(frame_id=99))
    publishing = asyncio.create_task(client.publish(topics.PERCEPTION_CONFIG, config(0.5)))
    await asyncio.sleep(0.1)
    assert not client.connected
    assert not publishing.done()

    await hub.start()
    async with asyncio.timeout(TIMEOUT_S):
        await publishing
    # A restarted hub numbers its topics from 1 again.
    await hub.push("camera/frame", CameraFrame(frame_id=1).SerializeToString(), seq=1)

    assert (await receiving).frame_id == 1
    assert len(hub.frames("hello")) == 2
    assert ["camera/frame"] in [list(frame.subscribe.topics) for frame in hub.frames("subscribe")]
    published = [frame.publish for frame in hub.frames("publish")]
    assert [p.topic for p in published] == ["perception/config"]


async def test_small_stream_frames_go_by_datagram_and_large_ones_by_websocket() -> None:
    async with (
        FakeHub(udp=True) as hub,
        HubClient(hub.url, ROLE_PHONE, "phone") as client,
    ):
        async with asyncio.timeout(TIMEOUT_S):
            await client.wait_connected()
            assert client.datagrams
            await client.publish(topics.SPATIAL_PHONE_POSE, PhonePose(captured_at_unix_ns=1))
            large = CameraFrame(frame_id=1, data=bytes(MAX_DATAGRAM_BYTES))
            await client.publish(topics.CAMERA_FRAME, large)
            await client.publish(
                topics.PERCEPTION_CONFIG, PerceptionConfig(backend=INFERENCE_BACKEND_OFF)
            )
            await client.retained(topics.PERCEPTION_CONFIG)
            await hub.wait_for_datagrams(2)

    by_datagram = [f.publish.topic for f in hub.datagrams if f.HasField("publish")]
    attaches = [
        f.attach_datagram.session_token for f in hub.datagrams if f.HasField("attach_datagram")
    ]
    by_websocket = [f.publish.topic for f in hub.frames("publish")]
    assert by_datagram == ["spatial/phone_pose"]
    assert attaches[0] == SESSION_TOKEN
    assert by_websocket == ["camera/frame", "perception/config"]


async def test_command_and_state_misuse_is_refused_locally(client: HubClient) -> None:
    with pytest.raises(ValueError, match="command"):
        await client.publish(topics.CALIBRATION_START, StartCalibration())
    with pytest.raises(ValueError, match="only state"):
        await client.retained(topics.CAMERA_FRAME)
    with pytest.raises(ValueError, match="not a command"):
        await client.call(topics.PERCEPTION_CONFIG, PerceptionConfig())


async def test_deliveries_carry_the_sender_the_hub_stamped(hub: FakeHub, client: HubClient) -> None:
    deliveries = client.deliveries(topics.CAMERA_FRAME)
    receiving = asyncio.create_task(next_within(deliveries))
    await client.retained(topics.PERCEPTION_CONFIG)
    phone = Sender(role=ROLE_PHONE, name="iphone")
    await hub.push("camera/frame", CameraFrame(frame_id=4).SerializeToString(), 1, phone)

    assert await receiving == Delivery(CameraFrame(frame_id=4), phone)


async def test_own_state_publishes_are_delivered_as_from_this_client(client: HubClient) -> None:
    configs = client.deliveries(topics.PERCEPTION_CONFIG)
    await client.publish(topics.PERCEPTION_CONFIG, config(0.5))

    delivery = await next_within(configs)

    assert delivery.sender == Sender(role=ROLE_SERVICE, name="test")


async def test_a_served_command_is_answered_with_the_handlers_outcome(hub: FakeHub) -> None:
    calls: list[tuple[SetEstop, Sender]] = []

    async def estop(request: SetEstop, caller: Sender) -> None:
        if not request.engaged:
            raise CallError("not you")
        calls.append((request, caller))

    async with HubClient(hub.url, ROLE_ROBOT, "robot") as robot, asyncio.timeout(TIMEOUT_S):
        await robot.serve(topics.CONTROL_ESTOP, estop)
        await robot.wait_connected()
        dashboard = Sender(role=ROLE_DASHBOARD, name="dash")
        engage = SetEstop(engaged=True, reason="test").SerializeToString()
        await hub.call("control/estop", engage, call_id=7, sender=dashboard)
        await hub.call("control/estop", b"", call_id=8, sender=dashboard)
        engaged, refused = await hub.reply(7), await hub.reply(8)

    assert [list(f.serve.topics) for f in hub.frames("serve")] == [["control/estop"]]
    assert calls == [(SetEstop(engaged=True, reason="test"), dashboard)]
    assert engaged == Reply(call_id=7, ok=True)
    assert refused == Reply(call_id=8, ok=False, error="not you")


async def test_serving_is_renewed_after_a_reconnect(hub: FakeHub) -> None:
    async def ignore(_request: SetEstop, _caller: Sender) -> None:
        pass

    async with HubClient(hub.url, ROLE_ROBOT, "robot") as robot, asyncio.timeout(TIMEOUT_S):
        await robot.wait_connected()
        await robot.serve(topics.CONTROL_ESTOP, ignore)
        await hub.stop()
        await robot.wait_disconnected()
        await hub.start()
        await robot.wait_connected()

    assert [list(f.serve.topics) for f in hub.frames("serve")] == [["control/estop"]] * 2


async def test_only_the_owning_role_may_serve_a_command(client: HubClient) -> None:
    async def ignore(_request: SetEstop, _caller: Sender) -> None:
        pass

    with pytest.raises(ValueError, match="owned by robot"):
        await client.serve(topics.CONTROL_ESTOP, ignore)
    with pytest.raises(ValueError, match="not a command"):
        await client.serve(topics.PERCEPTION_CONFIG, ignore)  # type: ignore[arg-type]


async def test_time_syncs_report_the_best_round_trip_so_far(
    hub: FakeHub, client: HubClient
) -> None:
    await client.retained(topics.PERCEPTION_CONFIG)

    first, *later = [frame.time_sync for frame in hub.frames("time_sync")]

    assert first.round_trip_us == 0
    assert later
    assert 0 < later[-1].round_trip_us < 1_000_000


async def test_every_hello_carries_the_token() -> None:
    async with (
        FakeHub(token="s3cret") as hub,
        HubClient(hub.url, ROLE_PHONE, "phone", token="s3cret") as client,
    ):
        async with asyncio.timeout(TIMEOUT_S):
            await client.wait_connected()
            await hub.stop()
            await client.wait_disconnected()
            await hub.start()
            await client.wait_connected()

    assert [frame.hello.token for frame in hub.frames("hello")] == ["s3cret", "s3cret"]


async def test_a_rejected_token_ends_the_client_instead_of_retrying() -> None:
    async with FakeHub(token="s3cret") as hub:
        with pytest.raises(HubRefusedError, match="access token rejected; pass --token") as raised:
            async with (
                asyncio.timeout(TIMEOUT_S),
                HubClient(hub.url, ROLE_PHONE, "phone", token="guess"),
            ):
                await asyncio.Event().wait()

    assert raised.value.code == CLOSE_CODE_TOKEN_REJECTED
    assert len(hub.frames("hello")) == 1
