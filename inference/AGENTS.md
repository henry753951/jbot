# inference

Remote object detection. `jbot-inference` connects to the hub as a `service`
client, runs YOLO26 on the newest `camera/frame` while `perception/config`
selects the remote backend, and publishes `perception/detections`. Runs on a
laptop or GPU box, never on the robot. Python 3.12, uv. Read the root
`AGENTS.md` and the "Perception pipeline" section of `docs/architecture.md`
first.

**Licence.** Ultralytics YOLO, both the code and the official weights, is
AGPL-3.0. Running it for ourselves is fine. If we distribute this service or
anything that includes it, or let others use a modified version over a
network, the AGPL requires us to offer the complete corresponding source under
the AGPL; the alternative is an Ultralytics Enterprise licence. The Core ML
model in `ios/Resources/Models/` is derived from the same weights, so shipping
the iOS app with it raises the same question. Decide before any release.

## Modules

| Module                              | What                                                                                        |
| ----------------------------------- | ------------------------------------------------------------------------------------------- |
| `src/jbot_inference/detector.py`    | `Detector` protocol, `DetectedObject`, `LoadDetector`, `UnknownModelError`; no dependencies |
| `src/jbot_inference/image.py`       | `decode_frame`: JPEG/HEIC `CameraFrame` to RGB pixels (pure)                                |
| `src/jbot_inference/postprocess.py` | `objects_from_corners`, `to_detections`: model output to the message (pure)                 |
| `src/jbot_inference/yolo.py`        | `YoloDetector` (Ultralytics, NMS-free head, optional ByteTrack), `select_device`            |
| `src/jbot_inference/pipeline.py`    | `DetectionPipeline`: hub wiring, config, rate limit, model switching                        |
| `src/jbot_inference/cli.py`         | `jbot-inference` CLI; the only place that picks the implementation                          |

Only `yolo.py` imports Ultralytics or torch. `pipeline.py` knows detectors only
through the protocol.

## Use what exists

| Need                                       | Use                                                  |
| ------------------------------------------ | ---------------------------------------------------- |
| Talk to the hub                            | `jbot_client.HubClient` from `jbot-sdk` (`../pylib`) |
| Pixels of a camera frame                   | `decode_frame(frame)` in `image.py`                  |
| Build a `Detections` message               | `to_detections(frame, objects, model, inference_ms)` |
| Normalised boxes from corner arrays        | `objects_from_corners(...)` in `postprocess.py`      |
| Pick CUDA / MPS / CPU                      | `select_device("auto")` in `yolo.py`                 |
| The config published when the hub has none | `default_config(model)` in `pipeline.py`             |
| A real hub on a socket in tests            | the `hub_url` fixture in `tests/conftest.py` (`jbot-hub` from `../hub`) |
| Camera frames without a phone              | `just robot-sim-camera --images DIR` (in `robot/`)   |

## Run and test

```bash
just up                                          # hub + this service, prefixed logs
just robot-sim-camera --images ~/Pictures/test   # or --video FILE, --webcam 0
```

Or alone against a running hub: `just inference-dev` (`--model yolo26s`,
`--device cpu`, `--track` ...). `jbot-inference --hub auto --model yolo26n
--device auto`; `--hub auto` (the default) finds the hub over mDNS, a
`ws://HOST:8765/sync` URL skips discovery (`just up` passes localhost).
`--token` (default `$JBOT_HUB_TOKEN`) is the hub's access token; `just up` and
`just inference-dev` pass the one in `hub/var/token`. A refused token ends the
service with the hub's reason.
The first run downloads the official weights to `var/weights/`. `--track`
adds ByteTrack ids (`Detection.track_id`), stable across the frames this
process sees; without it `track_id` is 0. The sim camera logs results per
second, capture-to-result latency and inference time.

`perception/config` fields this service reads: `backend` (runs only for
`REMOTE`), `model` (empty: `--model`; `yolo26n`..`yolo26x`; an unknown name
keeps the current model), `confidence_threshold` (0: 0.4), `max_fps`
(0: unlimited). `frame_max_side` and `frame_quality` are for the camera.

`just inference-check` runs ruff, pyright (strict on `src`) and pytest. The
pipeline tests use a fake detector against the real hub. `tests/test_yolo.py`
runs real YOLO26 on Ultralytics' bundled `bus.jpg` and is skipped unless
`var/weights/yolo26n.pt` exists.

## Add a model or a stage

- **Another detector**: implement `Detector` (a `model` property, blocking
  `detect`) in its own module and pass its loader to `DetectionPipeline` in
  `cli.py`. Keep library types out of its public surface; convert results with
  `objects_from_corners` or build `DetectedObject`s directly.
- **Another stage** (re-identification embeddings, faces): first add its
  message and topic in `contracts/` (it is a new topic, not a field squeezed
  into `Detections`). Then write it as its own pipeline class beside
  `DetectionPipeline`, subscribing to what it needs (`camera/frame`,
  `perception/detections`) and publishing its topic, reusing `decode_frame`.
  Run it from `cli.py` in the same `HubClient` session.

## Core ML export for the phone

`ios/Resources/Models/yolo26n.mlpackage` was exported from the official
`yolo26n.pt` (Ultralytics 8.4.235, coremltools 9.0, torch 2.15). Re-export from
`inference/` with:

```bash
YOLO_AUTOINSTALL=false uvx --python 3.12 --from "ultralytics==8.4.235" \
  --with "coremltools==9.0" --with "numpy<=2.3.5" \
  yolo export model=var/weights/yolo26n.pt format=coreml nms=False imgsz=640
```

It runs in its own tool environment because coremltools breaks with numpy 2.4+
and has no Python 3.14 build. The result lands next to the weights.

What the iOS side can rely on:

- **Input** `image`: 640×640 RGB image (`CVPixelBuffer`); scaling to [0, 1] is
  inside the model. Ultralytics trains with letterboxing (keep aspect, pad);
  Vision's `.scaleFit` letterboxes too. Undo the scale and padding when mapping
  boxes back to the frame.
- **Output**: one `MLMultiArray`, Float32, shape `(1, 1000, 6)`. Its name is
  generated (`var_1439` in this export), so take the model's single output
  rather than a name. Rows are sorted by confidence, highest first; each is
  `[x1, y1, x2, y2, confidence, class_id]` with corners in pixels of the
  640×640 input and `class_id` an integer stored as float. This is the
  end-to-end one-to-one head: box decoding is inside the model and no NMS is
  needed or embedded. Keep rows above the confidence threshold; the rest are
  low-score fill. It does not produce `VNRecognizedObjectObservation`s (that
  would need `nms=True`, which uses the other head plus NMS).
- **Labels**: the 80 COCO classes. The package metadata has them under the
  user-defined key `names`, as a Python dict literal (`{0: 'person', 1:
  'bicycle', ...}`), not JSON; the same list as `YOLO("yolo26n.pt").names`.
- Measured on an M5 Mac with coremltools: 10.6 ms per prediction (all compute
  units), 29.6 ms CPU only. Not measured on an iPhone.
