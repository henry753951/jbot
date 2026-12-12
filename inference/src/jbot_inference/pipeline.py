import asyncio
import logging
import statistics
import time
from typing import Final

from jbot import topics
from jbot.v1.perception_pb2 import (
    INFERENCE_BACKEND_REMOTE,
    CameraFrame,
    Detections,
    PerceptionConfig,
)
from jbot_client import HubClient
from jbot_inference.detector import Detector, LoadDetector, UnknownModelError
from jbot_inference.image import ImageDecodeError, decode_frame
from jbot_inference.postprocess import to_detections

log = logging.getLogger(__name__)

DEFAULT_CONFIDENCE: Final = 0.4
_STATS_PERIOD_S: Final = 10.0


def default_config(model: str) -> PerceptionConfig:
    """What the service publishes when the hub has no `perception/config` yet."""
    return PerceptionConfig(
        backend=INFERENCE_BACKEND_REMOTE,
        model=model,
        confidence_threshold=DEFAULT_CONFIDENCE,
        max_fps=10,
        frame_max_side=640,
        frame_quality=0.7,
    )


class DetectionPipeline:
    """Detects objects in the newest `camera/frame` while `perception/config` selects the remote
    backend, and publishes them on `perception/detections`.

    Config: `model` (empty: the default model) is loaded when it changes, and the old one keeps
    serving until it is ready; `confidence_threshold` (zero: DEFAULT_CONFIDENCE) and `max_fps`
    (zero: no limit) apply from the next frame.

    Detection runs on a worker thread, one frame at a time. Frames that arrive meanwhile replace
    each other, so a result is never more than one inference behind the camera.
    """

    def __init__(self, hub: HubClient, load: LoadDetector, default_model: str) -> None:
        self._hub = hub
        self._load = load
        self._default_model = default_model
        self._config = PerceptionConfig()
        self._detector: Detector | None = None

    async def run(self) -> None:
        """Serve until cancelled, publishing a default config first if the hub has none."""
        if await self._hub.retained(topics.PERCEPTION_CONFIG) is None:
            log.info("no perception/config on the hub; publishing the default")
            await self._hub.publish(topics.PERCEPTION_CONFIG, default_config(self._default_model))
        async with asyncio.TaskGroup() as tasks:
            tasks.create_task(self._follow_config())
            tasks.create_task(self._detect_frames())

    async def _follow_config(self) -> None:
        async for config in self._hub.subscribe(topics.PERCEPTION_CONFIG):
            self._config = config
            model = config.model or self._default_model
            loaded = self._detector is not None and self._detector.model == model
            if config.backend != INFERENCE_BACKEND_REMOTE or loaded:
                continue
            log.info("loading %s", model)
            try:
                self._detector = await asyncio.to_thread(self._load, model)
            except (UnknownModelError, OSError) as error:
                log.error("keeping %s: cannot load %s: %s", self._model_name(), model, error)
                continue
            log.info("detecting with %s", model)

    async def _detect_frames(self) -> None:
        loop = asyncio.get_running_loop()
        stats = _Stats(loop.time())
        async for frame in self._hub.subscribe(topics.CAMERA_FRAME):
            config, detector = self._config, self._detector
            if config.backend != INFERENCE_BACKEND_REMOTE or detector is None:
                continue
            started_at = loop.time()
            threshold = config.confidence_threshold or DEFAULT_CONFIDENCE
            try:
                detections = await asyncio.to_thread(_detect, detector, frame, threshold)
            except ImageDecodeError as error:
                log.warning("skipping a frame: %s", error)
                continue
            await self._hub.publish(topics.PERCEPTION_DETECTIONS, detections)
            stats.add(frame.frame_id, detections.inference_ms)
            if loop.time() - stats.since >= _STATS_PERIOD_S:
                stats.log(loop.time())
            if config.max_fps:
                await asyncio.sleep(started_at + 1 / config.max_fps - loop.time())

    def _model_name(self) -> str:
        return "no model" if self._detector is None else self._detector.model


def _detect(detector: Detector, frame: CameraFrame, min_confidence: float) -> Detections:
    image = decode_frame(frame)
    started_ns = time.perf_counter_ns()
    objects = detector.detect(image, min_confidence)
    inference_ms = (time.perf_counter_ns() - started_ns) / 1e6
    return to_detections(frame, objects, detector.model, inference_ms)


class _Stats:
    """Throughput of the detection loop, logged periodically."""

    def __init__(self, now: float) -> None:
        self.since = now
        self._inference_ms: list[float] = []
        self._skipped = 0
        self._last_frame_id: int | None = None

    def add(self, frame_id: int, inference_ms: float) -> None:
        if self._last_frame_id is not None and frame_id > self._last_frame_id:
            self._skipped += frame_id - self._last_frame_id - 1
        self._last_frame_id = frame_id
        self._inference_ms.append(inference_ms)

    def log(self, now: float) -> None:
        log.info(
            "%d frames in %.0f s (%d skipped while busy or rate limited), inference median %.1f ms",
            len(self._inference_ms),
            now - self.since,
            self._skipped,
            statistics.median(self._inference_ms),
        )
        self.since = now
        self._inference_ms.clear()
        self._skipped = 0
