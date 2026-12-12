import math
from typing import Final

from jbot.v1.drive_pb2 import DriveParams, Twist, WheelDuty

# Wheel speeds below this are a stop. Float rounding in `linear ± angular * half_track`
# must not leave a residue that the deadband offset would turn into real duty.
_STOP_SPEED_MPS: Final = 1e-4


def twist_to_duty(twist: Twist, params: DriveParams) -> WheelDuty:
    """Wheel duty for a body twist; positive angular velocity turns left (counter-clockwise)."""
    half_track = params.track_width_m / 2
    return WheelDuty(
        left=_speed_to_duty(
            twist.linear_mps - twist.angular_rps * half_track,
            params.left_mps_per_duty,
            params.left_deadband,
        ),
        right=_speed_to_duty(
            twist.linear_mps + twist.angular_rps * half_track,
            params.right_mps_per_duty,
            params.right_deadband,
        ),
    )


def limit_duty(duty: WheelDuty, max_duty: float) -> WheelDuty:
    """Scale both wheels by one factor so neither exceeds `max_duty`, keeping the turn ratio."""
    if not (math.isfinite(duty.left) and math.isfinite(duty.right)):
        return WheelDuty()
    peak = max(abs(duty.left), abs(duty.right))
    if peak <= max_duty:
        return WheelDuty(left=duty.left, right=duty.right)
    scale = max_duty / peak
    return WheelDuty(left=duty.left * scale, right=duty.right * scale)


def wheel_speed(duty: float, mps_per_duty: float, deadband: float) -> float:
    """Ground speed of one wheel in m/s under the drive model.

    The wheel stands still up to `deadband` duty, then its speed rises linearly
    to `mps_per_duty` at duty 1, symmetrically for both directions.
    """
    magnitude = abs(duty)
    if magnitude <= deadband:
        return 0.0
    return math.copysign(mps_per_duty * (magnitude - deadband) / (1 - deadband), duty)


def _speed_to_duty(speed_mps: float, mps_per_duty: float, deadband: float) -> float:
    # Inverse of `wheel_speed`, choosing the deadband edge rather than 0 for motion.
    if abs(speed_mps) < _STOP_SPEED_MPS:
        return 0.0
    magnitude = deadband + (1 - deadband) * abs(speed_mps) / mps_per_duty
    return math.copysign(magnitude, speed_mps)
