"""Standalone topology: `jbot-hub` and `jbot-robot --sim` as two processes on one machine, the
agent dialling the hub on localhost, as the systemd units run them on the JetBot."""

import asyncio
import signal
import socket
import sys
import uuid
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from pathlib import Path

from jbot import topics
from jbot.v1.drive_pb2 import DriveCommand, WheelDuty
from jbot.v1.sync_pb2 import ROLE_DASHBOARD, ROLE_ROBOT
from jbot_client import HubClient

TIMEOUT_S = 20
BIN = Path(sys.executable).parent


def free_port() -> int:
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


@asynccontextmanager
async def process(*args: str) -> AsyncIterator[asyncio.subprocess.Process]:
    """Run a console script; on exit stop it as systemd does and require a clean exit."""
    started = await asyncio.create_subprocess_exec(*args, stderr=asyncio.subprocess.PIPE)
    try:
        yield started
    finally:
        started.send_signal(signal.SIGTERM)
        async with asyncio.timeout(TIMEOUT_S):
            _, stderr = await started.communicate()
        # uvicorn re-raises the signal once it has shut down gracefully.
        assert started.returncode in (0, -signal.SIGTERM), stderr.decode()


async def test_the_agent_drives_for_a_hub_on_the_same_machine(tmp_path: Path) -> None:
    port = free_port()
    url = f"ws://127.0.0.1:{port}/sync"
    hub_args = ["--host", "127.0.0.1", "--port", str(port), "--state-dir", str(tmp_path)]
    name = f"standalone test {uuid.uuid4().hex[:8]}"
    async with (
        process(str(BIN / "jbot-hub"), *hub_args, "--name", name),
        process(str(BIN / "jbot-robot"), "--sim", "--hub", url, "--name", "jetbot"),
        HubClient(url, ROLE_DASHBOARD, "dashboard") as dashboard,
        asyncio.timeout(TIMEOUT_S),
    ):
        async for presence in dashboard.subscribe(topics.HUB_PRESENCE):
            if ROLE_ROBOT in [peer.role for peer in presence.peers]:
                break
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
