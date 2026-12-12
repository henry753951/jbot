import asyncio
from pathlib import Path

import cv2
import numpy as np
import pytest

from jbot import topics
from jbot.v1.perception_pb2 import IMAGE_ENCODING_JPEG, PerceptionConfig
from jbot.v1.sync_pb2 import ROLE_DASHBOARD, ROLE_PHONE
from jbot_client import HubClient
from jbot_robot.sim.camera import SourceError, encode_jpeg, images, run


def write_image(path: Path, width: int, height: int, value: int) -> None:
    cv2.imwrite(str(path), np.full((height, width, 3), value, dtype=np.uint8))


def test_encoding_downscales_to_the_longest_side_and_keeps_the_aspect() -> None:
    image = np.zeros((400, 800, 3), dtype=np.uint8)

    data, width, height = encode_jpeg(image, max_side=200, quality=0.5)
    decoded = cv2.imdecode(np.frombuffer(data, dtype=np.uint8), cv2.IMREAD_COLOR)

    assert (width, height) == (200, 100)
    assert decoded is not None
    assert decoded.shape == (100, 200, 3)
    assert encode_jpeg(image, max_side=1000, quality=0.5)[1:] == (800, 400)


def test_an_image_folder_cycles_in_name_order(tmp_path: Path) -> None:
    write_image(tmp_path / "b.png", 4, 4, 200)
    write_image(tmp_path / "a.png", 4, 4, 100)
    (tmp_path / "notes.txt").write_text("not an image")

    frames = images(tmp_path)

    assert [int(next(frames)[0, 0, 0]) for _ in range(3)] == [100, 200, 100]
    (tmp_path / "empty").mkdir()
    with pytest.raises(SourceError, match=r"no .* images"):
        next(images(tmp_path / "empty"))


async def test_frames_are_published_shaped_by_the_perception_config(
    hub_url: str, tmp_path: Path
) -> None:
    write_image(tmp_path / "frame.png", 800, 400, 50)
    async with (
        asyncio.timeout(10),
        HubClient(hub_url, ROLE_DASHBOARD, "test") as dashboard,
        HubClient(hub_url, ROLE_PHONE, "sim-camera") as camera,
    ):
        await dashboard.publish(topics.PERCEPTION_CONFIG, PerceptionConfig(frame_max_side=200))
        await dashboard.retained(topics.PERCEPTION_CONFIG)
        frames = dashboard.subscribe(topics.CAMERA_FRAME)
        publishing = asyncio.create_task(run(camera, images(tmp_path), fps=50))
        # Frames captured before the camera saw the config keep the default size.
        while (frame := await anext(frames)).width != 200:
            pass
        publishing.cancel()

    assert (frame.width, frame.height, frame.encoding) == (200, 100, IMAGE_ENCODING_JPEG)
    assert frame.frame_id >= 1
    assert frame.captured_at_unix_ns > 0
    assert frame.data.startswith(b"\xff\xd8")
