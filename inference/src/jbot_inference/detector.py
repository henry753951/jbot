from collections.abc import Callable
from dataclasses import dataclass
from typing import Protocol

import numpy as np
from numpy.typing import NDArray

type RgbImage = NDArray[np.uint8]
"""Pixels as shape (height, width, 3), RGB, first row at the top of the upright image."""


@dataclass(frozen=True)
class DetectedObject:
    """One object in an image. The box is normalised to [0, 1], origin top-left."""

    class_id: int
    label: str
    confidence: float
    x: float
    y: float
    width: float
    height: float
    track_id: int = 0
    """Stable across frames when the detector tracks objects; zero otherwise."""


class UnknownModelError(ValueError):
    """The loader does not serve a model by that name."""


class Detector(Protocol):
    """An object detection model, loaded and ready to run.

    Not thread-safe: the pipeline calls `detect` from one worker thread at a time.
    """

    @property
    def model(self) -> str:
        """Identifier published as `Detections.model`, e.g. "yolo26n"."""
        ...

    def detect(self, image: RgbImage, min_confidence: float) -> list[DetectedObject]:
        """Objects in `image` with confidence of at least `min_confidence`. Blocks."""
        ...


type LoadDetector = Callable[[str], Detector]
"""Loads a model by name, blocking until it can run; raises UnknownModelError for names it does
not serve and OSError when the weights cannot be fetched."""
