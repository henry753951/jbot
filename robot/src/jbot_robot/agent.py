"""`jbot-robot`: the robot agent. Drives the motors for the hub it dials out to; the composition
root and the only place that picks the motor implementation."""

import argparse
import asyncio
import contextlib
import logging
import signal
import socket
from contextlib import ExitStack

from jbot import topics
from jbot.v1.sync_pb2 import CLOSE_CODE_SERVE_CONFLICT, ROLE_ROBOT
from jbot_client import (
    HubClient,
    HubNotFoundError,
    HubRefusedError,
    add_hub_arguments,
    resolve_hub,
)
from jbot_robot.calibration import Calibration
from jbot_robot.control import Control
from jbot_robot.drive import DEFAULT_PARAMS, DriveController
from jbot_robot.hardware import MotorHatWiring, Motors, SimulatedMotors, open_motor_hat
from jbot_robot.publishing import LatestPublisher

log = logging.getLogger("jbot_robot")


async def run(hub: HubClient, motors: Motors) -> None:
    """Serve the robot's topics through `hub` until cancelled; the motors stop on the way out.

    The command timeout, `max_duty` and the e-stop latch live here, not at the hub: when the
    hub or the network goes away the motors stop within `command_timeout_ms`.
    """
    drive_state = LatestPublisher(hub, topics.DRIVE_STATE)
    drive = DriveController(motors, drive_state.put)
    control = Control(hub, drive)
    calibration = Calibration(hub, control, drive_state)
    try:
        await control.start()
        await calibration.start()
        async with asyncio.TaskGroup() as tasks:
            tasks.create_task(drive_state.run())
            tasks.create_task(control.run())
            tasks.create_task(calibration.run())
            tasks.create_task(_follow_params(hub, drive))
            tasks.create_task(_follow_connection(hub, control, calibration))
    finally:
        drive.close()


async def _follow_params(hub: HubClient, drive: DriveController) -> None:
    async for params in hub.subscribe(topics.DRIVE_PARAMS):
        drive.follow_params(params)


async def _follow_connection(hub: HubClient, control: Control, calibration: Calibration) -> None:
    while True:
        await hub.wait_connected()
        control.reconnected()
        calibration.reconnected()
        if await hub.retained(topics.DRIVE_PARAMS) is None:
            await hub.publish(topics.DRIVE_PARAMS, DEFAULT_PARAMS)
        await hub.wait_disconnected()
        calibration.disconnected()
        log.warning("lost the hub; the motors stop within the command timeout")


async def _main(hub: str, name: str, token: str, motors: Motors) -> None:
    main = asyncio.current_task()
    assert main is not None
    # systemd stops the agent with SIGTERM; end like Ctrl-C so the motors stop.
    asyncio.get_running_loop().add_signal_handler(signal.SIGTERM, main.cancel)
    url = await resolve_hub(hub, ROLE_ROBOT, name, token)
    async with HubClient(url, ROLE_ROBOT, name, token=token) as client:
        await run(client, motors)


def main() -> None:
    wiring = MotorHatWiring()
    parser = argparse.ArgumentParser(
        prog="jbot-robot", description="Run the robot agent: the motors, driven for the hub."
    )
    add_hub_arguments(parser)
    parser.add_argument(
        "--name",
        default=socket.gethostname().split(".")[0],
        help="this robot's name in hub/presence; one robot agent per hub (default: %(default)s)",
    )
    parser.add_argument("--sim", action="store_true", help="drive simulated motors")
    motor_board = parser.add_argument_group("motor board (ignored with --sim)")
    motor_board.add_argument("--i2c-bus", type=int, default=wiring.bus)
    motor_board.add_argument(
        "--motor-address", type=lambda text: int(text, 0), default=wiring.address
    )
    motor_board.add_argument(
        "--left-motor", type=int, choices=range(1, 5), default=wiring.left_motor
    )
    motor_board.add_argument(
        "--right-motor", type=int, choices=range(1, 5), default=wiring.right_motor
    )
    motor_board.add_argument("--invert-left", action="store_true")
    motor_board.add_argument("--invert-right", action="store_true")
    args = parser.parse_args()

    logging.basicConfig(level=logging.INFO)
    with ExitStack() as stack:
        if args.sim:
            motors: Motors = SimulatedMotors()
        else:
            wiring = MotorHatWiring(
                bus=args.i2c_bus,
                address=args.motor_address,
                left_motor=args.left_motor,
                right_motor=args.right_motor,
                left_inverted=args.invert_left,
                right_inverted=args.invert_right,
            )
            try:
                motors = stack.enter_context(open_motor_hat(wiring))
            except OSError as error:
                parser.exit(
                    1,
                    f"jbot-robot: cannot reach the motor board at 0x{wiring.address:02x} on "
                    f"/dev/i2c-{wiring.bus}: {error}\nCheck that this user may open the bus "
                    "(i2c group) and the board is powered, or run with --sim.\n",
                )
        try:
            with contextlib.suppress(KeyboardInterrupt, asyncio.CancelledError):
                asyncio.run(_main(args.hub, args.name, args.token, motors))
        except HubNotFoundError as error:
            parser.exit(1, f"jbot-robot: {error}\n")
        except HubRefusedError as error:
            hint = (
                "\nOnly one robot agent may serve a hub: stop the other one or use your own hub."
                if error.code == CLOSE_CODE_SERVE_CONFLICT
                else ""
            )
            parser.exit(1, f"jbot-robot: {error}{hint}\n")
