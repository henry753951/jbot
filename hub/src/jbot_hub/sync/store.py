import os
from pathlib import Path


class StateStore:
    """Payloads of `persist: true` state topics, one file per topic under a directory."""

    def __init__(self, directory: Path) -> None:
        self._directory = directory

    def load(self, topic_name: str) -> bytes | None:
        try:
            return self._path(topic_name).read_bytes()
        except FileNotFoundError:
            return None

    def save(self, topic_name: str, payload: bytes) -> None:
        path = self._path(topic_name)
        path.parent.mkdir(parents=True, exist_ok=True)
        staging = path.with_suffix(".tmp")
        with staging.open("wb") as file:
            file.write(payload)
            # Without it a power cut soon after the rename can leave an empty file in its
            # place: the rename may reach the disk before the data does.
            os.fsync(file.fileno())
        # A rename is atomic, so a power cut mid-write never leaves a truncated file.
        staging.replace(path)

    def _path(self, topic_name: str) -> Path:
        return self._directory / f"{topic_name}.pb"
