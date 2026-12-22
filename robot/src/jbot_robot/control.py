"""The robot's control mode: who may drive it, and the e-stop."""

import asyncio
import logging
from collections.abc import Callable, Generator
from contextlib import contextmanager

from jbot import topics
from jbot.v1.control_pb2 import (
    CONTROL_MODE_AUTONOMOUS,
    CONTROL_MODE_CALIBRATION,
    CONTROL_MODE_ESTOPPED,
    CONTROL_MODE_MANUAL,
    ControlMode,
    ControlState,
    SetControlMode,
    SetEstop,
)
from jbot.v1.drive_pb2 import WheelDuty
from jbot.v1.sync_pb2 import ROLE_DASHBOARD, ROLE_PHONE, ROLE_UNSPECIFIED, Role, Sender
from jbot_client import CallError, HubClient
from jbot_robot.drive import DriveController
from jbot_robot.publishing import LatestPublisher

log = logging.getLogger(__name__)

_HUMAN_ROLES: frozenset[Role] = frozenset({ROLE_DASHBOARD, ROLE_PHONE})
"""Who drives in MANUAL, and who alone may engage AUTONOMOUS or clear the e-stop."""


class Control:
    """Owns the control mode (control/state) and serves control/set_mode and control/estop.

    Decides whose drive/command reaches the drive: the dashboard and the phone in MANUAL, the
    pilot in AUTONOMOUS, nobody while calibrating or e-stopped. Every mode change stops the
    motors. The e-stop latches in the drive itself, so nothing moves the motors until it is
    cleared, and it outlives reconnects and restarts through the hub's persisted control/state.
    """

    def __init__(self, hub: HubClient, drive: DriveController) -> None:
        self._hub = hub
        self._drive = drive
        self._state = LatestPublisher(hub, topics.CONTROL_STATE)
        self._state.put(ControlState(mode=CONTROL_MODE_MANUAL))
        self._warned: set[tuple[Role, str]] = set()

    @property
    def mode(self) -> ControlMode:
        return self._current.mode

    @property
    def driving_straight(self) -> bool:
        return self._drive.driving_straight

    def set_trim(self, left: float, right: float) -> None:
        self._drive.set_trim(left, right)

    async def start(self) -> None:
        """Adopt an e-stop the hub still holds from before a restart, then serve the commands.

        Waits for the hub: no drive/command is applied before the mode is known.
        """
        retained = await self._hub.retained(topics.CONTROL_STATE)
        if retained is not None and retained.mode == CONTROL_MODE_ESTOPPED:
            log.warning("the e-stop is still engaged: %s", retained.estop_reason or "no reason")
            self._drive.engage_estop()
            self._change(retained)
        await self._hub.serve(topics.CONTROL_SET_MODE, self._on_set_mode)
        await self._hub.serve(topics.CONTROL_ESTOP, self._on_estop)

    async def run(self) -> None:
        """Publish control/state and pass admitted drive/command to the drive until cancelled."""
        async with asyncio.TaskGroup() as tasks:
            tasks.create_task(self._state.run())
            tasks.create_task(self._follow_commands())

    def reconnected(self) -> None:
        """After a reconnect to the hub: back to MANUAL unless e-stopped or calibrating."""
        if self.mode == CONTROL_MODE_AUTONOMOUS:
            self._change(ControlState(mode=CONTROL_MODE_MANUAL))
        self._state.republish()

    def admits(self, sender: Sender) -> bool:
        state = self._current
        if state.mode == CONTROL_MODE_MANUAL:
            return sender.role in _HUMAN_ROLES
        if state.mode == CONTROL_MODE_AUTONOMOUS:
            return sender == state.pilot
        return False

    @contextmanager
    def calibrating(self) -> Generator[Callable[[WheelDuty], None]]:
        """Hand the robot to the calibration routine until the context exits.

        The mode is CALIBRATION, so every drive/command is dropped, and the caller gets sole
        control of the motors as with `DriveController.exclusive`, whose apply function it
        yields. Back to MANUAL on exit unless the e-stop engaged meanwhile. Raises CallError
        unless the mode is MANUAL or AUTONOMOUS.
        """
        if self.mode == CONTROL_MODE_ESTOPPED:
            raise CallError("The e-stop is engaged; clear it first")
        if self.mode == CONTROL_MODE_CALIBRATION:
            raise CallError("A calibration is already running")
        try:
            self._change(ControlState(mode=CONTROL_MODE_CALIBRATION))
            with self._drive.exclusive() as apply:
                yield apply
        finally:
            if self.mode == CONTROL_MODE_CALIBRATION:
                self._change(ControlState(mode=CONTROL_MODE_MANUAL))

    @property
    def _current(self) -> ControlState:
        state = self._state.latest
        assert state is not None
        return state

    async def _on_set_mode(self, request: SetControlMode, caller: Sender) -> None:
        if request.mode not in (CONTROL_MODE_MANUAL, CONTROL_MODE_AUTONOMOUS):
            raise CallError(
                "Only MANUAL and AUTONOMOUS can be set; calibration/start and control/estop "
                "enter the others"
            )
        if self.mode == CONTROL_MODE_ESTOPPED:
            raise CallError("The e-stop is engaged; clear it first")
        if self.mode == CONTROL_MODE_CALIBRATION:
            raise CallError("Calibration is running; cancel it first")
        if request.mode == CONTROL_MODE_MANUAL:
            self._change(ControlState(mode=CONTROL_MODE_MANUAL))
            return
        if caller.role not in _HUMAN_ROLES:
            raise CallError("Only the dashboard or the phone may engage AUTONOMOUS")
        pilot = request.pilot if request.HasField("pilot") else caller
        if pilot.role == ROLE_UNSPECIFIED:
            raise CallError("The pilot needs a role")
        self._change(ControlState(mode=CONTROL_MODE_AUTONOMOUS, pilot=pilot))

    async def _on_estop(self, request: SetEstop, caller: Sender) -> None:
        if request.engaged:
            if self.mode != CONTROL_MODE_ESTOPPED:
                log.warning("e-stop engaged by %s: %s", caller.name, request.reason)
                state = ControlState(
                    mode=CONTROL_MODE_ESTOPPED, estopped_by=caller, estop_reason=request.reason
                )
                # The latch holds even when the motors refuse the stop (the drive keeps
                # retrying it), so the mode must say ESTOPPED too or nobody could clear it.
                try:
                    self._drive.engage_estop()
                finally:
                    self._change(state)
            return
        if self.mode != CONTROL_MODE_ESTOPPED:
            return
        if caller.role not in _HUMAN_ROLES:
            raise CallError("Only the dashboard or the phone may clear the e-stop")
        self._drive.release_estop()
        log.info("e-stop cleared by %s", caller.name)
        self._change(ControlState(mode=CONTROL_MODE_MANUAL))

    def _change(self, state: ControlState) -> None:
        # The new mode takes effect before the stop, which may raise.
        self._warned.clear()
        self._state.put(state)
        self._drive.stop()

    async def _follow_commands(self) -> None:
        async for delivery in self._hub.deliveries(topics.DRIVE_COMMAND):
            if self.admits(delivery.sender):
                self._drive.command(delivery.message)
            else:
                self._note_dropped(delivery.sender)

    def _note_dropped(self, sender: Sender) -> None:
        key = (sender.role, sender.name)
        if key in self._warned:
            return
        self._warned.add(key)
        log.warning(
            "dropping drive/command from %s (%s) in %s mode",
            sender.name or "?",
            Role.Name(sender.role),
            ControlMode.Name(self.mode).removeprefix("CONTROL_MODE_"),
        )
