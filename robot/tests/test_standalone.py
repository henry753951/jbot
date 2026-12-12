"""Standalone topology: `jbot-hub` and `jbot-robot --sim` as two processes on one machine, the
agent dialling the hub on localhost, as the systemd units run them on the JetBot."""

import asyncio
import os
import signal
import socket
import sys
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from pathlib import Path

from jbot import topics
from jbot.v1.drive_pb2 import DriveCommand, WheelDuty
from jbot.v1.sync_pb2 import ROLE_DASHBOARD, ROLE_ROBOT
from jbot_client import HubClient

TIMEOUT_S = 20
BIN = Path(sys.executable).parent
TOKEN = "standalone-test-token"
# As the systemd units get it, from the EnvironmentFile.
ENV = {**os.environ, "JBOT_HUB_TOKEN": TOKEN}


def free_port() -> int:
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


@asynccontextmanager
async def process(*args: str) -> AsyncIterator[asyncio.subprocess.Process]:
    """Run a console script; on exit stop it as systemd does and require a clean exit."""
    started = await asyncio.create_subprocess_exec(*args, stderr=asyncio.subprocess.PIPE, env=ENV)
    try:
        yield started
    finally:
        started.send_signal(signal.SIGTERM)
        async with asyncio.timeout(TIMEOUT_S):
            _, stderr = await started.communicate()
        # uvicorn re-raises the signal once it has shut down gracefully.
        assert started.returncode in (0, -signal.SIGTERM), stderr.decode()


def hub_args(port: int, state_dir: Path) -> list[str]:
    return [
        *("--host", "127.0.0.1", "--port", str(port), "--state-dir", str(state_dir)),
        "--no-advertise",
    ]


async def robot_online(dashboard: HubClient) -> None:
    async for presence in dashboard.subscribe(topics.HUB_PRESENCE):
        if ROLE_ROBOT in [peer.role for peer in presence.peers]:
            return


async def test_the_agent_drives_for_a_hub_on_the_same_machine(tmp_path: Path) -> None:
    port = free_port()
    url = f"ws://127.0.0.1:{port}/sync"
    async with (
        process(str(BIN / "jbot-hub"), *hub_args(port, tmp_path)),
        process(str(BIN / "jbot-robot"), "--sim", "--hub", url, "--name", "jetbot"),
        HubClient(url, ROLE_DASHBOARD, "dashboard", token=TOKEN) as dashboard,
        asyncio.timeout(TIMEOUT_S),
    ):
        await robot_online(dashboard)
        command = DriveCommand(wheel_duty=WheelDuty(left=0.2, right=-0.2))
        # The robot is present before it has subscribed; keep commanding until it applies one.
        commanding = asyncio.create_task(keep_publishing(dashboard, command))
        async for state in dashboard.subscribe(topics.DRIVE_STATE):
            if state.applied == command.wheel_duty:
                break
        commanding.cancel()


async def keep_publishing(dashboard: HubClient, command: DriveCommand) -> None:
    while True:
        await dashboard.publish(topics.DRIVE_COMMAND, command)
        await asyncio.sleep(0.05)


async def test_a_second_robot_agent_is_refused_and_exits(tmp_path: Path) -> None:
    port = free_port()
    url = f"ws://127.0.0.1:{port}/sync"
    async with (
        process(str(BIN / "jbot-hub"), *hub_args(port, tmp_path)),
        process(str(BIN / "jbot-robot"), "--sim", "--hub", url, "--name", "jetbot"),
        HubClient(url, ROLE_DASHBOARD, "dashboard", token=TOKEN) as dashboard,
        asyncio.timeout(TIMEOUT_S),
    ):
        # The agent publishes control/state once it serves its commands.
        await anext(aiter(dashboard.subscribe(topics.CONTROL_STATE)))
        second = await asyncio.create_subprocess_exec(
            *(str(BIN / "jbot-robot"), "--sim", "--hub", url, "--name", "laptop"),
            stderr=asyncio.subprocess.PIPE,
            env=ENV,
        )
        _, stderr = await second.communicate()

    assert second.returncode == 1
    assert "another robot 'jetbot' is already connected to this hub" in stderr.decode()
