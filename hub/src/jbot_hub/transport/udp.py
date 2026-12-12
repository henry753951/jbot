import asyncio
import logging

from jbot_hub.sync import DatagramChannel, Hub

log = logging.getLogger(__name__)

type _Address = tuple[object, ...]


async def open_datagram_endpoint(hub: Hub, host: str, port: int) -> asyncio.DatagramTransport:
    """Bind the UDP stream channel: one `jbot.v1.Frame` per datagram.

    `port` 0 binds an ephemeral port; Welcome announces whichever port was bound.
    Close the returned transport to stop it.
    """
    transport, _ = await asyncio.get_running_loop().create_datagram_endpoint(
        lambda: _HubDatagramProtocol(hub), local_addr=(host, port)
    )
    return transport


class _HubDatagramProtocol(asyncio.DatagramProtocol):
    def __init__(self, hub: Hub) -> None:
        self._hub = hub
        self._channel: DatagramChannel[_Address] | None = None

    def connection_made(self, transport: asyncio.BaseTransport) -> None:
        assert isinstance(transport, asyncio.DatagramTransport)
        port: int = transport.get_extra_info("sockname")[1]
        self._channel = self._hub.open_datagrams(port, transport.sendto)
        log.info("UDP stream channel on port %d", port)

    def datagram_received(self, data: bytes, addr: _Address) -> None:
        if self._channel is not None:
            self._channel.receive(data, addr)

    def error_received(self, exc: Exception) -> None:
        # ICMP errors from a client that went away; its binding expires on its own.
        log.debug("UDP send failed: %s", exc)

    def connection_lost(self, exc: Exception | None) -> None:
        if self._channel is not None:
            self._channel.close()
            self._channel = None
