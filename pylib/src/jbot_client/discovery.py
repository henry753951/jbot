"""Finding the hub on the local network through its Bonjour/mDNS advertisement."""

import asyncio
import contextlib
import logging
from collections.abc import AsyncGenerator
from dataclasses import dataclass
from typing import Final

from google.protobuf.message import DecodeError
from websockets.asyncio.client import connect
from websockets.exceptions import WebSocketException
from zeroconf import IPVersion, ServiceStateChange, Zeroconf
from zeroconf.asyncio import AsyncServiceBrowser, AsyncServiceInfo, AsyncZeroconf

from jbot.v1.sync_pb2 import Frame, Hello, Role

log = logging.getLogger(__name__)

SERVICE_TYPE: Final = "_jbot._tcp.local."
"""The hub's DNS-SD service type. TXT keys: `path` (WebSocket path, e.g. /sync), `udp` (UDP
stream port, 0 without one) and `auth` (`token` when it requires an access token). The SRV
port is the WebSocket's."""

AUTO: Final = "auto"
"""The `--hub` value that means: discover the hub."""

_RESOLVE_TIMEOUT_MS: Final = 3000
_PROBE_TIMEOUT_S: Final = 2.0


class HubNotFoundError(Exception):
    """No hub advertised itself on the local network in time."""


@dataclass(frozen=True)
class AdvertisedHub:
    name: str
    """Instance name, e.g. "JBot hub on mac-mini"."""
    url: str
    """WebSocket URL of its sync endpoint."""
    token_required: bool = False


async def browse_hubs() -> AsyncGenerator[AdvertisedHub]:
    """Hubs advertised on the local network that this machine can reach, as they are found,
    until cancelled.

    A hub advertises every IPv4 address of its machine, including VM bridges and VPNs that
    may be unreachable from here; the URL uses the first address that accepts a connection.
    """
    names: asyncio.Queue[str] = asyncio.Queue()

    def on_change(
        zeroconf: Zeroconf, service_type: str, name: str, state_change: ServiceStateChange
    ) -> None:
        if state_change in (ServiceStateChange.Added, ServiceStateChange.Updated):
            names.put_nowait(name)

    zeroconf = AsyncZeroconf(ip_version=IPVersion.V4Only)
    browser = AsyncServiceBrowser(zeroconf.zeroconf, SERVICE_TYPE, handlers=[on_change])
    try:
        while True:
            name = await names.get()
            info = AsyncServiceInfo(SERVICE_TYPE, name)
            if not await info.async_request(zeroconf.zeroconf, _RESOLVE_TIMEOUT_MS):
                log.debug("could not resolve %s", name)
                continue
            if info.port is None:
                continue
            address = await _first_reachable(info.parsed_addresses(IPVersion.V4Only), info.port)
            if address is None:
                log.warning("%s is advertised but unreachable from here", name)
                continue
            path = (info.properties.get(b"path") or b"/sync").decode()
            yield AdvertisedHub(
                name=name.removesuffix("." + SERVICE_TYPE),
                url=f"ws://{address}:{info.port}{path}",
                token_required=info.properties.get(b"auth") == b"token",
            )
    finally:
        await browser.async_cancel()
        await zeroconf.async_close()


async def _first_reachable(addresses: list[str], port: int) -> str | None:
    async def connect(address: str) -> str:
        _, writer = await asyncio.open_connection(address, port)
        writer.close()
        await writer.wait_closed()
        return address

    attempts = [asyncio.create_task(connect(address)) for address in addresses]
    try:
        for attempt in asyncio.as_completed(attempts, timeout=_PROBE_TIMEOUT_S):
            with contextlib.suppress(OSError):
                return await attempt
    except TimeoutError:
        pass
    finally:
        for attempt in attempts:
            attempt.cancel()
        await asyncio.gather(*attempts, return_exceptions=True)
    return None


async def discover_hub(role: Role, name: str, token: str = "", timeout_s: float = 10.0) -> str:
    """The sync URL of the first hub found that would admit this client.

    Without a token that is a hub that requires none. With one, it is a hub that requires a
    token and accepts this one, checked by a Hello closed right after the Welcome; never a hub
    that requires none, so a configured client does not follow a stranger's hub. Every hub that
    requires a token is offered this one. Raises HubNotFoundError after `timeout_s`.
    """
    hello = Hello(role=role, client_name=name, token=token)
    skipped: dict[str, str] = {}
    hubs = browse_hubs()
    try:
        async with asyncio.timeout(timeout_s):
            async for hub in hubs:
                reason = await _refusal(hub, hello)
                if reason is None:
                    log.info("found %s at %s", hub.name, hub.url)
                    return hub.url
                if skipped.get(hub.name) != reason:
                    log.info("skipping %s: %s", hub.name, reason)
                skipped[hub.name] = reason
    except TimeoutError:
        pass
    finally:
        await hubs.aclose()
    found = "".join(f"; '{hub}' {reason}" for hub, reason in skipped.items())
    raise HubNotFoundError(
        f"no hub on the local network admitted this client within {timeout_s:g} s{found}; "
        "start one (`just hub-dev` or `just up`) or pass --hub ws://HOST:8765/sync"
    )


async def resolve_hub(
    hub: str, role: Role, name: str, token: str = "", timeout_s: float = 10.0
) -> str:
    """A `--hub` argument as a sync URL: AUTO discovers one (see `discover_hub`), anything else
    is taken as given."""
    return await discover_hub(role, name, token, timeout_s) if hub == AUTO else hub


async def _refusal(hub: AdvertisedHub, hello: Hello) -> str | None:
    """Why `hub` would not admit `hello`, or None when it would."""
    if not hub.token_required:
        if hello.token:
            return "requires no access token, but this client has one: pass --hub to use it"
        return None
    if not hello.token:
        return "requires an access token: pass --token or set JBOT_HUB_TOKEN"
    if not await _welcomes(hub.url, hello):
        return "rejects this access token"
    return None


async def _welcomes(url: str, hello: Hello) -> bool:
    try:
        async with asyncio.timeout(_PROBE_TIMEOUT_S), connect(url, compression=None) as websocket:
            await websocket.send(Frame(hello=hello).SerializeToString())
            reply = await websocket.recv(decode=False)
            return Frame.FromString(reply).HasField("welcome")
    except (OSError, TimeoutError, WebSocketException, DecodeError) as error:
        log.debug("%s did not welcome this client: %s", url, error)
        return False
