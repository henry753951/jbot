import asyncio
import socket
import uuid
from pathlib import Path

import uvicorn
from starlette.testclient import TestClient

from jbot.v1.drive_pb2 import DriveCommand, DriveParams, WheelDuty
from jbot.v1.hub_pb2 import Presence
from jbot.v1.sync_pb2 import (
    ROLE_DASHBOARD,
    ROLE_PHONE,
    ROLE_ROBOT,
    Frame,
    Hello,
    Publish,
    Role,
    Sender,
    Subscribe,
)
from jbot_client import browse_hubs
from jbot_hub.app import Settings, create_app
from jbot_hub.discovery import Advertisement

TIMEOUT_S = 10


def hello(role: Role, name: str = "test") -> bytes:
    return Frame(hello=Hello(role=role, client_name=name)).SerializeToString()


def test_a_publish_reaches_another_websocket_client_with_its_sender(tmp_path: Path) -> None:
    settings = Settings(state_dir=tmp_path / "state", dashboard_dir=tmp_path / "missing")
    with (
        TestClient(create_app(settings)) as client,
        client.websocket_connect("/sync") as robot,
        client.websocket_connect("/sync") as phone,
    ):
        robot.send_bytes(hello(ROLE_ROBOT))
        assert Frame.FromString(robot.receive_bytes()).welcome.udp_port == 0
        robot.send_bytes(Frame(subscribe=Subscribe(topics=["drive/command"])).SerializeToString())

        command = DriveCommand(wheel_duty=WheelDuty(left=0.1, right=0.1))
        publish = Publish(topic="drive/command", seq=1, payload=command.SerializeToString())
        phone.send_bytes(hello(ROLE_PHONE, "iphone"))
        assert Frame.FromString(phone.receive_bytes()).HasField("welcome")
        phone.send_bytes(Frame(publish=publish).SerializeToString())

        forwarded = Frame.FromString(robot.receive_bytes()).publish
        assert forwarded.topic == "drive/command"
        assert DriveCommand.FromString(forwarded.payload) == command
        assert forwarded.sender == Sender(role=ROLE_PHONE, name="iphone")


def test_dashboard_files_are_served_with_index_fallback(tmp_path: Path) -> None:
    dist = tmp_path / "dist"
    dist.mkdir()
    (dist / "index.html").write_text("<html>dashboard</html>")
    app = create_app(Settings(state_dir=tmp_path / "state", dashboard_dir=dist))
    with TestClient(app) as client:
        assert client.get("/").text == "<html>dashboard</html>"
        assert client.get("/robots/settings").text == "<html>dashboard</html>"
        with client.websocket_connect("/sync") as sync:
            sync.send_bytes(hello(ROLE_DASHBOARD))
            assert Frame.FromString(sync.receive_bytes()).HasField("welcome")
            sync.send_bytes(Frame(subscribe=Subscribe(topics=["hub/presence"])).SerializeToString())
            presence = Presence.FromString(Frame.FromString(sync.receive_bytes()).publish.payload)
            assert [peer.role for peer in presence.peers] == [ROLE_DASHBOARD]


def test_persisted_state_is_read_from_the_state_dir(tmp_path: Path) -> None:
    params = DriveParams(max_duty=0.4)
    settings = Settings(state_dir=tmp_path / "state", dashboard_dir=tmp_path / "missing")
    publish = Publish(topic="drive/params", seq=1, payload=params.SerializeToString())
    with TestClient(create_app(settings)) as client, client.websocket_connect("/sync") as sync:
        sync.send_bytes(hello(ROLE_DASHBOARD))
        sync.receive_bytes()
        sync.send_bytes(Frame(publish=publish).SerializeToString())
        sync.send_bytes(Frame(subscribe=Subscribe(topics=["drive/params"])).SerializeToString())
        sync.receive_bytes()

    assert (tmp_path / "state" / "drive" / "params.pb").read_bytes() == params.SerializeToString()


async def test_the_hub_is_found_by_clients_through_its_advertisement(tmp_path: Path) -> None:
    listener = socket.create_server(("127.0.0.1", 0))
    port = listener.getsockname()[1]
    name = f"test hub {uuid.uuid4().hex[:8]}"
    settings = Settings(
        state_dir=tmp_path / "state",
        dashboard_dir=tmp_path / "missing",
        udp=("127.0.0.1", 0),
        advertisement=Advertisement(name, "127.0.0.1", port),
    )
    server = uvicorn.Server(uvicorn.Config(create_app(settings), log_level="warning"))
    serving = asyncio.create_task(server.serve(sockets=[listener]))
    try:
        async with asyncio.timeout(TIMEOUT_S):
            hub = await anext(hub async for hub in browse_hubs() if hub.name == name)
    finally:
        server.should_exit = True
        await serving

    assert hub.url == f"ws://127.0.0.1:{port}/sync"
