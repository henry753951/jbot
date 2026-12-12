import asyncio

from google.protobuf.message import Message

from jbot.topics import Topic
from jbot_client import HubClient


class LatestPublisher[M: Message]:
    """Publishes the newest message handed to `put` from a task of its own, so synchronous code
    (timer callbacks, context managers) can publish without awaiting the hub.

    A message superseded before it went out is skipped, never queued. Run `run` for as long as
    messages should go out.
    """

    def __init__(self, hub: HubClient, topic: Topic[M]) -> None:
        self._hub = hub
        self._topic = topic
        self._latest: M | None = None
        self._pending = asyncio.Event()

    @property
    def latest(self) -> M | None:
        return self._latest

    def put(self, message: M) -> None:
        self._latest = message
        self._pending.set()

    def republish(self) -> None:
        """Send the latest message again, e.g. to a hub that restarted and lost it."""
        if self._latest is not None:
            self._pending.set()

    async def run(self) -> None:
        while True:
            await self._pending.wait()
            self._pending.clear()
            if self._latest is not None:
                await self._hub.publish(self._topic, self._latest)
