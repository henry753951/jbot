"""Discovery against a real mDNS advertisement on this machine's interfaces."""

import asyncio
import socket
import uuid
from collections.abc import AsyncGenerator, Generator

import pytest
from zeroconf import IPVersion
from zeroconf.asyncio import AsyncServiceInfo, AsyncZeroconf

from jbot_client import (
    AUTO,
    SERVICE_TYPE,
    AdvertisedHub,
    HubNotFoundError,
    browse_hubs,
    resolve_hub,
)

TIMEOUT_S = 10


# Reserved for documentation (RFC 5737): never reachable.
UNREACHABLE = "192.0.2.1"


@pytest.fixture
def listener() -> Generator[socket.socket]:
    """A TCP port on loopback that accepts connections, standing in for the hub's."""
    with socket.create_server(("127.0.0.1", 0)) as server:
        yield server


@pytest.fixture
async def advertised(listener: socket.socket) -> AsyncGenerator[str]:
    """Advertise a hub under a unique name, as the hub does; yields that name."""
    name = f"test hub {uuid.uuid4().hex[:8]}"
    info = AsyncServiceInfo(
        SERVICE_TYPE,
        f"{name}.{SERVICE_TYPE}",
        port=listener.getsockname()[1],
        properties={"path": "/sync", "udp": "0"},
        addresses=[socket.inet_aton(UNREACHABLE), socket.inet_aton("127.0.0.1")],
        server=f"{uuid.uuid4().hex[:8]}.local.",
    )
    zeroconf = AsyncZeroconf(ip_version=IPVersion.V4Only)
    await zeroconf.async_register_service(info)
    yield name
    await zeroconf.async_unregister_service(info)
    await zeroconf.async_close()


async def test_an_advertised_hub_is_found_at_an_address_that_answers(
    advertised: str, listener: socket.socket
) -> None:
    async with asyncio.timeout(TIMEOUT_S):
        hub = await anext(hub async for hub in browse_hubs() if hub.name == advertised)

    port = listener.getsockname()[1]
    assert hub == AdvertisedHub(advertised, f"ws://127.0.0.1:{port}/sync")


async def test_an_explicit_url_is_used_as_given() -> None:
    assert await resolve_hub("ws://robot.local:8765/sync") == "ws://robot.local:8765/sync"


async def test_auto_without_a_hub_fails_with_a_hint(monkeypatch: pytest.MonkeyPatch) -> None:
    async def nothing() -> AsyncGenerator[None]:
        await asyncio.Event().wait()
        yield

    monkeypatch.setattr("jbot_client.discovery.browse_hubs", nothing)

    with pytest.raises(HubNotFoundError, match="pass --hub ws://"):
        await resolve_hub(AUTO, timeout_s=0.05)
