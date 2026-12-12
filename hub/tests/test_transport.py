"""The WebSocket transport against a real server and a client that stops reading."""

import asyncio

from websockets.asyncio.client import connect

from jbot import topics
from jbot.v1.perception_pb2 import CameraFrame, PerceptionConfig
from jbot.v1.sync_pb2 import ROLE_DASHBOARD, ROLE_PHONE, Frame, Hello, Subscribe
from jbot_client import HubClient

FRAMES = 300
FRAME_BYTES = 64 * 1024
CONFIGS = 10


async def test_a_slow_client_gets_the_newest_stream_frames_and_every_state_change(
    hub_url: str,
) -> None:
    async with (
        asyncio.timeout(20),
        HubClient(hub_url, ROLE_PHONE, "phone") as phone,
        connect(hub_url, max_queue=1, max_size=None) as slow,
    ):
        await slow.send(Frame(hello=Hello(role=ROLE_DASHBOARD)).SerializeToString())
        await slow.recv()
        subscribe = Subscribe(topics=["camera/frame", "perception/config"])
        await slow.send(Frame(subscribe=subscribe).SerializeToString())

        for frame_id in range(1, FRAMES + 1):
            await phone.publish(
                topics.CAMERA_FRAME, CameraFrame(frame_id=frame_id, data=bytes(FRAME_BYTES))
            )
            if frame_id % (FRAMES // CONFIGS) == 0:
                config = PerceptionConfig(max_fps=frame_id)
                await phone.publish(topics.PERCEPTION_CONFIG, config)
        await phone.retained(topics.PERCEPTION_CONFIG)

        frame_ids: list[int] = []
        configs: list[int] = []
        while not frame_ids or frame_ids[-1] != FRAMES or len(configs) < CONFIGS:
            publish = Frame.FromString(await slow.recv(decode=False)).publish
            if publish.topic == "camera/frame":
                frame_ids.append(CameraFrame.FromString(publish.payload).frame_id)
            else:
                configs.append(PerceptionConfig.FromString(publish.payload).max_fps)

    assert len(frame_ids) < FRAMES // 2
    assert frame_ids == sorted(frame_ids)
    assert configs == list(range(FRAMES // CONFIGS, FRAMES + 1, FRAMES // CONFIGS))
