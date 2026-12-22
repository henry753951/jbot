import asyncio
import logging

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
    DriveObservation,
    StartCalibration,
)
from jbot.v1.control_pb2 import CONTROL_MODE_AUTONOMOUS, CONTROL_MODE_ESTOPPED, CONTROL_MODE_MANUAL
from jbot.v1.drive_pb2 import DriveParams, DriveState
from jbot.v1.spatial_pb2 import PhoneMount
from jbot.v1.sync_pb2 import Sender
from jbot_client import CallError, HubClient
from jbot_robot.calibration.fit import (
    CalibrationFit,
    FitError,
    describe,
    fit_calibration,
    fit_problems,
)
from jbot_robot.calibration.motions import CalibrationError, MotionRecorder, PoseFeed
from jbot_robot.calibration.observer import WheelObserver
from jbot_robot.control import Control
from jbot_robot.drive import DEFAULT_PARAMS, EstopEngagedError
from jbot_robot.drive.controller import TRIM_LEASE_S, invalid_params_reason
from jbot_robot.publishing import LatestPublisher

log = logging.getLogger(__name__)

_STOPPED_BY_ESTOP = "Stopped by the e-stop"


class Calibration:
    """Serves calibration/start and calibration/cancel and publishes calibration/status.

    A run holds the robot in CALIBRATION mode (see `Control.calibrating`), so drive/command
    from clients is dropped while it drives. The e-stop ends a scheduled or running run. On
    success the fitted drive/params and spatial/phone_mount are published; a run whose fit is
    too poor fails without publishing.
    """

    def __init__(
        self, hub: HubClient, control: Control, drive_state: LatestPublisher[DriveState]
    ) -> None:
        self._hub = hub
        self._control = control
        self._poses = PoseFeed()
        self._drive_state = drive_state
        self._params: DriveParams | None = None
        self._mount: PhoneMount | None = None
        self._observations = LatestPublisher(hub, topics.CALIBRATION_OBSERVATION)
        self._observer = WheelObserver()
        self._expiry: asyncio.TimerHandle | None = None
        self._trim_expiry: asyncio.TimerHandle | None = None
        self._task: asyncio.Task[None] | None = None
        self._status = LatestPublisher(hub, topics.CALIBRATION_STATUS)
        self._status.put(CalibrationStatus(phase=CALIBRATION_PHASE_IDLE))
        self._start_at_unix_ns = 0
        self._estopped = False

    async def start(self) -> None:
        await self._hub.serve(topics.CALIBRATION_START, self._on_start)
        await self._hub.serve(topics.CALIBRATION_CANCEL, self._on_cancel)

    async def run(self) -> None:
        """Publish the status and follow poses and the e-stop until cancelled; then end any run."""
        try:
            async with asyncio.TaskGroup() as tasks:
                tasks.create_task(self._status.run())
                tasks.create_task(self._observations.run())
                tasks.create_task(self._follow_params())
                tasks.create_task(self._follow_mount())
                tasks.create_task(self._follow_poses())
                tasks.create_task(self._follow_estop())
        finally:
            self._reset_observations()
            if self._task is not None:
                self._task.cancel()
                await asyncio.wait([self._task])

    def disconnected(self) -> None:
        # A new hub may have no retained mount or drive model.
        self._mount = None
        self._params = None
        self._reset_observations()

    def reconnected(self) -> None:
        self._status.republish()
        self._reset_observations()

    def _reset_observations(self) -> None:
        self._observer = WheelObserver()
        self._report_observation(DriveObservation())

    def _clear_trim(self) -> None:
        if self._trim_expiry is None:
            return
        self._trim_expiry.cancel()
        self._trim_expiry = None
        self._control.set_trim(0, 0)
        current = self._observations.latest
        if current is not None:
            cleared = DriveObservation()
            cleared.CopyFrom(current)
            cleared.left_trim = cleared.right_trim = 0
            self._observations.put(cleared)

    def _report_observation(self, result: DriveObservation) -> None:
        if self._expiry is not None:
            self._expiry.cancel()
            self._expiry = None
        if self._trim_expiry is not None:
            self._trim_expiry.cancel()
            self._trim_expiry = None
        loop = asyncio.get_running_loop()
        if result.windows:
            self._expiry = loop.call_later(30, self._reset_observations)
        self._control.set_trim(result.left_trim, result.right_trim)
        if result.left_trim or result.right_trim:
            self._trim_expiry = loop.call_later(TRIM_LEASE_S, self._clear_trim)
        self._observations.put(result)

    async def _follow_params(self) -> None:
        async for params in self._hub.subscribe(topics.DRIVE_PARAMS):
            self._params = params if invalid_params_reason(params) is None else None
            self._reset_observations()

    async def _follow_mount(self) -> None:
        async for mount in self._hub.subscribe(topics.SPATIAL_PHONE_MOUNT):
            self._mount = mount
            self._reset_observations()

    async def _on_start(self, request: StartCalibration, _caller: Sender) -> None:
        if self._task is not None and not self._task.done():
            raise CallError("A calibration is already scheduled or running; cancel it first")
        if self._control.mode == CONTROL_MODE_ESTOPPED:
            raise CallError("The e-stop is engaged; clear it first")
        self._estopped = False
        self._task = asyncio.create_task(self._run(request.start_at_unix_ns))
        self._task.add_done_callback(self._on_finished)

    async def _on_cancel(self, _request: CancelCalibration, _caller: Sender) -> None:
        if self._task is not None:
            self._task.cancel()

    async def _follow_poses(self) -> None:
        async for pose in self._hub.subscribe(topics.SPATIAL_PHONE_POSE):
            self._poses.push(pose)
            running = self._control.mode in (CONTROL_MODE_MANUAL, CONTROL_MODE_AUTONOMOUS)
            state = self._drive_state.latest if running and self._control.driving_straight else None
            result = self._observer.observe(
                pose, state, self._params, self._mount, self._hub.clock.now_ns()
            )
            if result is not None:
                self._report_observation(result)
            elif not self._observer.sampling:
                self._clear_trim()

    async def _follow_estop(self) -> None:
        # Control publishes control/state through this client, which hands its own state
        # publishes to its subscribers.
        async for state in self._hub.subscribe(topics.CONTROL_STATE):
            self._reset_observations()
            if state.mode == CONTROL_MODE_ESTOPPED and self._task is not None:
                self._estopped = True
                self._task.cancel()

    async def _run(self, start_at_unix_ns: int) -> None:
        self._start_at_unix_ns = start_at_unix_ns
        clock = self._hub.clock
        if start_at_unix_ns > clock.now_ns():
            self._set(CALIBRATION_PHASE_SCHEDULED, "Waiting for the start time")
            await asyncio.sleep((start_at_unix_ns - clock.now_ns()) / 1e9)
        params = await self._hub.retained(topics.DRIVE_PARAMS) or DEFAULT_PARAMS
        try:
            with self._control.calibrating() as drive:
                recorder = MotionRecorder(
                    drive, self._poses, params.max_duty, self._report, clock.now_ns
                )
                segments = await recorder.record()
            # Pure Python and slow on a Jetson; keep the agent responsive meanwhile.
            fit = await asyncio.to_thread(fit_calibration, segments)
        except EstopEngagedError:
            self._set(CALIBRATION_PHASE_FAILED, _STOPPED_BY_ESTOP)
            return
        except (CalibrationError, FitError, CallError) as error:
            self._set(CALIBRATION_PHASE_FAILED, str(error))
            return
        problems = fit_problems(fit, params.max_duty)
        if problems:
            self._set(CALIBRATION_PHASE_FAILED, "Fit too poor to use: " + "; ".join(problems))
            return
        # An operator may have disabled trim or changed safety limits during the run.
        if await self._hub.retained(topics.DRIVE_PARAMS) != params:
            self._set(CALIBRATION_PHASE_FAILED, "Drive parameters changed during calibration")
            return
        await self._hub.publish(topics.DRIVE_PARAMS, _fitted_params(fit, params))
        mount = fit.mount
        await self._hub.publish(
            topics.SPATIAL_PHONE_MOUNT,
            PhoneMount(forward_m=mount.forward_m, left_m=mount.left_m, yaw_rad=mount.yaw_rad),
        )
        self._set(CALIBRATION_PHASE_SUCCEEDED, f"Calibrated: {describe(fit)}", progress=1.0)

    def _on_finished(self, task: asyncio.Task[None]) -> None:
        if task.cancelled():
            if self._estopped:
                self._set(CALIBRATION_PHASE_FAILED, _STOPPED_BY_ESTOP)
            else:
                self._set(CALIBRATION_PHASE_IDLE, "Cancelled")
        elif (error := task.exception()) is not None:
            log.error("calibration crashed", exc_info=error)
            self._set(CALIBRATION_PHASE_FAILED, "Calibration crashed; see the robot log")

    def _report(self, progress: float, message: str) -> None:
        self._set(CALIBRATION_PHASE_RUNNING, message, progress)

    def _set(self, phase: CalibrationPhase, message: str, progress: float = 0.0) -> None:
        self._status.put(
            CalibrationStatus(
                phase=phase,
                start_at_unix_ns=self._start_at_unix_ns,
                progress=progress,
                message=message,
            )
        )


def _fitted_params(fit: CalibrationFit, current: DriveParams) -> DriveParams:
    drive = fit.drive
    return DriveParams(
        left_mps_per_duty=drive.left.mps_per_duty,
        right_mps_per_duty=drive.right.mps_per_duty,
        left_deadband=max(0.0, drive.left.deadband),
        right_deadband=max(0.0, drive.right.deadband),
        track_width_m=drive.track_width_m,
        max_duty=current.max_duty,
        command_timeout_ms=current.command_timeout_ms,
        adaptive_trim=current.adaptive_trim,
    )
