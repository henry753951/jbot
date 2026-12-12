import argparse
import asyncio
import contextlib
import logging
from functools import partial
from pathlib import Path

from jbot.v1.sync_pb2 import ROLE_SERVICE
from jbot_client import (
    HubClient,
    HubNotFoundError,
    HubRefusedError,
    add_hub_arguments,
    resolve_hub,
)
from jbot_inference.detector import LoadDetector
from jbot_inference.pipeline import DetectionPipeline
from jbot_inference.yolo import DEVICES, MODEL_NAME, YoloDetector, select_device

log = logging.getLogger("jbot_inference")


async def _serve(hub_arg: str, token: str, load: LoadDetector, default_model: str) -> None:
    url = await resolve_hub(hub_arg, ROLE_SERVICE, "inference", token)
    async with HubClient(url, ROLE_SERVICE, "inference", token=token) as hub:
        await DetectionPipeline(hub, load, default_model).run()


def main() -> None:
    parser = argparse.ArgumentParser(
        prog="jbot-inference",
        description="Remote object detection: runs YOLO26 on camera/frame and publishes "
        "perception/detections while perception/config selects the remote backend.",
    )
    add_hub_arguments(parser)
    parser.add_argument(
        "--model",
        default="yolo26n",
        help="model used until perception/config names one, and in the default config "
        "(default: %(default)s)",
    )
    parser.add_argument("--device", choices=DEVICES, default="auto")
    parser.add_argument(
        "--weights-dir",
        type=Path,
        default=Path("var/weights"),
        help="where official weights are downloaded and cached (default: %(default)s)",
    )
    parser.add_argument(
        "--track", action="store_true", help="give detections ByteTrack ids stable across frames"
    )
    args = parser.parse_args()
    if not MODEL_NAME.fullmatch(args.model):
        parser.error("--model must be one of yolo26n, yolo26s, yolo26m, yolo26l, yolo26x")
    logging.basicConfig(level=logging.INFO)
    device = select_device(args.device)
    log.info("running on %s", device)
    load = partial(YoloDetector, weights_dir=args.weights_dir, device=device, track=args.track)
    try:
        with contextlib.suppress(KeyboardInterrupt):
            asyncio.run(_serve(args.hub, args.token, load, args.model))
    except (HubNotFoundError, HubRefusedError) as error:
        parser.exit(1, f"jbot-inference: {error}\n")
