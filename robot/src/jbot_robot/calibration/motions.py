import asyncio
import math
from collections import deque
from collections.abc import Callable
from typing import Final

from jbot.v1.drive_pb2 import WheelDuty
from jbot.v1.spatial_pb2 import TRACKING_STATE_TRACKING, PhonePose, TrackingState
from jbot_robot.calibration.fit import (
    MIN_SAMPLES,
    TOO_FEW_POSES,
    FitError,
    Mount,
    Segment,
    fit_mount_yaw,
)
from jbot_robot.calibration.geometry import Sample, floor_sample, unwrapped_headings, wrap
from jbot_robot.calibration.linalg import slope

_COMMAND_PERIOD_S: Final = 0.05
_SETTLE_S: Final = 0.25
_PAUSE_S: Final = 0.3
_POSE_TIMEOUT_S: Final = 0.5
_FIRST_POSE_TIMEOUT_S: Final = 3.0
_POSE_HISTORY: Final = 1024

_RAMP_STEP: Final = 0.03
_RAMP_HOLD_S: Final = 0.45
_RAMP_STEPS_PAST_ONSET: Final = 3
_MOVING_TURN_RATE_RPS: Final = 0.15
# Test levels as fractions of the duty span between the deadband and max_duty. The deadband is
# found turning on one wheel; starting straight with a phone on board takes clearly more.
_LEVELS: Final = (0.4, 0.7, 1.0)
_MIN_DUTY_SPAN: Final = 0.08
_STRAIGHT_S: Final = 1.0
_STRAIGHT_MAX_M: Final = 0.25
_SPIN_S: Final = 1.2

_AREA_RADIUS_M: Final = 0.6
_RETURN_BEYOND_M: Final = 0.15
_RETURNED_WITHIN_M: Final = 0.05
_RETURN_TIMEOUT_S: Final = 3.0
_FACING_TOLERANCE_RAD: Final = 0.2


class CalibrationError(Exception):
    """The run cannot continue; the message is shown to the user."""


class PoseFeed:
    """The phone pose stream as calibration needs it: fresh, tracked and on the floor plane."""

    def __init__(self) -> None:
        self._samples: deque[Sample] = deque(maxlen=_POSE_HISTORY)
        self._arrived_at: float | None = None
        self._tracking: TrackingState = TRACKING_STATE_TRACKING
        self._level = True

    def push(self, pose: PhonePose) -> None:
        self._arrived_at = asyncio.get_running_loop().time()
        self._tracking = pose.tracking
        sample = floor_sample(pose)
        self._level = sample is not None
        if sample is not None and pose.tracking == TRACKING_STATE_TRACKING:
            self._samples.append(sample)

    def latest(self) -> Sample:
        """The newest sample. Raises CalibrationError unless poses are fresh and tracked."""
        if self._arrived_at is None:
            raise CalibrationError("No phone poses; mount the phone and wait until it tracks")
        if asyncio.get_running_loop().time() - self._arrived_at > _POSE_TIMEOUT_S:
            raise CalibrationError("Phone poses stopped arriving")
        if self._tracking != TRACKING_STATE_TRACKING:
            state = TrackingState.Name(self._tracking).removeprefix("TRACKING_STATE_")
            raise CalibrationError(f"Phone tracking is {state}; calibration needs full tracking")
        if not self._level or not self._samples:
            raise CalibrationError("The phone camera must face forward, not up or down")
        return self._samples[-1]

    def between(self, start_s: float, end_s: float) -> list[Sample]:
        return [s for s in self._samples if start_s <= s.t_s <= end_s]

    async def first(self) -> Sample:
        deadline = asyncio.get_running_loop().time() + _FIRST_POSE_TIMEOUT_S
        while True:
            try:
                return self.latest()
            except CalibrationError:
                if asyncio.get_running_loop().time() > deadline:
                    raise
            await asyncio.sleep(_COMMAND_PERIOD_S)


class MotionRecorder:
    """Drives the calibration test motions and records the phone poses during each.

    Wheel ramps first find each wheel's deadband in both directions; then
    straights forward and back and spins both ways run at three duty levels
    between the deadband and `max_duty`. The robot stays within
    `_AREA_RADIUS_M` of where it started or the run fails. `now_ns` is the hub
    clock, the time base of the pose timestamps.
    """

    def __init__(
        self,
        drive: Callable[[WheelDuty], None],
        poses: PoseFeed,
        max_duty: float,
        report: Callable[[float, str], None],
        now_ns: Callable[[], int],
    ) -> None:
        self._drive = drive
        self._now_ns = now_ns
        self._poses = poses
        self._max_duty = max_duty
        self._report = report
        self._origin: Sample | None = None

    async def record(self) -> list[Segment]:
        self._report(0.0, "Waiting for phone poses")
        self._origin = await self._poses.first()
        segments: list[Segment] = []
        onsets: list[float] = []
        ramps = [("left", 1), ("left", -1), ("right", 1), ("right", -1)]
        for i, (wheel, sign) in enumerate(ramps):
            direction = "forward" if sign > 0 else "backward"
            self._report(0.4 * i / len(ramps), f"Finding the {wheel} wheel deadband, {direction}")
            onset, moving = await self._ramp(wheel, sign)
            onsets.append(onset)
            segments.extend(moving)

        deadband = max(onsets)
        span = self._max_duty - deadband
        if span < _MIN_DUTY_SPAN:
            raise CalibrationError(
                f"max_duty {self._max_duty:.2f} leaves too little room above the "
                f"deadband ({deadband:.2f}) to calibrate; raise max_duty"
            )
        yaw: float | None = None
        for i, fraction in enumerate(_LEVELS):
            duty = deadband + span * fraction
            self._report(0.4 + 0.6 * i / len(_LEVELS), f"Straights and spins at duty {duty:.2f}")
            straights = [
                await self._hold(duty, duty, _STRAIGHT_S, until=self._travelled(_STRAIGHT_MAX_M)),
                await self._hold(-duty, -duty, _STRAIGHT_S, until=self._travelled(_STRAIGHT_MAX_M)),
            ]
            await self._pause()
            spins = [
                await self._hold(-duty, duty, _SPIN_S),
                await self._hold(duty, -duty, _SPIN_S),
            ]
            await self._pause()
            segments.extend(straights + spins)
            if yaw is None:
                yaw = _rough_yaw(straights)
            await self._return_to_start(deadband + span * _LEVELS[0], yaw)
        self._report(1.0, "Fitting")
        return segments

    async def _ramp(self, wheel: str, sign: int) -> tuple[float, list[Segment]]:
        """Step one wheel's duty up until the robot has turned for a few steps.

        Returns the first duty of the final run of moving steps and those steps.
        """
        moving: list[Segment] = []
        rates: list[float] = []
        onset = 0.0
        step = 1
        while len(moving) < _RAMP_STEPS_PAST_ONSET and step * _RAMP_STEP <= self._max_duty:
            duty = sign * step * _RAMP_STEP
            left, right = (duty, 0.0) if wheel == "left" else (0.0, duty)
            segment = await self._hold(left, right, _RAMP_HOLD_S)
            rate = _turn_rate(segment)
            if abs(rate) >= _MOVING_TURN_RATE_RPS:
                if not moving:
                    onset = abs(duty)
                moving.append(segment)
                rates.append(rate)
            else:
                moving.clear()
                rates.clear()
            step += 1
        await self._pause()
        if not moving:
            raise CalibrationError(
                f"The {wheel} wheel did not move the robot at duty up to {self._max_duty:.2f}"
            )
        # Driving the left wheel forward turns the robot clockwise (negative), the right counter.
        expected = -sign if wheel == "left" else sign
        if math.copysign(1, sum(rates)) != expected:
            raise CalibrationError(
                f"Positive duty on the {wheel} motor turned the robot the wrong way; "
                "check the motor numbers and inversion flags"
            )
        return onset, moving

    async def _return_to_start(self, duty: float, yaw: float) -> None:
        origin = self._origin
        assert origin is not None
        if _distance(self._poses.latest(), origin) < _RETURN_BEYOND_M:
            return

        def bearing_error(sample: Sample) -> float:
            bearing = math.atan2(origin.y_m - sample.y_m, origin.x_m - sample.x_m)
            return wrap(bearing - (sample.heading_rad - yaw))

        turn = math.copysign(duty, bearing_error(self._poses.latest()))
        await self._hold(
            -turn,
            turn,
            _RETURN_TIMEOUT_S,
            until=lambda s: bearing_error(s) * math.copysign(1, turn) < _FACING_TOLERANCE_RAD,
        )
        await self._pause()

        closest = _distance(self._poses.latest(), origin)

        def arrived(sample: Sample) -> bool:
            nonlocal closest
            distance = _distance(sample, origin)
            closest = min(closest, distance)
            return distance < _RETURNED_WITHIN_M or distance > closest + _RETURNED_WITHIN_M / 2

        await self._hold(duty, duty, _RETURN_TIMEOUT_S, until=arrived)
        await self._pause()

    async def _pause(self) -> None:
        await self._hold(0.0, 0.0, _PAUSE_S)

    async def _hold(
        self,
        left: float,
        right: float,
        duration_s: float,
        until: Callable[[Sample], bool] | None = None,
    ) -> Segment:
        """Apply constant duty for `duration_s` or until `until` holds; record the settled part."""
        loop = asyncio.get_running_loop()
        start_s = self._now_ns() / 1e9
        deadline = loop.time() + duration_s
        duty = WheelDuty(left=left, right=right)
        while loop.time() < deadline:
            self._drive(duty)
            await asyncio.sleep(_COMMAND_PERIOD_S)
            sample = self._poses.latest()
            self._check_area(sample)
            if until is not None and until(sample):
                break
        end_s = self._now_ns() / 1e9
        return Segment(left, right, self._poses.between(start_s + _SETTLE_S, end_s))

    def _travelled(self, limit_m: float) -> Callable[[Sample], bool]:
        start = self._poses.latest()
        return lambda sample: _distance(sample, start) >= limit_m

    def _check_area(self, sample: Sample) -> None:
        assert self._origin is not None
        if _distance(sample, self._origin) > _AREA_RADIUS_M:
            raise CalibrationError(
                f"The robot left the {_AREA_RADIUS_M} m calibration area; "
                "give it more room or lower max_duty"
            )


def _turn_rate(segment: Segment) -> float:
    if len(segment.samples) < MIN_SAMPLES:
        raise CalibrationError(TOO_FEW_POSES)
    return slope([s.t_s for s in segment.samples], unwrapped_headings(segment.samples))


def _rough_yaw(straights: list[Segment]) -> float:
    """Phone yaw from the phone's own travel; good enough to steer back to the start."""
    try:
        yaw, _ = fit_mount_yaw(straights, Mount(forward_m=0.0, left_m=0.0, yaw_rad=0.0))
    except FitError as error:
        raise CalibrationError(str(error)) from error
    return yaw


def _distance(a: Sample, b: Sample) -> float:
    return math.hypot(a.x_m - b.x_m, a.y_m - b.y_m)
