import re
from functools import partial
from pathlib import Path
from typing import Any, Final

import numpy as np
import torch
from numpy.typing import NDArray
from ultralytics import YOLO  # pyright: ignore[reportMissingTypeStubs]

from jbot_inference.detector import DetectedObject, RgbImage, UnknownModelError
from jbot_inference.postprocess import objects_from_corners

MODEL_NAME: Final = re.compile(r"yolo26[nsmlx]")
"""The official YOLO26 COCO detection models, nano to extra large."""

DEVICES: Final = ("auto", "cpu", "cuda", "mps")


def select_device(choice: str) -> str:
    """The torch device for a `DEVICES` choice; "auto" prefers CUDA, then Apple MPS, then CPU."""
    if choice != "auto":
        return choice
    if torch.cuda.is_available():
        return "cuda"
    if torch.backends.mps.is_available():
        return "mps"
    return "cpu"


class YoloDetector:
    """Ultralytics YOLO26, run end to end on its one-to-one head: no NMS pass.

    Loading fetches the official weights into `weights_dir` on first use. With `track`, boxes
    carry ByteTrack ids that stay stable across the frames this detector sees.
    """

    def __init__(self, model: str, *, weights_dir: Path, device: str, track: bool) -> None:
        if not MODEL_NAME.fullmatch(model):
            raise UnknownModelError(f"{model!r} is not a YOLO26 detection model (yolo26n..x)")
        self._model = model
        self._device = device
        self._track = track
        weights_dir.mkdir(parents=True, exist_ok=True)
        # Ultralytics has no usable type information; its results become numpy right away.
        self._yolo: Any = YOLO(weights_dir / f"{model}.pt")
        self._labels: dict[int, str] = dict(self._yolo.names)
        # The first run compiles kernels for the device; pay that before the first real frame.
        # Not through the tracker: ByteTrack confirms new tracks at once only on its first frame.
        self._yolo.predict(
            np.zeros((64, 64, 3), dtype=np.uint8), device=device, rect=False, verbose=False
        )

    @property
    def model(self) -> str:
        return self._model

    def detect(self, image: RgbImage, min_confidence: float) -> list[DetectedObject]:
        # Ultralytics reads numpy images as OpenCV does: BGR.
        bgr = np.ascontiguousarray(image[..., ::-1])
        run = (
            partial(self._yolo.track, persist=True, tracker="bytetrack.yaml")
            if self._track
            else self._yolo.predict
        )
        # rect=False: the square 640 letterbox (grey padding) the Core ML export on the phone
        # takes. Ultralytics' default for .pt weights pads only to a multiple of 32 (640x480
        # for a 4:3 frame), and that different input changes confidences enough for the two
        # backends to disagree on the same frame.
        [result] = run(
            bgr, conf=min_confidence, device=self._device, nms=False, rect=False, verbose=False
        )
        boxes = result.boxes
        corners: NDArray[np.float32] = boxes.xyxyn.cpu().numpy()
        confidences: NDArray[np.float32] = boxes.conf.cpu().numpy()
        class_ids: NDArray[np.int64] = boxes.cls.cpu().numpy().astype(np.int64)
        track_ids: NDArray[np.int64] | None = (
            None if boxes.id is None else boxes.id.cpu().numpy().astype(np.int64)
        )
        return objects_from_corners(corners, confidences, class_ids, track_ids, self._labels)
