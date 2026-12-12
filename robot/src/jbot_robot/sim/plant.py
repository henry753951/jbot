import math
import random
from dataclasses import dataclass
from typing import Final

from jbot.v1.common_pb2 import Pose, Quaternion, Vector3

_PHONE_HEIGHT_M: Final = 0.15
_POSITION_NOISE_M: Final = 0.0015
_HEADING_NOISE_RAD: Final = 0.003


@dataclass(frozen=True)
class TrueDrive:
    """How the simulated robot really moves; calibration should recover it.

    Same wheel model as `drive.wheel_speed` (linear past a deadband), plus a
    first-order motor lag the model does not have.
    """

    left_mps_per_duty: float
    right_mps_per_duty: float
    left_deadband: float
    right_deadband: float
    track_width_m: float
    mount_forward_m: float
    mount_left_m: float
    mount_yaw_rad: float
    motor_time_constant_s: float


# Deliberately unlike drive.DEFAULT_PARAMS so a calibration run has something to find.
HIDDEN_DRIVE: Final = TrueDrive(
    left_mps_per_duty=0.42,
    right_mps_per_duty=0.46,
    left_deadband=0.14,
    right_deadband=0.11,
    track_width_m=0.105,
    mount_forward_m=0.05,
    mount_left_m=0.02,
    mount_yaw_rad=0.06,
    motor_time_constant_s=0.06,
)


class Plant:
    """A differential-drive robot on a flat floor carrying a phone.

    Floor axes are room-map +X and -Z with angles counter-clockwise seen from
    above; the robot starts at the origin.
    """

    def __init__(self, drive: TrueDrive, rng: random.Random, heading_rad: float = 0.4) -> None:
        self._drive = drive
        self._rng = rng
        self.x_m = 0.0
        self.y_m = 0.0
        self.heading_rad = heading_rad
        self._left_mps = 0.0
        self._right_mps = 0.0

    def advance(self, dt_s: float, left_duty: float, right_duty: float) -> None:
        drive = self._drive
        follow = 1 - math.exp(-dt_s / drive.motor_time_constant_s)
        left = _wheel_speed(left_duty, drive.left_mps_per_duty, drive.left_deadband)
        right = _wheel_speed(right_duty, drive.right_mps_per_duty, drive.right_deadband)
        self._left_mps += (left - self._left_mps) * follow
        self._right_mps += (right - self._right_mps) * follow
        linear = (self._left_mps + self._right_mps) / 2
        angular = (self._right_mps - self._left_mps) / drive.track_width_m
        turned = angular * dt_s
        # Move along the chord of the arc, which points at the mid-step heading.
        chord = linear * dt_s if turned == 0 else 2 * linear / angular * math.sin(turned / 2)
        middle = self.heading_rad + turned / 2
        self.x_m += chord * math.cos(middle)
        self.y_m += chord * math.sin(middle)
        self.heading_rad += turned

    def phone_pose(self) -> Pose:
        """Camera pose in the room-map frame as ARKit reports it, with tracking noise."""
        drive = self._drive
        cos, sin = math.cos(self.heading_rad), math.sin(self.heading_rad)
        x = self.x_m + cos * drive.mount_forward_m - sin * drive.mount_left_m
        y = self.y_m + sin * drive.mount_forward_m + cos * drive.mount_left_m
        heading = self.heading_rad + drive.mount_yaw_rad
        heading += self._rng.gauss(0, _HEADING_NOISE_RAD)
        # The camera looks along its -Z; turning it about +Y by `heading - pi/2`
        # points that axis at `heading` on the floor.
        half = (heading - math.pi / 2) / 2
        return Pose(
            position=Vector3(
                x=x + self._rng.gauss(0, _POSITION_NOISE_M),
                y=_PHONE_HEIGHT_M,
                z=-(y + self._rng.gauss(0, _POSITION_NOISE_M)),
            ),
            orientation=Quaternion(x=0, y=math.sin(half), z=0, w=math.cos(half)),
        )


def _wheel_speed(duty: float, mps_per_duty: float, deadband: float) -> float:
    if abs(duty) <= deadband:
        return 0.0
    return math.copysign(mps_per_duty * (abs(duty) - deadband) / (1 - deadband), duty)
