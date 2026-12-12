"""Control-mode arbitration through the real hub: the agent with simulated motors and clients
in each role, all over loopback sockets."""

import asyncio
from collections.abc import AsyncIterator
from contextlib import AsyncExitStack, asynccontextmanager
from dataclasses import dataclass

import pytest

from jbot import topics
from jbot.v1.calibration_pb2 import CancelCalibration
from jbot.v1.control_pb2 import (
    CONTROL_MODE_AUTONOMOUS,
    CONTROL_MODE_ESTOPPED,
    CONTROL_MODE_MANUAL,
    ControlMode,
    ControlState,
    SetControlMode,
    SetEstop,
)
from jbot.v1.drive_pb2 import DriveCommand, DriveParams, WheelDuty
from jbot.v1.sync_pb2 import ROLE_DASHBOARD, ROLE_PHONE, ROLE_ROBOT, ROLE_SERVICE, Sender
from jbot_client import CallError, HubClient
from jbot_robot.drive import DEFAULT_PARAMS
from jbot_robot.hardware import SimulatedMotors

from .conftest import HubServer, StubbornMotors, robot_agent

TIMEOUT_S = 10
# Long enough for a dropped command to have reached the motors if it were applied.
SETTLE_S = 0.2


def duty(value: float) -> DriveCommand:
    return DriveCommand(wheel_duty=WheelDuty(left=value, right=value))


@dataclass
class Rig:
    server: HubServer
    motors: SimulatedMotors
    dashboard: HubClient
    phone: HubClient
    planner: HubClient

    async def drives(self, client: HubClient, value: float) -> None:
        """`client` sends a command and the motors follow it."""
        async with asyncio.timeout(TIMEOUT_S):
            while self.motors.left != pytest.approx(value):
                await client.publish(topics.DRIVE_COMMAND, duty(value))
                await asyncio.sleep(0.02)

    async def is_ignored(self, client: HubClient, value: float) -> bool:
        before = self.motors.left
        await client.publish(topics.DRIVE_COMMAND, duty(value))
        await asyncio.sleep(SETTLE_S)
        return self.motors.left == before

    async def until_served(self) -> None:
        """Wait until the agent answers calls, which it does once its control mode is set."""
        async with asyncio.timeout(TIMEOUT_S):
            while True:
                try:
                    await self.dashboard.call(topics.CALIBRATION_CANCEL, CancelCalibration())
                    return
                except CallError:
                    await asyncio.sleep(0.02)

    async def state(self, mode: ControlMode) -> ControlState:
        """The control state once the robot reports `mode`."""
        async with asyncio.timeout(TIMEOUT_S):
            async for state in self.dashboard.subscribe(topics.CONTROL_STATE):
                if state.mode == mode:
                    return state
        raise AssertionError("unreachable")


@asynccontextmanager
async def rig_on(
    server: HubServer,
    initial_mode: ControlMode = CONTROL_MODE_MANUAL,
    motors: SimulatedMotors | None = None,
) -> AsyncIterator[Rig]:
    motors = motors or SimulatedMotors()
    async with AsyncExitStack() as stack:
        await stack.enter_async_context(robot_agent(server.url, motors))
        dashboard, phone, planner = [
            await stack.enter_async_context(HubClient(server.url, role, name, udp=False))
            for role, name in (
                (ROLE_DASHBOARD, "dashboard"),
                (ROLE_PHONE, "iphone"),
                (ROLE_SERVICE, "planner"),
            )
        ]
        rig = Rig(server, motors, dashboard, phone, planner)
        await rig.until_served()
        await rig.state(initial_mode)
        yield rig


@pytest.fixture
async def rig(hub_server: HubServer) -> AsyncIterator[Rig]:
    async with rig_on(hub_server) as rig:
        yield rig


async def test_manual_mode_admits_the_dashboard_and_the_phone_only(rig: Rig) -> None:
    await rig.drives(rig.dashboard, 0.2)
    await rig.drives(rig.phone, 0.3)
    assert await rig.is_ignored(rig.planner, 0.4)


async def test_autonomous_mode_admits_only_the_pilot(rig: Rig) -> None:
    planner = Sender(role=ROLE_SERVICE, name="planner")
    await rig.drives(rig.dashboard, 0.2)

    await rig.dashboard.call(
        topics.CONTROL_SET_MODE, SetControlMode(mode=CONTROL_MODE_AUTONOMOUS, pilot=planner)
    )

    assert (await rig.state(CONTROL_MODE_AUTONOMOUS)).pilot == planner
    assert (rig.motors.left, rig.motors.right) == (0.0, 0.0)
    await rig.drives(rig.planner, 0.3)
    assert await rig.is_ignored(rig.dashboard, 0.1)
    assert await rig.is_ignored(rig.phone, 0.1)

    await rig.planner.call(topics.CONTROL_SET_MODE, SetControlMode(mode=CONTROL_MODE_MANUAL))
    await rig.state(CONTROL_MODE_MANUAL)
    assert await rig.is_ignored(rig.planner, 0.3)
    await rig.drives(rig.dashboard, 0.2)


async def test_only_the_dashboard_or_phone_engage_autonomy_and_the_caller_is_the_default_pilot(
    rig: Rig,
) -> None:
    autonomous = SetControlMode(mode=CONTROL_MODE_AUTONOMOUS)
    with pytest.raises(CallError, match="Only the dashboard or the phone"):
        await rig.planner.call(topics.CONTROL_SET_MODE, autonomous)

    await rig.phone.call(topics.CONTROL_SET_MODE, autonomous)

    state = await rig.state(CONTROL_MODE_AUTONOMOUS)
    assert state.pilot == Sender(role=ROLE_PHONE, name="iphone")
    await rig.drives(rig.phone, 0.25)


async def test_the_estop_latches_until_the_dashboard_or_phone_clears_it(rig: Rig) -> None:
    await rig.drives(rig.dashboard, 0.3)

    await rig.planner.call(topics.CONTROL_ESTOP, SetEstop(engaged=True, reason="obstacle"))

    state = await rig.state(CONTROL_MODE_ESTOPPED)
    assert (state.estopped_by, state.estop_reason) == (
        Sender(role=ROLE_SERVICE, name="planner"),
        "obstacle",
    )
    assert (rig.motors.left, rig.motors.right) == (0.0, 0.0)
    assert await rig.is_ignored(rig.dashboard, 0.3)
    with pytest.raises(CallError, match="clear it first"):
        await rig.dashboard.call(topics.CONTROL_SET_MODE, SetControlMode(mode=CONTROL_MODE_MANUAL))
    with pytest.raises(CallError, match="Only the dashboard or the phone may clear"):
        await rig.planner.call(topics.CONTROL_ESTOP, SetEstop(engaged=False))
    assert await rig.is_ignored(rig.phone, 0.3)

    await rig.phone.call(topics.CONTROL_ESTOP, SetEstop(engaged=False))

    await rig.state(CONTROL_MODE_MANUAL)
    await rig.drives(rig.dashboard, 0.3)


async def test_the_estop_engages_and_stops_the_motors_when_a_stop_fails_at_first(
    hub_server: HubServer,
) -> None:
    motors = StubbornMotors(refusals=0)
    async with rig_on(hub_server, motors=motors) as rig:
        await rig.drives(rig.dashboard, 0.3)
        motors.refusals = 2

        with pytest.raises(CallError, match="failed to handle"):
            await rig.dashboard.call(topics.CONTROL_ESTOP, SetEstop(engaged=True))

        await rig.state(CONTROL_MODE_ESTOPPED)
        await asyncio.sleep(SETTLE_S)
        assert (motors.left, motors.right) == (0.0, 0.0)
        assert await rig.is_ignored(rig.dashboard, 0.3)
        await rig.dashboard.call(topics.CONTROL_ESTOP, SetEstop(engaged=False))
        await rig.drives(rig.dashboard, 0.3)


async def test_the_estop_outlives_a_restart_of_the_agent(hub_server: HubServer) -> None:
    async with rig_on(hub_server) as rig:
        await rig.dashboard.call(topics.CONTROL_ESTOP, SetEstop(engaged=True, reason="test"))
        await rig.state(CONTROL_MODE_ESTOPPED)

    async with rig_on(hub_server, initial_mode=CONTROL_MODE_ESTOPPED) as rig:
        # Refused by the new agent, so it is up and has adopted the e-stop.
        with pytest.raises(CallError, match="clear it first"):
            await rig.dashboard.call(
                topics.CONTROL_SET_MODE, SetControlMode(mode=CONTROL_MODE_MANUAL)
            )
        assert await rig.is_ignored(rig.dashboard, 0.3)
        await rig.dashboard.call(topics.CONTROL_ESTOP, SetEstop(engaged=False))
        await rig.drives(rig.dashboard, 0.3)


async def test_motors_stop_when_the_hub_goes_away_and_the_agent_recovers(rig: Rig) -> None:
    params = DriveParams()
    params.CopyFrom(DEFAULT_PARAMS)
    params.command_timeout_ms = 200
    await rig.dashboard.publish(topics.DRIVE_PARAMS, params)
    await rig.dashboard.call(topics.CONTROL_SET_MODE, SetControlMode(mode=CONTROL_MODE_AUTONOMOUS))
    await rig.state(CONTROL_MODE_AUTONOMOUS)
    await rig.drives(rig.dashboard, 0.3)

    await rig.server.stop()
    await asyncio.sleep(0.3)
    assert (rig.motors.left, rig.motors.right) == (0.0, 0.0)

    await rig.server.start()
    async with asyncio.timeout(TIMEOUT_S):
        await rig.dashboard.wait_connected()
    await rig.state(CONTROL_MODE_MANUAL)
    await rig.drives(rig.dashboard, 0.2)
    presence = await rig.dashboard.retained(topics.HUB_PRESENCE)
    assert presence is not None
    assert ROLE_ROBOT in [peer.role for peer in presence.peers]
