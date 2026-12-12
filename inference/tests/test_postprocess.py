import numpy as np
import pytest

from jbot.v1.perception_pb2 import INFERENCE_BACKEND_REMOTE, CameraFrame
from jbot_inference.detector import DetectedObject
from jbot_inference.postprocess import objects_from_corners, to_detections

LABELS = {0: "person", 5: "bus"}


def test_corners_become_clipped_boxes_with_labels() -> None:
    corners = np.array([[0.1, 0.2, 0.5, 0.6], [-0.05, 0.5, 1.2, 1.0]], dtype=np.float32)

    first, second = objects_from_corners(
        corners,
        np.array([0.9, 0.5], dtype=np.float32),
        np.array([5, 0]),
        None,
        LABELS,
    )

    assert (first.label, first.class_id, first.track_id) == ("bus", 5, 0)
    assert (first.x, first.y, first.width, first.height) == pytest.approx((0.1, 0.2, 0.4, 0.4))
    assert first.confidence == pytest.approx(0.9)
    assert (second.x, second.width) == pytest.approx((0.0, 1.0))


def test_track_ids_are_carried_when_the_model_tracks() -> None:
    [tracked] = objects_from_corners(
        np.array([[0.0, 0.0, 1.0, 1.0]]), np.array([0.7]), np.array([0]), np.array([42]), LABELS
    )

    assert tracked.track_id == 42


def test_detections_refer_to_the_frame_and_say_where_they_ran() -> None:
    frame = CameraFrame(frame_id=9, captured_at_unix_ns=123_456)
    found = DetectedObject(
        class_id=0, label="person", confidence=0.8, x=0.1, y=0.2, width=0.3, height=0.4
    )

    message = to_detections(frame, [found], model="yolo26n", inference_ms=4.5)

    assert (message.frame_id, message.captured_at_unix_ns) == (9, 123_456)
    assert (message.model, message.backend) == ("yolo26n", INFERENCE_BACKEND_REMOTE)
    assert message.inference_ms == pytest.approx(4.5)
    [detection] = message.detections
    assert (detection.label, detection.class_id, detection.track_id) == ("person", 0, 0)
    assert detection.box.width == pytest.approx(0.3)
