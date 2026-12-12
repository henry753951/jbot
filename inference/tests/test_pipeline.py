"""The pipeline against the real hub, with a fake detector standing in for the model."""

import asyncio
import itertools
import threading
from collections.abc import AsyncGenerator, AsyncIterator
from contextlib import asynccontextmanager
from dataclasses import dataclass

import pytest

from jbot import topics
from jbot.v1.perception_pb2 import (
    IMAGE_ENCODING_JPEG,
    INFERENCE_BACKEND_OFF,
    INFERENCE_BACKEND_REMOTE,
    CameraFrame,
    Detections,
    PerceptionConfig,
)
from jbot.v1.sync_pb2 import ROLE_DASHBOARD, ROLE_PHONE, ROLE_SERVICE
from jbot_client import HubClient
from jbot_inference.detector import DetectedObject, RgbImage, UnknownModelError
from jbot_inference.pipeline import DetectionPipeline, default_config

from .conftest import encode

TIMEOUT_S = 10
PERSON = DetectedObject(
    class_id=0, label="person", confidence=0.9, x=0.1, y=0.2, width=0.3, height=0.4
)


class FakeDetector:
    def __init__(self, model: str, gate: threading.Event) -> None:
        self._model = model
        self._gate = gate
        self.entered = threading.Event()
        self.calls: list[tuple[int, float]] = []
        """(image width, min_confidence) per call."""
        self._called = threading.Condition()

    @property
    def model(self) -> str:
        return self._model

    def detect(self, image: RgbImage, min_confidence: float) -> list[DetectedObject]:
        self.entered.set()
        self._gate.wait(TIMEOUT_S)
        with self._called:
            self.calls.append((image.shape[1], min_confidence))
            self._called.notify_all()
        return [PERSON]

    async def wait_calls(self, count: int) -> None:
        def wait() -> None:
            with self._called:
                assert self._called.wait_for(lambda: len(self.calls) >= count, TIMEOUT_S)

        await asyncio.to_thread(wait)


class Models:
    """The loader handed to the pipeline: serves "fake-a" and "fake-b"."""

    def __init__(self) -> None:
        self.loaded: list[FakeDetector] = []
        self.gate = threading.Event()
        self.gate.set()
        self._changed = asyncio.Event()
        self._loop = asyncio.get_running_loop()

    def __call__(self, model: str) -> FakeDetector:
        if model not in ("fake-a", "fake-b"):
            raise UnknownModelError(model)
        detector = FakeDetector(model, self.gate)
        self.loaded.append(detector)
        self._loop.call_soon_threadsafe(self._changed.set)
        return detector

    async def wait_loaded(self, model: str) -> FakeDetector:
        while not self.loaded or self.loaded[-1].model != model:
            self._changed.clear()
            await self._changed.wait()
        return self.loaded[-1]


@dataclass
class Rig:
    phone: HubClient
    dashboard: HubClient
    service: HubClient
    models: Models

    def start(self) -> asyncio.Task[None]:
        return asyncio.create_task(DetectionPipeline(self.service, self.models, "fake-a").run())

    async def configure(self, **fields: object) -> None:
        config = PerceptionConfig(backend=INFERENCE_BACKEND_REMOTE, model="fake-a")
        for name, value in fields.items():
            setattr(config, name, value)
        await self.dashboard.publish(topics.PERCEPTION_CONFIG, config)
        await self.dashboard.retained(topics.PERCEPTION_CONFIG)

    async def publish_frame(self, frame_id: int, width: int = 32) -> None:
        frame = CameraFrame(
            frame_id=frame_id,
            captured_at_unix_ns=1_000 + frame_id,
            width=width,
            height=16,
            encoding=IMAGE_ENCODING_JPEG,
            data=encode(width, 16),
        )
        await self.phone.publish(topics.CAMERA_FRAME, frame)

    async def stream_frames(self) -> None:
        """Publish a frame every 10 ms until cancelled; camera frames are not retained."""
        for frame_id in itertools.count(1):
            await self.publish_frame(frame_id)
            await asyncio.sleep(0.01)


@pytest.fixture
async def rig(hub_url: str) -> AsyncGenerator[Rig]:
    async with (
        HubClient(hub_url, ROLE_PHONE, "camera") as phone,
        HubClient(hub_url, ROLE_DASHBOARD, "dashboard") as dashboard,
        HubClient(hub_url, ROLE_SERVICE, "inference") as service,
    ):
        async with asyncio.timeout(TIMEOUT_S):
            for client in (phone, dashboard, service):
                await client.wait_connected()
        yield Rig(phone, dashboard, service, Models())


@asynccontextmanager
async def running(*tasks: asyncio.Task[None]) -> AsyncIterator[None]:
    """Bound the test body by TIMEOUT_S, then cancel `tasks`."""
    try:
        async with asyncio.timeout(TIMEOUT_S):
            yield
    finally:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)


async def test_a_frame_comes_back_as_detections_from_the_remote_backend(rig: Rig) -> None:
    detections = rig.dashboard.subscribe(topics.PERCEPTION_DETECTIONS)
    pipeline = rig.start()
    streaming = asyncio.create_task(rig.stream_frames())

    async with running(pipeline, streaming):
        result: Detections = await anext(detections)

    assert result.captured_at_unix_ns == 1_000 + result.frame_id
    assert (result.model, result.backend) == ("fake-a", INFERENCE_BACKEND_REMOTE)
    assert result.inference_ms >= 0
    [person] = result.detections
    assert (person.label, person.class_id) == ("person", 0)
    assert (person.box.x, person.box.width) == pytest.approx((0.1, 0.3))
    assert await rig.dashboard.retained(topics.PERCEPTION_CONFIG) == default_config("fake-a")


async def test_with_another_backend_selected_nothing_runs_until_remote_is(rig: Rig) -> None:
    await rig.configure(backend=INFERENCE_BACKEND_OFF)
    detections = rig.dashboard.subscribe(topics.PERCEPTION_DETECTIONS)
    pipeline = rig.start()
    streaming = asyncio.create_task(rig.stream_frames())

    async with running(pipeline, streaming):
        with pytest.raises(TimeoutError):
            async with asyncio.timeout(0.5):
                await anext(detections)
        assert rig.models.loaded == []
        retained = await rig.dashboard.retained(topics.PERCEPTION_CONFIG)
        assert retained is not None
        assert retained.backend == INFERENCE_BACKEND_OFF

        await rig.configure(backend=INFERENCE_BACKEND_REMOTE)
        assert (await anext(detections)).model == "fake-a"


async def test_frames_arriving_during_a_slow_inference_are_dropped_not_queued(rig: Rig) -> None:
    await rig.configure(max_fps=0)
    pipeline = rig.start()

    async with running(pipeline):
        detector = await rig.models.wait_loaded("fake-a")
        rig.models.gate.clear()
        # Frame widths identify the frames the detector saw.
        await rig.publish_frame(1, width=101)
        await asyncio.to_thread(detector.entered.wait, TIMEOUT_S)
        for frame_id in range(2, 31):
            await rig.publish_frame(frame_id, width=100 + frame_id)
        # Round trips on both sockets: the hub has forwarded every frame and the service read it.
        await rig.phone.retained(topics.PERCEPTION_CONFIG)
        await rig.service.retained(topics.PERCEPTION_CONFIG)
        rig.models.gate.set()
        await detector.wait_calls(2)
        await asyncio.sleep(0.1)

    assert [width for width, _ in detector.calls] == [101, 130]


async def test_model_and_threshold_changes_apply_and_unknown_models_are_refused(
    rig: Rig,
) -> None:
    detections = rig.dashboard.subscribe(topics.PERCEPTION_DETECTIONS)
    pipeline = rig.start()
    streaming = asyncio.create_task(rig.stream_frames())

    async with running(pipeline, streaming):
        first = await rig.models.wait_loaded("fake-a")
        await rig.configure(model="fake-b", confidence_threshold=0.8, max_fps=0)
        second = await rig.models.wait_loaded("fake-b")
        while (await anext(detections)).model != "fake-b":
            pass
        await rig.configure(model="no-such-model", confidence_threshold=0.6, max_fps=0)
        calls_before = len(second.calls)
        while len(second.calls) < calls_before + 3:
            assert (await anext(detections)).model == "fake-b"

    assert all(threshold == pytest.approx(0.4) for _, threshold in first.calls)
    assert pytest.approx(0.8) in [threshold for _, threshold in second.calls]
    assert second.calls[-1][1] == pytest.approx(0.6)
    assert [detector.model for detector in rig.models.loaded] == ["fake-a", "fake-b"]


async def test_a_retained_config_is_kept_and_its_model_loaded(rig: Rig) -> None:
    await rig.configure(model="fake-b", confidence_threshold=0.5)
    pipeline = rig.start()

    async with running(pipeline):
        await rig.models.wait_loaded("fake-b")

    retained = await rig.dashboard.retained(topics.PERCEPTION_CONFIG)
    assert retained is not None
    assert (retained.model, retained.confidence_threshold) == ("fake-b", pytest.approx(0.5))
    assert [detector.model for detector in rig.models.loaded] == ["fake-b"]
