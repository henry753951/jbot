import asyncio
import socket
from collections.abc import AsyncGenerator
from io import BytesIO
from pathlib import Path

import pytest
import uvicorn
from PIL import Image

from jbot_hub.app import Settings, create_app


@pytest.fixture
async def hub_url(tmp_path: Path) -> AsyncGenerator[str]:
    """`/sync` URL of the real hub served in-process over real sockets."""
    settings = Settings(state_dir=tmp_path / "state", dashboard_dir=tmp_path / "missing")
    server = uvicorn.Server(uvicorn.Config(create_app(settings), log_level="warning"))
    listener = socket.create_server(("127.0.0.1", 0))
    serving = asyncio.create_task(server.serve(sockets=[listener]))
    yield f"ws://127.0.0.1:{listener.getsockname()[1]}/sync"
    server.should_exit = True
    await serving


def encode(width: int, height: int, image_format: str = "JPEG") -> bytes:
    """A reddish image of that size."""
    buffer = BytesIO()
    Image.new("RGB", (width, height), (200, 30, 10)).save(buffer, format=image_format)
    return buffer.getvalue()
