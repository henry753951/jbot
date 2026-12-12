import time


def hub_now_ns() -> int:
    """Current time in the hub time base: Unix epoch ns on the clock of the hub's machine.

    Every timestamp the hub hands out or compares against (`sent_at_unix_ns`,
    `TimeSync.hub_unix_ns`, `start_at_unix_ns`, `captured_at_unix_ns`) is in this base.
    """
    return time.time_ns()
