import asyncio
import contextlib
import gzip
import os
import socket
import sys
import uuid
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from dataclasses import dataclass
from pathlib import Path

import uvicorn
from starlette.testclient import TestClient
from websockets.asyncio.client import connect
from websockets.exceptions import ConnectionClosed

from jbot.v1.drive_pb2 import DriveCommand, DriveParams, WheelDuty
from jbot.v1.hub_pb2 import Presence
from jbot.v1.sync_pb2 import (
    CLOSE_CODE_TOKEN_REJECTED,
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


def test_dashboard_negotiates_precompressed_assets(tmp_path: Path) -> None:
    assets = tmp_path / "dist/assets"
    assets.mkdir(parents=True)
    script = b"export const ready = true;"
    (assets / "app.js").write_bytes(script)
    (assets / "app.js.gz").write_bytes(gzip.compress(script))
    (assets / "app.css").write_text("body {}")
    app = create_app(Settings(state_dir=tmp_path / "state", dashboard_dir=assets.parent))
    with TestClient(app) as client:
        encoded = client.get("/assets/app.js", headers={"Accept-Encoding": "br, gzip"})
        assert encoded.content == script
        assert encoded.headers["content-type"] == "text/javascript"
        assert encoded.headers["content-encoding"] == "gzip"
        assert encoded.headers["vary"] == "Accept-Encoding"
        plain = client.get("/assets/app.js", headers={"Accept-Encoding": "gzip;q=0"})
        assert plain.content == script
        assert "content-encoding" not in plain.headers
        assert plain.headers["etag"] != encoded.headers["etag"]
        assert client.get("/assets/app.css").text == "body {}"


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
        advertisement=Advertisement(name, "127.0.0.1", port, token_required=True),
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
    assert hub.token_required


@dataclass
class CliRun:
    port: int
    stdout: str = ""
    stderr: str = ""
    """What the hub printed, once it has stopped."""


@asynccontextmanager
async def hub_cli(state_dir: Path, *args: str, token: str = "") -> AsyncIterator[CliRun]:
    """`jbot-hub` on a free loopback port, listening, with `token` in JBOT_HUB_TOKEN."""
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        run = CliRun(probe.getsockname()[1])
    hub = await asyncio.create_subprocess_exec(
        *(str(Path(sys.executable).parent / "jbot-hub"), "--host", "127.0.0.1"),
        *("--port", str(run.port), "--udp-port", "0", "--state-dir", str(state_dir), *args),
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
        env={**os.environ, "JBOT_HUB_TOKEN": token},
    )
    try:
        async with asyncio.timeout(TIMEOUT_S):
            while True:
                with contextlib.suppress(OSError):
                    _, writer = await asyncio.open_connection("127.0.0.1", run.port)
                    writer.close()
                    break
                await asyncio.sleep(0.1)
        yield run
    finally:
        hub.terminate()
        stdout, stderr = await hub.communicate()
        run.stdout, run.stderr = stdout.decode(), stderr.decode()


async def first_reply(port: int, token: str = "") -> Frame | int:
    """The hub's answer to a dashboard's Hello: its first frame, or the close code."""
    async with connect(f"ws://127.0.0.1:{port}/sync") as sync:
        await sync.send(
            Frame(
                hello=Hello(role=ROLE_DASHBOARD, client_name="test", token=token)
            ).SerializeToString()
        )
        try:
            return Frame.FromString(await sync.recv(decode=False))
        except ConnectionClosed as closed:
            return 0 if closed.rcvd is None else closed.rcvd.code


async def test_the_cli_with_a_token_admits_only_it_and_prints_the_dashboard_url(
    tmp_path: Path,
) -> None:
    async with hub_cli(tmp_path, "--no-advertise", token="cli-token") as run:
        assert await first_reply(run.port) == CLOSE_CODE_TOKEN_REJECTED
        assert await first_reply(run.port, token="guess") == CLOSE_CODE_TOKEN_REJECTED
        reply = await first_reply(run.port, token="cli-token")
        assert isinstance(reply, Frame)
        assert reply.HasField("welcome")

    assert f"http://127.0.0.1:{run.port}/#token=cli-token" in run.stdout
    assert "NO ACCESS TOKEN" not in run.stderr


async def test_the_cli_without_a_token_admits_anyone_and_says_so(tmp_path: Path) -> None:
    async with hub_cli(tmp_path, "--no-advertise") as run:
        reply = await first_reply(run.port)
        assert isinstance(reply, Frame)
        assert reply.HasField("welcome")

    assert "NO ACCESS TOKEN" in run.stderr


async def test_the_cli_with_no_advertise_stays_off_mdns(tmp_path: Path) -> None:
    silent, announced = (f"{kind} hub {uuid.uuid4().hex[:8]}" for kind in ("silent", "announced"))
    seen: set[str] = set()
    async with (
        hub_cli(tmp_path / "silent", "--no-advertise", "--name", silent),
        hub_cli(tmp_path / "announced", "--name", announced),
        asyncio.timeout(TIMEOUT_S),
    ):
        async for hub in browse_hubs():
            seen.add(hub.name)
            if hub.name == announced:
                break

    assert silent not in seen
