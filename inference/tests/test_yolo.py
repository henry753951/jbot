"""YOLO26 for real, on the image Ultralytics ships. Skipped until the weights are downloaded,
e.g. by one run of `just inference-dev`."""

from pathlib import Path

import numpy as np
import pytest
from PIL import Image
from ultralytics.utils import ASSETS  # pyright: ignore[reportMissingTypeStubs]

from jbot_inference.detector import UnknownModelError
from jbot_inference.yolo import YoloDetector, select_device

WEIGHTS_DIR = Path(__file__).resolve().parent.parent / "var" / "weights"

pytestmark = pytest.mark.skipif(
    not (WEIGHTS_DIR / "yolo26n.pt").exists(), reason=f"no yolo26n.pt in {WEIGHTS_DIR}"
)


@pytest.fixture(scope="module")
def bus() -> np.ndarray[tuple[int, int, int], np.dtype[np.uint8]]:
    with Image.open(ASSETS / "bus.jpg") as image:
        return np.asarray(image.convert("RGB"))


@pytest.mark.parametrize("track", [False, True], ids=["detect", "track"])
def test_yolo26n_finds_the_bus_and_its_passengers(
    bus: np.ndarray[tuple[int, int, int], np.dtype[np.uint8]], track: bool
) -> None:
    detector = YoloDetector(
        "yolo26n", weights_dir=WEIGHTS_DIR, device=select_device("auto"), track=track
    )

    found = detector.detect(bus, min_confidence=0.4)

    labels = sorted(o.label for o in found)
    assert labels.count("bus") == 1
    assert labels.count("person") >= 3
    assert all(o.confidence >= 0.4 for o in found)
    assert all(0 <= o.x <= o.x + o.width <= 1 and 0 <= o.y <= o.y + o.height <= 1 for o in found)
    [the_bus] = [o for o in found if o.label == "bus"]
    assert the_bus.width > 0.8
    assert all(o.track_id > 0 for o in found) == track


def test_only_yolo26_detection_models_load() -> None:
    with pytest.raises(UnknownModelError):
        YoloDetector("../../etc/passwd", weights_dir=WEIGHTS_DIR, device="cpu", track=False)
