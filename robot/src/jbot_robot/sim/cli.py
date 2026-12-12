import argparse
import asyncio
import contextlib
import logging
import random
from typing import Final

from jbot import topics
from jbot.v1.sync_pb2 import ROLE_PHONE
from jbot_client import AUTO, HubClient, HubNotFoundError, resolve_hub
from jbot_robot.sim.phone import SimPhone
from jbot_robot.sim.plant import HIDDEN_DRIVE, Plant

log = logging.getLogger("jbot_sim_phone")

_POSE_RATE_HZ: Final = 60


async def run(hub: HubClient, phone: SimPhone) -> None:
    """Follow the robot's applied duty and stream the phone's poses until cancelled."""
    async with asyncio.TaskGroup() as tasks:
        tasks.create_task(_follow(hub, phone))
        tasks.create_task(_stream(hub, phone))


async def _follow(hub: HubClient, phone: SimPhone) -> None:
    async for state in hub.subscribe(topics.DRIVE_STATE):
        phone.apply(state)


async def _stream(hub: HubClient, phone: SimPhone) -> None:
    while True:
        await hub.publish(topics.SPATIAL_PHONE_POSE, phone.pose(hub.clock.now_ns()))
        await asyncio.sleep(1 / _POSE_RATE_HZ)


async def _main(hub_arg: str) -> None:
    phone = SimPhone(Plant(HIDDEN_DRIVE, random.Random()))
    url = await resolve_hub(hub_arg)
    async with HubClient(url, ROLE_PHONE, "sim-phone") as hub:
        await run(hub, phone)


def main() -> None:
    parser = argparse.ArgumentParser(
        prog="jbot-sim-phone",
        description="Development stand-in for the phone: publishes spatial/phone_pose of a "
        "simulated robot that follows the hub's applied wheel duty.",
    )
    parser.add_argument(
        "--hub",
        default=AUTO,
        help="hub sync endpoint, ws://HOST:8765/sync, or 'auto' to discover it over mDNS "
        "(default: %(default)s)",
    )
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO)
    log.info("hidden drive model: %s", HIDDEN_DRIVE)
    try:
        with contextlib.suppress(KeyboardInterrupt):
            asyncio.run(_main(args.hub))
    except HubNotFoundError as error:
        parser.exit(1, f"jbot-sim-phone: {error}\n")
