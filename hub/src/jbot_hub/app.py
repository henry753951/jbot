import argparse
import logging
from collections.abc import AsyncGenerator
from contextlib import AsyncExitStack, asynccontextmanager
from dataclasses import dataclass
from pathlib import Path

import uvicorn
from starlette.applications import Starlette
from starlette.exceptions import HTTPException
from starlette.responses import Response
from starlette.routing import BaseRoute, Mount
from starlette.staticfiles import StaticFiles
from starlette.types import Scope

from jbot_hub.discovery import SYNC_PATH, Advertisement, advertised, default_name
from jbot_hub.sync import Hub
from jbot_hub.transport import open_datagram_endpoint, sync_route

# A peer that vanished without closing its connection (Wi-Fi gone, process frozen) stays in
# hub/presence, and keeps receiving the calls it serves, until a ping goes unanswered. Also how
# soon a client that stopped reading its frames is dropped.
_PING_INTERVAL_S = 5.0
_PING_TIMEOUT_S = 10.0


@dataclass(frozen=True)
class Settings:
    state_dir: Path = Path("var/state")
    dashboard_dir: Path = Path("../dashboard/dist")
    udp: tuple[str, int] | None = None
    """(host, port) of the UDP stream channel; None carries streams over WebSocket only."""
    advertisement: Advertisement | None = None
    """How to announce the hub over mDNS; None stays silent."""


def create_app(settings: Settings) -> Starlette:
    hub = Hub(settings.state_dir)

    @asynccontextmanager
    async def lifespan(_app: Starlette) -> AsyncGenerator[None]:
        async with AsyncExitStack() as stack:
            udp_port = 0
            if settings.udp is not None:
                datagrams = await open_datagram_endpoint(hub, *settings.udp)
                stack.callback(datagrams.close)
                udp_port = datagrams.get_extra_info("sockname")[1]
            if settings.advertisement is not None:
                await stack.enter_async_context(advertised(settings.advertisement, udp_port))
            yield

    routes: list[BaseRoute] = [sync_route(hub, SYNC_PATH)]
    if settings.dashboard_dir.is_dir():
        routes.append(Mount("/", app=_SinglePageApp(directory=settings.dashboard_dir, html=True)))
    return Starlette(routes=routes, lifespan=lifespan)


class _SinglePageApp(StaticFiles):
    """Static files that answer unknown paths with index.html so client-side routes load."""

    async def get_response(self, path: str, scope: Scope) -> Response:
        try:
            return await super().get_response(path, scope)
        except HTTPException as error:
            if error.status_code != 404:
                raise
            return await super().get_response("index.html", scope)


def main() -> None:
    parser = argparse.ArgumentParser(prog="jbot-hub", description="Run the JBot sync hub.")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument(
        "--udp-port",
        type=int,
        help="UDP port for stream topics (default: same as --port; 0 disables UDP)",
    )
    parser.add_argument(
        "--state-dir",
        type=Path,
        default=Settings.state_dir,
        help="where persisted state topics are stored (default: %(default)s)",
    )
    parser.add_argument(
        "--name",
        default=default_name(),
        help="name advertised over mDNS for --hub auto (default: %(default)s)",
    )
    args = parser.parse_args()

    udp_port: int = args.port if args.udp_port is None else args.udp_port
    settings = Settings(
        state_dir=args.state_dir,
        udp=(args.host, udp_port) if udp_port else None,
        advertisement=Advertisement(args.name, args.host, args.port),
    )
    logging.basicConfig(level=logging.INFO)
    uvicorn.run(
        create_app(settings),
        host=args.host,
        port=args.port,
        ws_ping_interval=_PING_INTERVAL_S,
        ws_ping_timeout=_PING_TIMEOUT_S,
    )
