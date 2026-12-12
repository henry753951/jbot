import itertools
import math
from collections.abc import Sequence
from dataclasses import dataclass
from typing import Final

from jbot.v1.spatial_pb2 import PhonePose

# Below this horizontal component of the view direction the phone looks too
# steeply up or down for its heading to be meaningful.
_MIN_LEVEL_VIEW: Final = 0.3


@dataclass(frozen=True)
class Sample:
    """A phone pose projected onto the floor.

    Floor axes are room-map +X and -Z, so with +Y up angles grow
    counter-clockwise seen from above, matching the robot frame.
    """

    t_s: float
    """Capture time, hub time base, seconds."""
    x_m: float
    y_m: float
    heading_rad: float
    """Direction the camera looks (its -Z axis), counter-clockwise from floor +x."""


def floor_sample(pose: PhonePose) -> Sample | None:
    """The pose on the floor plane, or None when the camera faces too steeply up or down."""
    q = pose.pose.orientation
    # The camera's -Z axis rotated into the room frame.
    view_x = -2 * (q.x * q.z + q.w * q.y)
    view_z = -(1 - 2 * (q.x * q.x + q.y * q.y))
    if math.hypot(view_x, view_z) < _MIN_LEVEL_VIEW:
        return None
    return Sample(
        t_s=pose.captured_at_unix_ns / 1e9,
        x_m=pose.pose.position.x,
        y_m=-pose.pose.position.z,
        heading_rad=math.atan2(-view_z, view_x),
    )


def wrap(angle_rad: float) -> float:
    """`angle_rad` in [-pi, pi)."""
    return (angle_rad + math.pi) % math.tau - math.pi


def unwrapped_headings(samples: Sequence[Sample]) -> list[float]:
    """Headings made continuous across the +-pi seam, starting at the first sample's."""
    if not samples:
        return []
    headings = [samples[0].heading_rad]
    for previous, sample in itertools.pairwise(samples):
        headings.append(headings[-1] + wrap(sample.heading_rad - previous.heading_rad))
    return headings


def circular_mean(angles_rad: Sequence[float]) -> float:
    return math.atan2(sum(math.sin(a) for a in angles_rad), sum(math.cos(a) for a in angles_rad))


def rotate(x: float, y: float, angle_rad: float) -> tuple[float, float]:
    """(x, y) rotated counter-clockwise by `angle_rad`."""
    cos, sin = math.cos(angle_rad), math.sin(angle_rad)
    return cos * x - sin * y, sin * x + cos * y
