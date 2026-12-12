import asyncio
import socket
from collections.abc import AsyncGenerator
from pathlib import Path

import pytest
import uvicorn

from jbot_hub.app import Settings, create_app


@pytest.fixture
async def hub_url(tmp_path: Path) -> AsyncGenerator[str]:
    """`/sync` URL of a hub served over real sockets, WebSocket only."""
    settings = Settings(state_dir=tmp_path / "state", dashboard_dir=tmp_path / "missing")
    server = uvicorn.Server(uvicorn.Config(create_app(settings), log_level="warning"))
    # Listening before the server starts lets clients connect without waiting for it.
    listener = socket.create_server(("127.0.0.1", 0))
    serving = asyncio.create_task(server.serve(sockets=[listener]))
    yield f"ws://127.0.0.1:{listener.getsockname()[1]}/sync"
    server.should_exit = True
    await serving
