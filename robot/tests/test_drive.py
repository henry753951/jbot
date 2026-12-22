import asyncio

import pytest

from jbot.v1.drive_pb2 import DriveCommand, DriveParams, DriveState, Twist, WheelDuty
from jbot_robot.drive import (
    MAX_COMMAND_TIMEOUT_MS,
    DriveController,
    EstopEngagedError,
    limit_duty,
    twist_to_duty,
    wheel_speed,
)
from jbot_robot.hardware import SimulatedMotors

from .conftest import StubbornMotors

PARAMS = DriveParams(
    left_mps_per_duty=0.5,
    right_mps_per_duty=0.5,
    left_deadband=0.0,
    right_deadband=0.0,
    track_width_m=0.2,
    max_duty=0.5,
    command_timeout_ms=100,
)


def test_straight_twist_drives_both_wheels_equally() -> None:
    duty = twist_to_duty(Twist(linear_mps=0.1), PARAMS)
    assert duty.left == pytest.approx(0.2)
    assert duty.right == pytest.approx(0.2)


def test_positive_angular_velocity_spins_left_in_place() -> None:
    duty = twist_to_duty(Twist(angular_rps=1.0), PARAMS)
    assert duty.left == pytest.approx(-0.2)
    assert duty.right == pytest.approx(0.2)


def test_deadband_offsets_nonzero_duty_and_keeps_zero_at_zero() -> None:
    params = DriveParams(
        left_mps_per_duty=0.5, right_mps_per_duty=0.5, left_deadband=0.2, right_deadband=0.2
    )
    assert twist_to_duty(Twist(), params) == WheelDuty()
    duty = twist_to_duty(Twist(linear_mps=-0.25), params)
    assert duty.left == pytest.approx(-0.6)
    assert duty.right == pytest.approx(-0.6)


def test_a_zero_twist_is_zero_duty_despite_the_deadband() -> None:
    params = DriveParams(
        left_mps_per_duty=0.5,
        right_mps_per_duty=0.5,
        left_deadband=0.2,
        right_deadband=0.2,
        track_width_m=0.12,
    )
    for twist in (Twist(), Twist(linear_mps=-0.0, angular_rps=-0.0), Twist(linear_mps=1e-9)):
        assert twist_to_duty(twist, params) == WheelDuty()
    pivot = twist_to_duty(Twist(linear_mps=0.06, angular_rps=1.0), params)
    assert pivot.left == 0.0
    assert pivot.right > 0.2


def test_wheel_speed_is_inverted_by_twist_to_duty() -> None:
    params = DriveParams(
        left_mps_per_duty=0.4,
        right_mps_per_duty=0.6,
        left_deadband=0.15,
        right_deadband=0.05,
        track_width_m=0.1,
    )
    duty = twist_to_duty(Twist(linear_mps=0.1, angular_rps=0.5), params)
    left = wheel_speed(duty.left, params.left_mps_per_duty, params.left_deadband)
    right = wheel_speed(duty.right, params.right_mps_per_duty, params.right_deadband)
    assert (left, right) == pytest.approx((0.075, 0.125))
    assert wheel_speed(0.1, 0.5, 0.15) == 0.0


def test_limit_scales_both_wheels_to_max_duty_keeping_their_ratio() -> None:
    limited = limit_duty(WheelDuty(left=1.0, right=-0.5), max_duty=0.5)
    assert limited.left == pytest.approx(0.5)
    assert limited.right == pytest.approx(-0.25)
    assert limit_duty(WheelDuty(left=float("nan"), right=0.3), max_duty=0.5) == WheelDuty()


def controlled(
    motors: SimulatedMotors | None = None,
) -> tuple[DriveController, SimulatedMotors, list[DriveState]]:
    motors = motors or SimulatedMotors()
    states: list[DriveState] = []
    controller = DriveController(motors, states.append)
    controller.follow_params(PARAMS)
    return controller, motors, states


async def test_commands_are_clamped_to_max_duty() -> None:
    drive, motors, states = controlled()

    drive.command(DriveCommand(twist=Twist(linear_mps=5.0)))
    assert (motors.left, motors.right) == pytest.approx((0.5, 0.5))

    drive.command(DriveCommand(wheel_duty=WheelDuty(left=-1.0, right=1.0)))
    assert (motors.left, motors.right) == pytest.approx((-0.5, 0.5))

    assert [state.timed_out for state in states] == [False, False]
    assert (states[-1].applied.left, states[-1].applied.right) == pytest.approx((-0.5, 0.5))


async def test_motors_stop_when_commands_stop_arriving() -> None:
    drive, motors, states = controlled()

    drive.command(DriveCommand(wheel_duty=WheelDuty(left=0.3, right=0.3)))
    await asyncio.sleep(0.06)
    drive.command(DriveCommand(wheel_duty=WheelDuty(left=0.4, right=0.4)))
    await asyncio.sleep(0.06)
    assert (motors.left, motors.right) == pytest.approx((0.4, 0.4))

    await asyncio.sleep(0.1)
    assert (motors.left, motors.right) == (0.0, 0.0)
    assert states[-1].timed_out
    assert states[-1].applied == WheelDuty()


async def test_a_commanded_stop_is_not_reported_as_a_timeout() -> None:
    drive, motors, states = controlled()

    drive.command(DriveCommand(wheel_duty=WheelDuty(left=0.3, right=0.3)))
    drive.command(DriveCommand(wheel_duty=WheelDuty()))
    await asyncio.sleep(0.2)

    assert (motors.left, motors.right) == (0.0, 0.0)
    assert not any(state.timed_out for state in states)


@pytest.mark.parametrize(
    "change",
    [
        {"max_duty": 2.0},
        {"command_timeout_ms": 0},
        {"command_timeout_ms": MAX_COMMAND_TIMEOUT_MS + 1},
        {"track_width_m": float("nan")},
        {"left_mps_per_duty": float("inf")},
    ],
    ids=str,
)
async def test_invalid_params_are_ignored(change: dict[str, float]) -> None:
    drive, motors, _ = controlled()
    invalid = DriveParams()
    invalid.CopyFrom(PARAMS)
    for field, value in change.items():
        setattr(invalid, field, value)

    drive.follow_params(invalid)
    drive.command(DriveCommand(twist=Twist(linear_mps=0.5)))

    assert (motors.left, motors.right) == pytest.approx((0.5, 0.5))
    await asyncio.sleep(0.15)
    assert (motors.left, motors.right) == (0.0, 0.0)


async def test_exclusive_control_ignores_drive_commands_and_stops_on_exit() -> None:
    drive, motors, states = controlled()

    with drive.exclusive() as apply:
        apply(WheelDuty(left=0.9, right=-0.2))
        assert (motors.left, motors.right) == pytest.approx((0.5, -0.5 * 0.2 / 0.9))
        drive.command(DriveCommand(twist=Twist(linear_mps=0.1)))
        assert (motors.left, motors.right) == pytest.approx((0.5, -0.5 * 0.2 / 0.9))
        with pytest.raises(RuntimeError, match="exclusive"):
            drive.exclusive().__enter__()

    assert (motors.left, motors.right) == (0.0, 0.0)
    assert states[-1] == DriveState(applied=WheelDuty(), timed_out=False)
    drive.command(DriveCommand(twist=Twist(linear_mps=0.1)))
    assert (motors.left, motors.right) == pytest.approx((0.2, 0.2))


async def test_exclusive_control_keeps_the_command_timeout() -> None:
    drive, motors, states = controlled()

    with drive.exclusive() as apply:
        apply(WheelDuty(left=0.3, right=0.3))
        await asyncio.sleep(0.15)
        assert (motors.left, motors.right) == (0.0, 0.0)
        assert states[-1].timed_out


async def test_the_estop_stops_the_motors_and_latches_until_released() -> None:
    drive, motors, _ = controlled()
    moving = DriveCommand(wheel_duty=WheelDuty(left=0.3, right=0.3))

    with drive.exclusive() as apply:
        apply(WheelDuty(left=0.3, right=0.3))
        drive.engage_estop()
        assert (motors.left, motors.right) == (0.0, 0.0)
        with pytest.raises(EstopEngagedError):
            apply(WheelDuty(left=0.3, right=0.3))
    drive.command(moving)
    assert (motors.left, motors.right) == (0.0, 0.0)
    with pytest.raises(EstopEngagedError), drive.exclusive():
        pass

    drive.release_estop()
    drive.command(moving)
    assert (motors.left, motors.right) == pytest.approx((0.3, 0.3))


class FailingMotors(SimulatedMotors):
    def set_duty(self, left: float, right: float) -> None:
        super().set_duty(left, right)
        if left > 0.25:
            raise OSError(121, "Remote I/O error")


async def test_motors_stop_before_a_motor_error_propagates() -> None:
    drive, motors, _ = controlled(FailingMotors())

    with pytest.raises(OSError, match="Remote I/O"):
        drive.command(DriveCommand(wheel_duty=WheelDuty(left=0.3, right=0.3)))

    assert (motors.left, motors.right) == (0.0, 0.0)


async def test_a_timeout_stop_the_motors_refuse_is_retried_until_it_gets_through() -> None:
    drive, motors, states = controlled(StubbornMotors(refusals=3))

    drive.command(DriveCommand(wheel_duty=WheelDuty(left=0.3, right=0.3)))
    await asyncio.sleep(0.12)
    assert (motors.left, motors.right) == pytest.approx((0.3, 0.3))

    await asyncio.sleep(0.3)
    assert (motors.left, motors.right) == (0.0, 0.0)
    assert states[-1] == DriveState(applied=WheelDuty(), timed_out=True)


async def test_the_estop_latches_and_keeps_stopping_when_the_motors_refuse() -> None:
    motors = StubbornMotors(refusals=0)
    drive, _, _ = controlled(motors)
    drive.command(DriveCommand(wheel_duty=WheelDuty(left=0.3, right=0.3)))
    motors.refusals = 2

    with pytest.raises(OSError, match="Remote I/O"):
        drive.engage_estop()
    drive.command(DriveCommand(wheel_duty=WheelDuty(left=0.4, right=0.4)))
    assert (motors.left, motors.right) == pytest.approx((0.3, 0.3))

    await asyncio.sleep(0.3)
    assert (motors.left, motors.right) == (0.0, 0.0)


async def test_trim_only_reduces_above_deadband_after_limiting_straight_twists() -> None:
    drive, motors, _ = controlled()
    params = DriveParams()
    params.CopyFrom(PARAMS)
    params.left_deadband = params.right_deadband = 0.1
    drive.follow_params(params)
    straight = DriveCommand(twist=Twist(linear_mps=2))
    drive.command(straight)
    drive.set_trim(0.04, 0)
    drive.command(straight)
    assert (motors.left, motors.right) == pytest.approx((0.5, 0.5))
    params.adaptive_trim = True
    drive.follow_params(params)
    for bad in ((-0.04, 0), (0.05, 0), (0, float("nan")), (0.01, 0.01)):
        drive.set_trim(*bad)
        drive.command(straight)
        assert (motors.left, motors.right) == pytest.approx((0.5, 0.5))
    drive.set_trim(0.04, 0)
    assert (motors.left, motors.right) == pytest.approx((0.5, 0.5))
    drive.command(straight)
    assert (motors.left, motors.right) == pytest.approx((0.484, 0.5))
    for command in (
        DriveCommand(twist=Twist(linear_mps=-0.1)),
        DriveCommand(twist=Twist(linear_mps=0.1, angular_rps=0.1)),
        DriveCommand(wheel_duty=WheelDuty(left=0.3, right=0.3)),
    ):
        drive.command(straight)
        drive.set_trim(0, 0.04)
        drive.command(command)
        expected = (
            twist_to_duty(command.twist, params)
            if command.HasField("twist")
            else command.wheel_duty
        )
        assert (motors.left, motors.right) == pytest.approx((expected.left, expected.right))
    drive.command(straight)
    drive.set_trim(0, 0.04)
    with drive.exclusive() as apply:
        apply(WheelDuty(left=0.3, right=0.3))
        assert (motors.left, motors.right) == pytest.approx((0.3, 0.3))
    drive.command(straight)
    assert (motors.left, motors.right) == pytest.approx((0.5, 0.5))
    drive.close()
