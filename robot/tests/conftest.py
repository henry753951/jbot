import asyncio
import selectors
import socket
import time
from collections.abc import AsyncGenerator, AsyncIterator, Callable, Coroutine
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any

import pytest
import uvicorn

from jbot.v1.sync_pb2 import ROLE_ROBOT
from jbot_client import HubClient
from jbot_hub.app import Settings, create_app
from jbot_robot.agent import run
from jbot_robot.hardware import SimulatedMotors

EPOCH_NS = 1_800_000_000_000_000_000

type RunVirtual = Callable[[Coroutine[Any, Any, None]], None]


class _VirtualClockLoop(asyncio.SelectorEventLoop):
    """An event loop whose clock jumps to the next timer instead of waiting for it."""

    def __init__(self) -> None:
        self.now = 0.0
        super().__init__(_JumpingSelector(self))

    def time(self) -> float:
        return self.now


# Real time granted to loopback I/O before the clock jumps. A frame just written to a loopback
# socket may not be readable yet; jumping past it would deliver it late in virtual time.
_IN_FLIGHT_S = 0.0005


class _JumpingSelector(selectors.DefaultSelector):
    def __init__(self, loop: _VirtualClockLoop) -> None:
        super().__init__()
        self._loop = loop

    def select(self, timeout: float | None = None) -> list[tuple[selectors.SelectorKey, int]]:
        events = super().select(0 if timeout == 0 else _IN_FLIGHT_S)
        if not events and timeout is not None:
            self._loop.now += timeout
        return events


@pytest.fixture
def run_virtual(monkeypatch: pytest.MonkeyPatch) -> RunVirtual:
    """Run a coroutine on a virtual clock: minutes of timed robot motion take seconds.

    The hub clock (`time.time_ns`) and the clients' clocks (`time.monotonic_ns`) follow the
    virtual clock, so hub timestamps, client timestamps and loop timers agree as they do in
    real time.
    """

    def run(main: Coroutine[Any, Any, None]) -> None:
        loop = _VirtualClockLoop()
        monkeypatch.setattr(time, "time_ns", lambda: EPOCH_NS + round(loop.time() * 1e9))
        monkeypatch.setattr(time, "monotonic_ns", lambda: round(loop.time() * 1e9))
        try:
            loop.run_until_complete(main)
        finally:
            loop.close()

    return run


class HubServer:
    """The real hub on a loopback socket, which tests can stop and start again on its port."""

    def __init__(self, state_dir: Path) -> None:
        self._settings = Settings(state_dir=state_dir, dashboard_dir=state_dir / "missing")
        self._port = 0
        self._server: uvicorn.Server | None = None
        self._serving: asyncio.Task[None] | None = None

    @property
    def url(self) -> str:
        return f"ws://127.0.0.1:{self._port}/sync"

    async def start(self) -> None:
        self._server = uvicorn.Server(
            uvicorn.Config(create_app(self._settings), log_level="warning")
        )
        listener = socket.create_server(("127.0.0.1", self._port))
        # Accepted connections inherit this. With Nagle on, Linux holds a small frame back for up
        # to 40 ms of real time, by when the virtual clock has jumped far past it.
        listener.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self._port = listener.getsockname()[1]
        # Listening before the server starts lets clients connect without waiting for it.
        self._serving = asyncio.create_task(self._server.serve(sockets=[listener]))

    async def stop(self) -> None:
        """Go away like a hub that crashed or lost the network: every connection drops."""
        assert self._server is not None
        assert self._serving is not None
        self._server.should_exit = True
        await self._serving


@pytest.fixture
async def hub_server(tmp_path: Path) -> AsyncGenerator[HubServer]:
    server = HubServer(tmp_path / "state")
    await server.start()
    yield server
    await server.stop()


@pytest.fixture
async def hub_url(hub_server: HubServer) -> str:
    return hub_server.url


class StubbornMotors(SimulatedMotors):
    """Motors whose first `refusals` stops fail as an I2C error does, leaving them running."""

    def __init__(self, refusals: int) -> None:
        super().__init__()
        self.refusals = refusals

    def stop(self) -> None:
        if self.refusals:
            self.refusals -= 1
            raise OSError(121, "Remote I/O error")
        super().stop()


@asynccontextmanager
async def robot_agent(url: str, motors: SimulatedMotors) -> AsyncIterator[HubClient]:
    """The robot agent as `jbot-robot --sim` runs it, connected to the hub at `url`."""
    async with HubClient(url, ROLE_ROBOT, "jetbot") as client:
        running = asyncio.create_task(run(client, motors))
        try:
            yield client
        finally:
            running.cancel()
            await asyncio.gather(running, return_exceptions=True)
