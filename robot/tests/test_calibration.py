"""The calibration routine end to end on a virtual clock: the real hub on a loopback socket,
the robot agent with simulated motors, the simulated phone and a dashboard, all as hub clients."""

import asyncio
import random
from collections.abc import AsyncIterator, Awaitable, Callable
from contextlib import asynccontextmanager
from pathlib import Path

import pytest

import jbot_robot.calibration.fit
from jbot import topics
from jbot.v1.calibration_pb2 import (
    CALIBRATION_PHASE_FAILED,
    CALIBRATION_PHASE_IDLE,
    CALIBRATION_PHASE_RUNNING,
    CALIBRATION_PHASE_SCHEDULED,
    CALIBRATION_PHASE_SUCCEEDED,
    CalibrationPhase,
    CalibrationStatus,
    CancelCalibration,
    StartCalibration,
)
from jbot.v1.control_pb2 import (
    CONTROL_MODE_CALIBRATION,
    CONTROL_MODE_ESTOPPED,
    CONTROL_MODE_MANUAL,
    ControlMode,
    SetEstop,
)
from jbot.v1.drive_pb2 import DriveCommand, DriveParams, Twist
from jbot.v1.spatial_pb2 import TRACKING_STATE_LIMITED, PhoneMount, PhonePose
from jbot.v1.sync_pb2 import ROLE_DASHBOARD, ROLE_PHONE
from jbot_client import CallError, HubClient
from jbot_robot.drive import DEFAULT_PARAMS
from jbot_robot.hardware import SimulatedMotors
from jbot_robot.sim import HIDDEN_DRIVE, Plant, SimPhone
from jbot_robot.sim.cli import run as stream_poses

from .conftest import HubServer, RunVirtual, robot_agent


class PeakMotors(SimulatedMotors):
    def __init__(self) -> None:
        super().__init__()
        self.peak = 0.0

    def set_duty(self, left: float, right: float) -> None:
        super().set_duty(left, right)
        self.peak = max(self.peak, abs(left), abs(right))


class Robot:
    """The hub, the robot agent and a simulated phone, seen through a dashboard client."""

    def __init__(
        self, dashboard: HubClient, phone_client: HubClient, motors: PeakMotors, plant: Plant
    ) -> None:
        self.dashboard = dashboard
        self.phone_client = phone_client
        self.motors = motors
        self.plant = plant
        self.statuses: list[CalibrationStatus] = []
        self._status_changed = asyncio.Event()
        self._phone = asyncio.create_task(stream_poses(phone_client, SimPhone(plant)))
        self._following = asyncio.create_task(self._follow_status())

    def stop_phone(self) -> None:
        self._phone.cancel()

    async def close(self) -> None:
        for task in (self._phone, self._following):
            task.cancel()
        await asyncio.gather(self._phone, self._following, return_exceptions=True)

    async def call(self, request: StartCalibration | CancelCalibration) -> str | None:
        """Call calibration/start or calibration/cancel; the refusal, or None when accepted."""
        try:
            if isinstance(request, StartCalibration):
                await self.dashboard.call(topics.CALIBRATION_START, request)
            else:
                await self.dashboard.call(topics.CALIBRATION_CANCEL, request)
        except CallError as error:
            return str(error)
        return None

    async def mode(self) -> ControlMode:
        state = await self.dashboard.retained(topics.CONTROL_STATE)
        assert state is not None
        return state.mode

    def status(self) -> CalibrationStatus:
        return self.statuses[-1]

    async def wait_for(
        self, *phases: CalibrationPhase, timeout_s: float = 120
    ) -> CalibrationStatus:
        async with asyncio.timeout(timeout_s):
            while not self.statuses or self.status().phase not in phases:
                self._status_changed.clear()
                await self._status_changed.wait()
        return self.status()

    async def _follow_status(self) -> None:
        async for status in self.dashboard.subscribe(topics.CALIBRATION_STATUS):
            self.statuses.append(status)
            self._status_changed.set()


@asynccontextmanager
async def running_robot(state_dir: Path) -> AsyncIterator[Robot]:
    server = HubServer(state_dir)
    await server.start()
    motors = PeakMotors()
    try:
        async with (
            robot_agent(server.url, motors),
            HubClient(server.url, ROLE_PHONE, "sim-phone", udp=False) as phone,
            HubClient(server.url, ROLE_DASHBOARD, "dashboard", udp=False) as dashboard,
        ):
            robot = Robot(dashboard, phone, motors, Plant(HIDDEN_DRIVE, random.Random(7)))
            try:
                await robot.wait_for(CALIBRATION_PHASE_IDLE, timeout_s=5)
                yield robot
            finally:
                await robot.close()
    finally:
        await server.stop()


def calibrate(
    run_virtual: RunVirtual, tmp_path: Path, scenario: Callable[[Robot], Awaitable[None]]
) -> None:
    async def main() -> None:
        async with running_robot(tmp_path / "state") as robot:
            await scenario(robot)

    run_virtual(main())


def test_calibration_recovers_the_hidden_drive_and_mount(
    run_virtual: RunVirtual, tmp_path: Path
) -> None:
    async def scenario(robot: Robot) -> None:
        assert await robot.call(StartCalibration()) is None

        status = await robot.wait_for(CALIBRATION_PHASE_SUCCEEDED, CALIBRATION_PHASE_FAILED)

        assert status.phase == CALIBRATION_PHASE_SUCCEEDED, status.message
        assert status.message.startswith("Calibrated: wheel speed residual")
        params = await robot.dashboard.retained(topics.DRIVE_PARAMS)
        mount = await robot.dashboard.retained(topics.SPATIAL_PHONE_MOUNT)
        assert params is not None
        assert mount is not None
        truth = HIDDEN_DRIVE
        assert params.left_mps_per_duty == pytest.approx(truth.left_mps_per_duty, rel=0.05)
        assert params.right_mps_per_duty == pytest.approx(truth.right_mps_per_duty, rel=0.05)
        assert params.left_deadband == pytest.approx(truth.left_deadband, abs=0.015)
        assert params.right_deadband == pytest.approx(truth.right_deadband, abs=0.015)
        assert params.track_width_m == pytest.approx(truth.track_width_m, rel=0.05)
        assert (params.max_duty, params.command_timeout_ms) == (
            DEFAULT_PARAMS.max_duty,
            DEFAULT_PARAMS.command_timeout_ms,
        )
        assert mount.forward_m == pytest.approx(truth.mount_forward_m, abs=0.005)
        assert mount.left_m == pytest.approx(truth.mount_left_m, abs=0.005)
        assert mount.yaw_rad == pytest.approx(truth.mount_yaw_rad, abs=0.02)
        assert robot.motors.peak <= DEFAULT_PARAMS.max_duty
        assert (robot.motors.left, robot.motors.right) == (0.0, 0.0)
        assert robot.plant.x_m**2 + robot.plant.y_m**2 < 0.5**2
        assert await robot.mode() == CONTROL_MODE_MANUAL

    calibrate(run_virtual, tmp_path, scenario)


def test_a_poor_fit_fails_without_publishing(
    run_virtual: RunVirtual, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(jbot_robot.calibration.fit, "MAX_OFFSET_RMS_M", 0.0)

    async def scenario(robot: Robot) -> None:
        await robot.call(StartCalibration())

        status = await robot.wait_for(CALIBRATION_PHASE_SUCCEEDED, CALIBRATION_PHASE_FAILED)

        assert status.phase == CALIBRATION_PHASE_FAILED
        assert status.message.startswith("Fit too poor to use: phone offset residual")
        assert await robot.dashboard.retained(topics.DRIVE_PARAMS) == DEFAULT_PARAMS
        assert await robot.dashboard.retained(topics.SPATIAL_PHONE_MOUNT) is None

    calibrate(run_virtual, tmp_path, scenario)


def test_cancel_stops_the_motors_and_returns_to_idle(
    run_virtual: RunVirtual, tmp_path: Path
) -> None:
    async def scenario(robot: Robot) -> None:
        await robot.call(StartCalibration())
        await asyncio.sleep(2.0)
        assert robot.status().phase == CALIBRATION_PHASE_RUNNING
        assert (robot.motors.left, robot.motors.right) != (0.0, 0.0)

        assert await robot.call(CancelCalibration()) is None
        status = await robot.wait_for(CALIBRATION_PHASE_IDLE)

        assert status.message == "Cancelled"
        assert (robot.motors.left, robot.motors.right) == (0.0, 0.0)
        assert await robot.dashboard.retained(topics.DRIVE_PARAMS) == DEFAULT_PARAMS
        assert await robot.mode() == CONTROL_MODE_MANUAL

    calibrate(run_virtual, tmp_path, scenario)


def test_losing_tracking_fails_the_run(run_virtual: RunVirtual, tmp_path: Path) -> None:
    async def scenario(robot: Robot) -> None:
        await robot.call(StartCalibration())
        await asyncio.sleep(2.0)
        robot.stop_phone()
        lost = PhonePose(tracking=TRACKING_STATE_LIMITED, captured_at_unix_ns=1)
        await robot.phone_client.publish(topics.SPATIAL_PHONE_POSE, lost)

        status = await robot.wait_for(CALIBRATION_PHASE_FAILED)

        assert status.message == "Phone tracking is LIMITED; calibration needs full tracking"
        assert (robot.motors.left, robot.motors.right) == (0.0, 0.0)

    calibrate(run_virtual, tmp_path, scenario)


def test_poses_that_stop_arriving_fail_the_run(run_virtual: RunVirtual, tmp_path: Path) -> None:
    async def scenario(robot: Robot) -> None:
        await robot.call(StartCalibration())
        await asyncio.sleep(2.0)
        robot.stop_phone()

        status = await robot.wait_for(CALIBRATION_PHASE_FAILED, timeout_s=1.0)

        # Whichever notices first: the pose timeout or a motion left without samples.
        assert "stopped" in status.message
        assert (robot.motors.left, robot.motors.right) == (0.0, 0.0)

    calibrate(run_virtual, tmp_path, scenario)


def test_without_a_phone_the_run_fails_before_moving(
    run_virtual: RunVirtual, tmp_path: Path
) -> None:
    async def scenario(robot: Robot) -> None:
        robot.stop_phone()
        await robot.call(StartCalibration())

        status = await robot.wait_for(CALIBRATION_PHASE_FAILED, timeout_s=4.0)

        assert status.message == "No phone poses; mount the phone and wait until it tracks"
        assert robot.motors.peak == 0.0

    calibrate(run_virtual, tmp_path, scenario)


def test_a_scheduled_run_waits_for_its_start_time_on_the_hub_clock(
    run_virtual: RunVirtual, tmp_path: Path
) -> None:
    async def scenario(robot: Robot) -> None:
        start_at = robot.dashboard.clock.now_ns() + 10_000_000_000
        await robot.call(StartCalibration(start_at_unix_ns=start_at))

        await asyncio.sleep(9.9)
        assert robot.status().phase == CALIBRATION_PHASE_SCHEDULED
        assert robot.status().start_at_unix_ns == start_at
        assert robot.motors.peak == 0.0
        refused = await robot.call(StartCalibration())
        assert refused is not None
        assert "already scheduled or running" in refused

        await asyncio.sleep(0.2)
        assert robot.status().phase == CALIBRATION_PHASE_RUNNING

    calibrate(run_virtual, tmp_path, scenario)


def test_drive_commands_are_dropped_while_calibrating(
    run_virtual: RunVirtual, tmp_path: Path
) -> None:
    async def scenario(robot: Robot) -> None:
        await robot.call(StartCalibration())
        await asyncio.sleep(1.0)
        assert await robot.mode() == CONTROL_MODE_CALIBRATION

        duty_before = (robot.motors.left, robot.motors.right)
        await robot.dashboard.publish(
            topics.DRIVE_COMMAND, DriveCommand(twist=Twist(linear_mps=-0.3))
        )
        await robot.dashboard.retained(topics.CONTROL_STATE)

        assert (robot.motors.left, robot.motors.right) == duty_before

    calibrate(run_virtual, tmp_path, scenario)


def test_the_estop_ends_a_run_and_refuses_new_ones_until_cleared(
    run_virtual: RunVirtual, tmp_path: Path
) -> None:
    async def scenario(robot: Robot) -> None:
        await robot.call(StartCalibration())
        await asyncio.sleep(2.0)

        await robot.dashboard.call(topics.CONTROL_ESTOP, SetEstop(engaged=True))
        status = await robot.wait_for(CALIBRATION_PHASE_FAILED)

        assert status.message == "Stopped by the e-stop"
        assert (robot.motors.left, robot.motors.right) == (0.0, 0.0)
        assert await robot.mode() == CONTROL_MODE_ESTOPPED
        assert await robot.call(StartCalibration()) == "The e-stop is engaged; clear it first"

        await robot.dashboard.call(topics.CONTROL_ESTOP, SetEstop(engaged=False))
        assert await robot.call(StartCalibration()) is None

    calibrate(run_virtual, tmp_path, scenario)


def test_a_max_duty_too_close_to_the_deadband_is_refused(
    run_virtual: RunVirtual, tmp_path: Path
) -> None:
    async def scenario(robot: Robot) -> None:
        low = DriveParams()
        low.CopyFrom(DEFAULT_PARAMS)
        low.max_duty = 0.2
        await robot.dashboard.publish(topics.DRIVE_PARAMS, low)
        await robot.call(StartCalibration())

        status = await robot.wait_for(CALIBRATION_PHASE_FAILED, CALIBRATION_PHASE_SUCCEEDED)

        assert status.phase == CALIBRATION_PHASE_FAILED
        assert status.message.startswith("max_duty 0.20 leaves too little room")
        assert robot.motors.peak <= 0.2

    calibrate(run_virtual, tmp_path, scenario)


def test_passive_trim_follows_noisy_phone_feedback_and_expires(
    run_virtual: RunVirtual, tmp_path: Path
) -> None:
    async def scenario(robot: Robot) -> None:
        hub = robot.dashboard
        truth = HIDDEN_DRIVE
        params = DriveParams(
            left_mps_per_duty=truth.left_mps_per_duty,
            right_mps_per_duty=truth.right_mps_per_duty / 1.05,
            left_deadband=truth.left_deadband,
            right_deadband=truth.right_deadband,
            track_width_m=truth.track_width_m,
            max_duty=0.65,
            command_timeout_ms=500,
            adaptive_trim=True,
        )
        mount = PhoneMount(
            forward_m=truth.mount_forward_m, left_m=truth.mount_left_m, yaw_rad=truth.mount_yaw_rad
        )
        await hub.publish(topics.DRIVE_PARAMS, params)
        await hub.publish(topics.SPATIAL_PHONE_MOUNT, mount)
        await asyncio.sleep(0.2)
        assert robot.motors.peak == 0
        command = DriveCommand(twist=Twist(linear_mps=0.18))
        for _ in range(60):
            await hub.publish(topics.DRIVE_COMMAND, command)
            await asyncio.sleep(0.05)
        baseline = robot.motors.left, robot.motors.right
        for _ in range(120):
            await hub.publish(topics.DRIVE_COMMAND, command)
            await asyncio.sleep(0.05)
            if robot.motors.right < baseline[1]:
                break
        result = await hub.retained(topics.CALIBRATION_OBSERVATION)
        assert result is not None
        assert result.windows >= 5
        assert result.left_trim == 0
        assert 0 < result.right_trim <= 0.04
        assert robot.motors.left == baseline[0]
        assert robot.motors.right < baseline[1]
        robot.stop_phone()
        for _ in range(36):
            await hub.publish(topics.DRIVE_COMMAND, command)
            await asyncio.sleep(0.05)
        assert (robot.motors.left, robot.motors.right) == baseline
        result = await hub.retained(topics.CALIBRATION_OBSERVATION)
        assert result is not None
        assert result.right_trim == 0
        assert await hub.retained(topics.DRIVE_PARAMS) == params
        assert not any(status.phase == CALIBRATION_PHASE_RUNNING for status in robot.statuses)
        await asyncio.sleep(31)
        result = await hub.retained(topics.CALIBRATION_OBSERVATION)
        assert result is not None
        assert result.windows == 0

    calibrate(run_virtual, tmp_path, scenario)
