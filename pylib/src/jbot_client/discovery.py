"""Finding the hub on the local network through its Bonjour/mDNS advertisement."""

import asyncio
import contextlib
import logging
from collections.abc import AsyncGenerator
from dataclasses import dataclass
from typing import Final

from zeroconf import IPVersion, ServiceStateChange, Zeroconf
from zeroconf.asyncio import AsyncServiceBrowser, AsyncServiceInfo, AsyncZeroconf

log = logging.getLogger(__name__)

SERVICE_TYPE: Final = "_jbot._tcp.local."
"""The hub's DNS-SD service type. TXT keys: `path` (WebSocket path, e.g. /sync) and `udp`
(UDP stream port, 0 without one). The SRV port is the WebSocket's."""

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


async def discover_hub(timeout_s: float = 10.0) -> str:
    """The sync URL of the first hub found. Raises HubNotFoundError after `timeout_s`."""
    hubs = browse_hubs()
    try:
        async with asyncio.timeout(timeout_s):
            hub = await anext(hubs)
    except TimeoutError:
        raise HubNotFoundError(
            f"no hub advertised {SERVICE_TYPE} on the local network within {timeout_s:g} s; "
            "start one (`just hub-dev` or `just up`) or pass --hub ws://HOST:8765/sync"
        ) from None
    finally:
        await hubs.aclose()
    log.info("found %s at %s", hub.name, hub.url)
    return hub.url


async def resolve_hub(hub: str, timeout_s: float = 10.0) -> str:
    """A `--hub` argument as a sync URL: AUTO discovers one, anything else is taken as given."""
    return await discover_hub(timeout_s) if hub == AUTO else hub
