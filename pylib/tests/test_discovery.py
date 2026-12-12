"""Discovery against a real mDNS advertisement on this machine's interfaces."""

import asyncio
import socket
import uuid
from collections.abc import AsyncGenerator, Generator, Iterable

import pytest
from zeroconf import IPVersion
from zeroconf.asyncio import AsyncServiceInfo, AsyncZeroconf

from jbot.v1.sync_pb2 import ROLE_ROBOT
from jbot_client import (
    AUTO,
    SERVICE_TYPE,
    AdvertisedHub,
    HubNotFoundError,
    browse_hubs,
    resolve_hub,
)
from tests.fake_hub import FakeHub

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
        properties={"path": "/sync", "udp": "0", "auth": "token"},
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
    assert hub == AdvertisedHub(advertised, f"ws://127.0.0.1:{port}/sync", token_required=True)


async def test_an_explicit_url_is_used_as_given() -> None:
    url = "ws://robot.local:8765/sync"
    assert await resolve_hub(url, ROLE_ROBOT, "jetbot", token="s3cret") == url


def network(monkeypatch: pytest.MonkeyPatch, hubs: Iterable[AdvertisedHub]) -> None:
    """Make discovery find exactly `hubs`, in order, then nothing more."""

    async def browse() -> AsyncGenerator[AdvertisedHub]:
        for hub in hubs:
            yield hub
        await asyncio.Event().wait()

    monkeypatch.setattr("jbot_client.discovery.browse_hubs", browse)


async def test_auto_without_a_hub_fails_with_a_hint(monkeypatch: pytest.MonkeyPatch) -> None:
    network(monkeypatch, [])

    with pytest.raises(HubNotFoundError, match="pass --hub ws://"):
        await resolve_hub(AUTO, ROLE_ROBOT, "jetbot", timeout_s=0.05)


async def test_auto_with_a_token_joins_only_a_hub_that_accepts_it(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    async with FakeHub(token="theirs") as theirs, FakeHub(token="ours") as ours:
        network(
            monkeypatch,
            [
                AdvertisedHub("open", "ws://127.0.0.1:9/sync"),
                AdvertisedHub("theirs", theirs.url, token_required=True),
                AdvertisedHub("ours", ours.url, token_required=True),
            ],
        )

        url = await resolve_hub(AUTO, ROLE_ROBOT, "jetbot", token="ours", timeout_s=TIMEOUT_S)

    assert url == ours.url
    assert [frame.hello.client_name for frame in ours.frames("hello")] == ["jetbot"]


async def test_auto_without_a_token_joins_only_a_hub_that_needs_none(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    network(
        monkeypatch,
        [
            AdvertisedHub("guarded", "ws://127.0.0.1:9/sync", token_required=True),
            AdvertisedHub("open", "ws://127.0.0.1:10/sync"),
        ],
    )

    assert await resolve_hub(AUTO, ROLE_ROBOT, "jetbot") == "ws://127.0.0.1:10/sync"


async def test_auto_says_why_it_joined_none_of_the_hubs_it_found(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    async with FakeHub(token="theirs") as theirs:
        network(
            monkeypatch,
            [
                AdvertisedHub("open", "ws://127.0.0.1:9/sync"),
                AdvertisedHub("theirs", theirs.url, token_required=True),
            ],
        )

        with pytest.raises(HubNotFoundError) as raised:
            await resolve_hub(AUTO, ROLE_ROBOT, "jetbot", token="ours", timeout_s=1)

    assert "'open' requires no access token, but this client has one" in str(raised.value)
    assert "'theirs' rejects this access token" in str(raised.value)
