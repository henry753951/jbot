"""The simulated phone CLI against the real hub and robot agent over real sockets."""

import asyncio
import random
import socket
from collections.abc import AsyncGenerator
from pathlib import Path

import pytest
import uvicorn

from jbot import topics
from jbot.v1.drive_pb2 import DriveCommand, WheelDuty
from jbot.v1.spatial_pb2 import PhonePose
from jbot.v1.sync_pb2 import ROLE_DASHBOARD, ROLE_PHONE
from jbot_client import HubClient
from jbot_hub.app import Settings, create_app
from jbot_robot.hardware import SimulatedMotors
from jbot_robot.sim import HIDDEN_DRIVE, Plant, SimPhone
from jbot_robot.sim.cli import run

from .conftest import robot_agent


@pytest.fixture(params=[True, False], ids=["udp", "websocket-only"])
async def hub(tmp_path: Path, request: pytest.FixtureRequest) -> AsyncGenerator[tuple[str, bool]]:
    """URL of a running hub and whether it offers UDP."""
    settings = Settings(
        state_dir=tmp_path / "state",
        dashboard_dir=tmp_path / "missing",
        udp=("127.0.0.1", 0) if request.param else None,
    )
    server = uvicorn.Server(uvicorn.Config(create_app(settings), log_level="warning"))
    listener = socket.create_server(("127.0.0.1", 0))
    serving = asyncio.create_task(server.serve(sockets=[listener]))
    yield f"ws://127.0.0.1:{listener.getsockname()[1]}/sync", request.param
    server.should_exit = True
    await serving


async def test_the_sim_phone_streams_poses_and_follows_applied_duty(
    hub: tuple[str, bool],
) -> None:
    hub_url, udp = hub
    phone = SimPhone(Plant(HIDDEN_DRIVE, random.Random(1)))
    poses: list[PhonePose] = []
    async with (
        robot_agent(hub_url, SimulatedMotors()),
        HubClient(hub_url, ROLE_PHONE, "sim-phone") as phone_client,
        HubClient(hub_url, ROLE_DASHBOARD, "test", udp=False) as dashboard,
        asyncio.timeout(10),
    ):
        running = asyncio.create_task(run(phone_client, phone))
        receiving = asyncio.create_task(collect(dashboard, poses))
        await phone_client.wait_connected()
        # With UDP the phone publishes poses only by datagram, so these came that way.
        assert phone_client.datagrams == udp

        command = DriveCommand(wheel_duty=WheelDuty(left=0.4, right=0.4))
        for _ in range(10):
            await dashboard.publish(topics.DRIVE_COMMAND, command)
            await asyncio.sleep(0.05)

        running.cancel()
        receiving.cancel()
        await asyncio.gather(running, receiving, return_exceptions=True)

    assert len(poses) > 10
    assert poses[-1].captured_at_unix_ns > poses[0].captured_at_unix_ns
    travelled = abs(poses[-1].pose.position.x - poses[0].pose.position.x) + abs(
        poses[-1].pose.position.z - poses[0].pose.position.z
    )
    assert travelled > 0.02


async def collect(dashboard: HubClient, poses: list[PhonePose]) -> None:
    async for pose in dashboard.subscribe(topics.SPATIAL_PHONE_POSE):
        poses.append(pose)
