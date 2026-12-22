import argparse
import logging
import os
from collections.abc import AsyncGenerator
from contextlib import AsyncExitStack, asynccontextmanager
from dataclasses import dataclass
from pathlib import Path

import uvicorn
from starlette.applications import Starlette
from starlette.datastructures import Headers
from starlette.exceptions import HTTPException
from starlette.responses import Response
from starlette.routing import BaseRoute, Mount
from starlette.staticfiles import StaticFiles
from starlette.types import Scope

from jbot_hub.discovery import SYNC_PATH, Advertisement, advertised, default_name, lan_addresses
from jbot_hub.sync import Hub
from jbot_hub.transport import open_datagram_endpoint, sync_route

# A peer that vanished without closing its connection (Wi-Fi gone, process frozen) stays in
# hub/presence, and keeps receiving the calls it serves, until a ping goes unanswered. Also how
# soon a client that stopped reading its frames is dropped.
_PING_INTERVAL_S = 5.0
_PING_TIMEOUT_S = 10.0

log = logging.getLogger("jbot_hub")


@dataclass(frozen=True)
class Settings:
    state_dir: Path = Path("var/state")
    dashboard_dir: Path = Path("../dashboard/dist")
    udp: tuple[str, int] | None = None
    """(host, port) of the UDP stream channel; None carries streams over WebSocket only."""
    advertisement: Advertisement | None = None
    """How to announce the hub over mDNS; None stays silent."""
    token: str | None = None
    """The access token every client's Hello must carry; None lets anyone connect."""


def create_app(settings: Settings) -> Starlette:
    hub = Hub(settings.state_dir, settings.token)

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


def _print_access(token: str, host: str, port: int) -> None:
    address = lan_addresses(host)[0]
    print(
        "Clients need the access token:\n"
        f"  dashboard  http://{address}:{port}/#token={token}\n"
        f"  phone      Settings > Hub > Access Token: {token}\n"
        f"  python     --token {token}, or JBOT_HUB_TOKEN={token}\n"
        "It travels in clear text: it keeps out others on this network who do not have it, "
        "not anyone who can capture the traffic.",
        flush=True,
    )


class _SinglePageApp(StaticFiles):
    """Static files that answer unknown paths with index.html so client-side routes load."""

    async def get_response(self, path: str, scope: Scope) -> Response:
        headers = Headers(scope=scope)
        asset = path.startswith("assets/") and path.endswith((".js", ".css"))
        if (
            asset
            and "range" not in headers
            and "gzip"
            in {item.strip().lower() for item in headers.get("accept-encoding", "").split(",")}
        ):
            try:
                compressed = await super().get_response(path + ".gz", scope)
            except HTTPException as error:
                if error.status_code != 404:
                    raise
            else:
                compressed.headers["Content-Encoding"] = "gzip"
                compressed.headers["Content-Type"] = (
                    "text/css" if path.endswith(".css") else "text/javascript"
                )
                compressed.headers.add_vary_header("Accept-Encoding")
                return compressed
        try:
            response = await super().get_response(path, scope)
            if asset:
                response.headers.add_vary_header("Accept-Encoding")
            return response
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
    parser.add_argument(
        "--no-advertise",
        action="store_true",
        help="do not announce the hub over mDNS, for tests and scratch hubs",
    )
    parser.add_argument(
        "--token",
        default=os.environ.get("JBOT_HUB_TOKEN", ""),
        help="access token every client must present (default: $JBOT_HUB_TOKEN; "
        "without one anyone on the network can connect)",
    )
    args = parser.parse_args()

    udp_port: int = args.port if args.udp_port is None else args.udp_port
    token: str | None = args.token or None
    settings = Settings(
        state_dir=args.state_dir,
        udp=(args.host, udp_port) if udp_port else None,
        advertisement=None
        if args.no_advertise
        else Advertisement(args.name, args.host, args.port, token_required=token is not None),
        token=token,
    )
    logging.basicConfig(level=logging.INFO)
    if token is None:
        log.warning(
            "NO ACCESS TOKEN: anyone on this network can connect, drive the robot and clear "
            "its e-stop. Start the hub with --token or JBOT_HUB_TOKEN (`just up` does)."
        )
    else:
        _print_access(token, args.host, args.port)
    uvicorn.run(
        create_app(settings),
        host=args.host,
        port=args.port,
        # Camera frames are already JPEG/HEIC. Avoid deflating them on the event loop.
        ws_per_message_deflate=False,
        ws_ping_interval=_PING_INTERVAL_S,
        ws_ping_timeout=_PING_TIMEOUT_S,
    )
