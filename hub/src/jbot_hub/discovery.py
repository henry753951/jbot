"""Bonjour/mDNS advertisement of the hub, so clients started with `--hub auto` find it."""

import ipaddress
import logging
import socket
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from dataclasses import dataclass
from typing import Final

import ifaddr
from zeroconf import IPVersion
from zeroconf.asyncio import AsyncServiceInfo, AsyncZeroconf

log = logging.getLogger(__name__)

SERVICE_TYPE: Final = "_jbot._tcp.local."
"""What `jbot_client.discovery` browses for. TXT keys: `path` (the WebSocket path), `udp`
(the UDP stream port, 0 without one) and `auth` (`token` when Hello must carry the access
token, else `none`; never the token itself). The SRV port is the WebSocket's."""

SYNC_PATH: Final = "/sync"


@dataclass(frozen=True)
class Advertisement:
    name: str
    """Instance name; mDNS appends a number when another host already uses it."""
    host: str
    """The address the server listens on; 0.0.0.0 advertises every LAN IPv4 address."""
    port: int
    """The WebSocket port."""
    token_required: bool


def default_name() -> str:
    return f"JBot hub on {_short_hostname()}"


@asynccontextmanager
async def advertised(advertisement: Advertisement, udp_port: int) -> AsyncGenerator[None]:
    """Advertise the hub on the local network until the context exits."""
    addresses = lan_addresses(advertisement.host)
    info = AsyncServiceInfo(
        SERVICE_TYPE,
        f"{advertisement.name}.{SERVICE_TYPE}",
        port=advertisement.port,
        properties={
            "path": SYNC_PATH,
            "udp": str(udp_port),
            "auth": "token" if advertisement.token_required else "none",
        },
        addresses=[socket.inet_aton(address) for address in addresses],
        server=f"{_short_hostname()}.local.",
    )
    zeroconf = AsyncZeroconf(ip_version=IPVersion.V4Only)
    try:
        # Returns once probing is scheduled; awaiting the result waits for it to finish.
        # zeroconf annotates that inner awaitable without a type argument.
        registering = await zeroconf.async_register_service(info, allow_name_change=True)  # pyright: ignore[reportUnknownMemberType, reportUnknownVariableType]
        await registering
        log.info("advertising %r on %s", info.name, ", ".join(addresses))
        yield
    finally:
        # Unregisters (sends goodbye packets) before shutting down.
        await zeroconf.async_close()


def lan_addresses(host: str) -> list[str]:
    """The IPv4 addresses clients reach a server listening on `host` at; loopback if none."""
    if host not in ("0.0.0.0", ""):
        return [host]
    lan = [
        str(ip.ip)
        for adapter in ifaddr.get_adapters()
        for ip in adapter.ips
        if ip.is_IPv4 and _reachable_from_lan(str(ip.ip))
    ]
    # Loopback only: still useful to clients on this machine.
    return lan or ["127.0.0.1"]


def _reachable_from_lan(address: str) -> bool:
    ip = ipaddress.IPv4Address(address)
    return not (ip.is_loopback or ip.is_link_local)


def _short_hostname() -> str:
    return socket.gethostname().removesuffix(".local").split(".")[0]
