from collections.abc import Mapping, Sequence

import numpy as np
from numpy.typing import NDArray

from jbot.v1.perception_pb2 import (
    INFERENCE_BACKEND_REMOTE,
    BoundingBox,
    CameraFrame,
    Detection,
    Detections,
)
from jbot_inference.detector import DetectedObject


def objects_from_corners(
    corners: NDArray[np.floating],
    confidences: NDArray[np.floating],
    class_ids: NDArray[np.integer],
    track_ids: NDArray[np.integer] | None,
    labels: Mapping[int, str],
) -> list[DetectedObject]:
    """Objects from one row per detection of normalised corners (x1, y1, x2, y2).

    Corners are clipped to the image; `track_ids` is None when the model does not track.
    """
    clipped = np.clip(corners, 0.0, 1.0)
    objects: list[DetectedObject] = []
    for row, (x1, y1, x2, y2) in enumerate(clipped.tolist()):
        class_id = int(class_ids[row])
        objects.append(
            DetectedObject(
                class_id=class_id,
                label=labels[class_id],
                confidence=float(confidences[row]),
                x=x1,
                y=y1,
                width=x2 - x1,
                height=y2 - y1,
                track_id=0 if track_ids is None else int(track_ids[row]),
            )
        )
    return objects


def to_detections(
    frame: CameraFrame, objects: Sequence[DetectedObject], model: str, inference_ms: float
) -> Detections:
    """The `perception/detections` message for objects found remotely in `frame`."""
    return Detections(
        frame_id=frame.frame_id,
        captured_at_unix_ns=frame.captured_at_unix_ns,
        detections=[
            Detection(
                box=BoundingBox(x=o.x, y=o.y, width=o.width, height=o.height),
                class_id=o.class_id,
                label=o.label,
                confidence=o.confidence,
                track_id=o.track_id,
            )
            for o in objects
        ],
        model=model,
        backend=INFERENCE_BACKEND_REMOTE,
        inference_ms=inference_ms,
    )
