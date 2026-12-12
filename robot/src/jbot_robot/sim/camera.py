"""`jbot-sim-camera`: stands in for the phone camera. Publishes `camera/frame` from a webcam, a
video file or a folder of images, shaped the way `perception/config` asks, and logs the
detections that come back with their end-to-end latency.

Needs OpenCV, which is a dev dependency: this tool is for laptops, not the robot.
"""

import argparse
import asyncio
import contextlib
import itertools
import logging
import statistics
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import Final

import cv2
from cv2.typing import MatLike

from jbot import topics
from jbot.v1.perception_pb2 import IMAGE_ENCODING_JPEG, CameraFrame, Detections
from jbot.v1.sync_pb2 import ROLE_PHONE
from jbot_client import AUTO, HubClient, HubNotFoundError, resolve_hub

log = logging.getLogger("jbot_sim_camera")

DEFAULT_MAX_SIDE: Final = 640
DEFAULT_QUALITY: Final = 0.7
_IMAGE_SUFFIXES: Final = frozenset({".jpg", ".jpeg", ".png", ".bmp", ".webp"})
_REPORT_PERIOD_S: Final = 2.0


class SourceError(Exception):
    """The camera, video or image folder cannot deliver frames."""


def webcam(index: int) -> Iterator[MatLike]:
    capture = cv2.VideoCapture(index)
    if not capture.isOpened():
        raise SourceError(f"cannot open webcam {index} (camera permission for this terminal?)")
    try:
        while True:
            ok, image = capture.read()
            if not ok:
                raise SourceError(f"webcam {index} stopped delivering frames")
            yield image
    finally:
        capture.release()


def video(path: Path) -> Iterator[MatLike]:
    """The video's frames, from the start again after the last one."""
    while True:
        capture = cv2.VideoCapture(str(path))
        try:
            ok, image = capture.read()
            if not ok:
                raise SourceError(f"cannot read video {path}")
            while ok:
                yield image
                ok, image = capture.read()
        finally:
            capture.release()


def images(directory: Path) -> Iterator[MatLike]:
    """The folder's images in name order, round and round."""
    paths = sorted(p for p in directory.iterdir() if p.suffix.lower() in _IMAGE_SUFFIXES)
    if not paths:
        raise SourceError(f"no {', '.join(sorted(_IMAGE_SUFFIXES))} images in {directory}")
    for path in itertools.cycle(paths):
        image = cv2.imread(str(path))
        if image is None:
            raise SourceError(f"cannot read image {path}")
        yield image


def encode_jpeg(image: MatLike, max_side: int, quality: float) -> tuple[bytes, int, int]:
    """Downscale a BGR image so its longer side is at most `max_side` and encode it.

    Returns the JPEG and its width and height. `quality` is in (0, 1].
    """
    height, width = image.shape[:2]
    scale = max_side / max(width, height)
    if scale < 1:
        width, height = round(width * scale), round(height * scale)
        image = cv2.resize(image, (width, height), interpolation=cv2.INTER_AREA)
    ok, encoded = cv2.imencode(".jpg", image, [cv2.IMWRITE_JPEG_QUALITY, round(quality * 100)])
    if not ok:
        raise SourceError("JPEG encoding failed")
    return encoded.tobytes(), width, height


@dataclass
class _Shape:
    max_side: int = DEFAULT_MAX_SIDE
    quality: float = DEFAULT_QUALITY


async def run(hub: HubClient, frames: Iterator[MatLike], fps: float) -> None:
    """Publish `frames` at up to `fps` and report detections until cancelled."""
    shape = _Shape()
    async with asyncio.TaskGroup() as tasks:
        tasks.create_task(_follow_config(hub, shape))
        tasks.create_task(_report(hub))
        tasks.create_task(_publish(hub, frames, fps, shape))


async def _follow_config(hub: HubClient, shape: _Shape) -> None:
    async for config in hub.subscribe(topics.PERCEPTION_CONFIG):
        shape.max_side = config.frame_max_side or DEFAULT_MAX_SIDE
        shape.quality = config.frame_quality or DEFAULT_QUALITY


async def _publish(hub: HubClient, frames: Iterator[MatLike], fps: float, shape: _Shape) -> None:
    loop = asyncio.get_running_loop()
    for frame_id in itertools.count(1):
        started_at = loop.time()
        image = await asyncio.to_thread(next, frames)
        captured_at_ns = hub.clock.now_ns()
        data, width, height = await asyncio.to_thread(
            encode_jpeg, image, shape.max_side, shape.quality
        )
        frame = CameraFrame(
            frame_id=frame_id,
            captured_at_unix_ns=captured_at_ns,
            width=width,
            height=height,
            encoding=IMAGE_ENCODING_JPEG,
            data=data,
        )
        await hub.publish(topics.CAMERA_FRAME, frame)
        await asyncio.sleep(max(0.0, started_at + 1 / fps - loop.time()))


async def _report(hub: HubClient) -> None:
    loop = asyncio.get_running_loop()
    window_started_at = loop.time()
    latencies_ms: list[float] = []
    inference_ms: list[float] = []
    last = Detections()
    async for detections in hub.subscribe(topics.PERCEPTION_DETECTIONS):
        latencies_ms.append((hub.clock.now_ns() - detections.captured_at_unix_ns) / 1e6)
        inference_ms.append(detections.inference_ms)
        last = detections
        elapsed_s = loop.time() - window_started_at
        if elapsed_s < _REPORT_PERIOD_S:
            continue
        found = ", ".join(f"{d.label} {d.confidence:.2f}" for d in last.detections) or "nothing"
        log.info(
            "%s: %.1f results/s, capture->result median %.0f ms (max %.0f), inference median "
            "%.1f ms; frame %d: %s",
            last.model,
            len(latencies_ms) / elapsed_s,
            statistics.median(latencies_ms),
            max(latencies_ms),
            statistics.median(inference_ms),
            last.frame_id,
            found,
        )
        window_started_at = loop.time()
        latencies_ms.clear()
        inference_ms.clear()


async def _main(hub_arg: str, frames: Iterator[MatLike], fps: float) -> None:
    url = await resolve_hub(hub_arg)
    async with HubClient(url, ROLE_PHONE, "sim-camera") as hub:
        await run(hub, frames, fps)


def main() -> None:
    parser = argparse.ArgumentParser(
        prog="jbot-sim-camera",
        description="Development stand-in for the phone camera: publishes camera/frame and logs "
        "the perception/detections that come back.",
    )
    parser.add_argument(
        "--hub",
        default=AUTO,
        help="hub sync endpoint, ws://HOST:8765/sync, or 'auto' to discover it over mDNS "
        "(default: %(default)s)",
    )
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--webcam", type=int, metavar="INDEX", help="camera index, usually 0")
    source.add_argument("--video", type=Path, metavar="FILE", help="loops at the end")
    source.add_argument("--images", type=Path, metavar="DIR", help="cycles in name order")
    parser.add_argument("--fps", type=float, default=10, help="frames per second at most")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO)
    if args.webcam is not None:
        frames = webcam(args.webcam)
    elif args.video is not None:
        frames = video(args.video)
    else:
        frames = images(args.images)
    try:
        with contextlib.suppress(KeyboardInterrupt):
            asyncio.run(_main(args.hub, frames, args.fps))
    except* SourceError as group:
        parser.exit(1, f"jbot-sim-camera: {group.exceptions[0]}\n")
    except* HubNotFoundError as group:
        parser.exit(1, f"jbot-sim-camera: {group.exceptions[0]}\n")
