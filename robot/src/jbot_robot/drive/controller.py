import asyncio
import logging
import math
from collections.abc import Callable, Generator
from contextlib import contextmanager
from typing import Final

from jbot.v1.drive_pb2 import DriveCommand, DriveParams, DriveState, WheelDuty
from jbot_robot.drive.kinematics import limit_duty, twist_to_duty
from jbot_robot.hardware import Motors

log = logging.getLogger(__name__)

# Uncalibrated starting point for a stock JetBot; calibration replaces it.
DEFAULT_PARAMS: Final = DriveParams(
    left_mps_per_duty=0.5,
    right_mps_per_duty=0.5,
    left_deadband=0.1,
    right_deadband=0.1,
    track_width_m=0.12,
    max_duty=0.5,
    command_timeout_ms=500,
)

MAX_TRIM: Final = 0.04
TRIM_LEASE_S: Final = 1.5

MAX_COMMAND_TIMEOUT_MS: Final = 2000
"""Longest command timeout the drive accepts: drive/params may come from any client, and a
longer one would let the robot keep driving that long after its commands stop."""

# How soon a stop that failed (an I2C error) is tried again; until one gets through the motors
# may still run at their last duty.
_STOP_RETRY_S: Final = 0.05


class EstopEngagedError(Exception):
    """The e-stop is engaged; nothing may move the motors until it is released."""


class DriveController:
    """Applies drive commands to the motors within the drive params and reports each change.

    Every duty goes through `max_duty`. The motors stop when no command arrives within
    `command_timeout_ms`, before any error from the motors propagates, and when the e-stop
    engages; while it is engaged nothing moves them. A stop the motors refuse is retried until
    one gets through. `on_state` gets every DriveState and must not block.
    """

    def __init__(self, motors: Motors, on_state: Callable[[DriveState], None]) -> None:
        self._motors = motors
        self._on_state = on_state
        self._params = DEFAULT_PARAMS
        self._watchdog: asyncio.TimerHandle | None = None
        self._exclusive = False
        self._estopped = False
        self._straight = False
        self._trim = (0.0, 0.0)
        self._trim_until = 0.0

    @property
    def driving_straight(self) -> bool:
        return self._straight

    def set_trim(self, left: float, right: float) -> None:
        """Lease a reduction for future straight commands, never actuate or rearm the watchdog."""
        self._trim_until = 0.0
        if not self._params.adaptive_trim or not self._straight:
            return
        if not (0 <= left <= MAX_TRIM and 0 <= right <= MAX_TRIM and (left > 0) != (right > 0)):
            return
        self._trim = left, right
        self._trim_until = asyncio.get_running_loop().time() + TRIM_LEASE_S

    def follow_params(self, params: DriveParams) -> None:
        """Use `params` from now on, unless they are invalid (logged and ignored)."""
        self._trim_until = 0.0
        self._straight = False
        problem = invalid_params_reason(params)
        if problem is not None:
            log.warning("ignoring drive/params: %s", problem)
            return
        self._params = params

    def command(self, command: DriveCommand) -> None:
        """Apply a drive/command; ignored under exclusive control or the e-stop."""
        if self._exclusive or self._estopped:
            return
        self._straight = (
            command.HasField("twist")
            and command.twist.linear_mps > 0
            and command.twist.angular_rps == 0
        )
        if not self._straight:
            self._trim_until = 0.0
        if command.HasField("twist"):
            self._apply(twist_to_duty(command.twist, self._params))
        elif command.HasField("wheel_duty"):
            self._apply(command.wheel_duty)
        else:
            self._apply(WheelDuty())

    def stop(self) -> None:
        self._halt(timed_out=False)

    def engage_estop(self) -> None:
        self._estopped = True
        self._halt(timed_out=False)

    def release_estop(self) -> None:
        self._estopped = False

    def close(self) -> None:
        if self._watchdog is not None:
            self._watchdog.cancel()
            self._watchdog = None
        self._motors.stop()

    @contextmanager
    def exclusive(self) -> Generator[Callable[[WheelDuty], None]]:
        """Give the caller sole control of the motors until the context exits.

        Yields a function that applies raw wheel duty under the same `max_duty`
        limit and command timeout as `command`, which is ignored meanwhile. It
        raises EstopEngagedError once the e-stop engages, as does entering the
        context while it is engaged. The motors stop when the context exits,
        however it exits.
        """
        if self._exclusive:
            raise RuntimeError("the drive is already under exclusive control")
        if self._estopped:
            raise EstopEngagedError("the e-stop is engaged")
        self._straight = False
        self._trim_until = 0.0
        self._exclusive = True
        try:
            yield self._apply_exclusively
        finally:
            self._exclusive = False
            self._halt(timed_out=False)

    def _apply_exclusively(self, requested: WheelDuty) -> None:
        if self._estopped:
            raise EstopEngagedError("the e-stop is engaged")
        self._apply(requested)

    def _apply(self, requested: WheelDuty) -> None:
        applied = limit_duty(requested, self._params.max_duty)
        # Scale first. Reducing the peak before saturation would boost the other wheel.
        if self._straight and asyncio.get_running_loop().time() < self._trim_until:
            left, right = self._trim
            applied.left -= left * max(0, applied.left - self._params.left_deadband)
            applied.right -= right * max(0, applied.right - self._params.right_deadband)
        try:
            self._motors.set_duty(applied.left, applied.right)
        except BaseException:
            self._halt(timed_out=False)
            raise
        self._on_state(DriveState(applied=applied, timed_out=False))
        if applied.left == 0 and applied.right == 0:
            # Nothing is left for the watchdog to stop, so a commanded stop must
            # not be reported later as a timeout.
            self._disarm_watchdog()
        else:
            self._arm_watchdog()

    def _disarm_watchdog(self) -> None:
        if self._watchdog is not None:
            self._watchdog.cancel()
            self._watchdog = None

    def _arm_watchdog(self) -> None:
        self._disarm_watchdog()
        timeout_s = self._params.command_timeout_ms / 1000
        self._watchdog = asyncio.get_running_loop().call_later(timeout_s, self._halt_on_timer, True)

    def _halt_on_timer(self, timed_out: bool) -> None:
        self._watchdog = None
        try:
            self._halt(timed_out=timed_out)
        except OSError:
            log.exception("stopping the motors failed; trying again")

    def _halt(self, *, timed_out: bool) -> None:
        self._straight = False
        self._trim_until = 0.0
        self._disarm_watchdog()
        try:
            self._motors.stop()
        except BaseException:
            self._watchdog = asyncio.get_running_loop().call_later(
                _STOP_RETRY_S, self._halt_on_timer, timed_out
            )
            raise
        self._on_state(DriveState(applied=WheelDuty(), timed_out=timed_out))


def invalid_params_reason(params: DriveParams) -> str | None:
    if not all(math.isfinite(value) for value in _float_fields(params)):
        return "every value must be finite"
    if params.left_mps_per_duty <= 0 or params.right_mps_per_duty <= 0:
        return "mps_per_duty must be positive"
    if not (0 <= params.left_deadband < 1 and 0 <= params.right_deadband < 1):
        return "deadband must be in [0, 1)"
    if params.track_width_m <= 0:
        return "track_width_m must be positive"
    if not 0 < params.max_duty <= 1:
        return "max_duty must be in (0, 1]"
    if not 0 < params.command_timeout_ms <= MAX_COMMAND_TIMEOUT_MS:
        return f"command_timeout_ms must be in (0, {MAX_COMMAND_TIMEOUT_MS}]"
    return None


def _float_fields(params: DriveParams) -> tuple[float, ...]:
    return (
        params.left_mps_per_duty,
        params.right_mps_per_duty,
        params.left_deadband,
        params.right_deadband,
        params.track_width_m,
        params.max_duty,
    )
