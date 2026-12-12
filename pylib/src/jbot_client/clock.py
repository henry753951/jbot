import time
from collections import deque
from typing import Final

from jbot.v1.sync_pb2 import TimeSync

# Exchanges kept for the estimate. The one with the shortest round trip wins: its midpoint is
# the least distorted by queueing on either side.
_SAMPLES: Final = 8


class HubClock:
    """This process's view of the hub time base (Unix epoch ns on the robot's clock).

    Estimated from TimeSync exchanges against the local monotonic clock, so a wall-clock jump on
    this machine does not move it. Before the first exchange it falls back to the local wall
    clock.
    """

    def __init__(self) -> None:
        self._offset_ns = time.time_ns() - time.monotonic_ns()
        self._samples: deque[tuple[int, int]] = deque(maxlen=_SAMPLES)

    @property
    def synced(self) -> bool:
        return bool(self._samples)

    @property
    def round_trip_ns(self) -> int | None:
        """The shortest round trip among the kept exchanges; the estimate is off by at most half."""
        return min(self._samples)[0] if self._samples else None

    def now_ns(self) -> int:
        return time.monotonic_ns() + self._offset_ns

    def forget(self) -> None:
        """Drop past exchanges, e.g. after reconnecting to a hub that may run on another host.

        The current estimate stays in use until the next `update`.
        """
        self._samples.clear()

    def request(self) -> TimeSync:
        round_trip_ns = self.round_trip_ns or 0
        return TimeSync(client_sent_ns=time.monotonic_ns(), round_trip_us=round_trip_ns // 1000)

    def update(self, reply: TimeSync) -> None:
        """Fold in the hub's answer to a `request()` made by this clock."""
        received_ns = time.monotonic_ns()
        round_trip_ns = received_ns - reply.client_sent_ns
        midpoint_ns = (reply.client_sent_ns + received_ns) // 2
        self._samples.append((round_trip_ns, reply.hub_unix_ns - midpoint_ns))
        self._offset_ns = min(self._samples)[1]
