# iOS spatial, imaging and optics APIs for the phone app

Status: research note, December 2026. Target device: iPhone 16 Pro (A18 Pro, LiDAR) on iOS 27.
App deployment target: iOS 26, so anything marked iOS 27 needs `if #available(iOS 27, *)` and a fallback.

Source of truth: the iOS 27.2 SDK shipped with Xcode 27.2 (27B52),
`/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS27.2.sdk`.
Every availability annotation below was read from a header (`API_AVAILABLE(ios(..))`) or a
`.swiftinterface` (`@available(iOS ..)`) in that SDK. Behaviour not stated in the SDK comes from
the web sources cited inline. Anything else is marked **unconfirmed**.

Notation: `[iOS N]` = availability annotation read in the SDK. File names are relative to
`System/Library/Frameworks/` unless stated.

---

## 1. Summary

| # | Capability | Symbol(s) | Min iOS | Device requirement |
|---|---|---|---|---|
| 1 | LiDAR world tracking with scene mesh + classification | `ARWorldTrackingConfiguration.sceneReconstruction = .meshWithClassification` | 13.4 | LiDAR (check `supportsSceneReconstruction(_:)`) |
| 2 | Per-frame LiDAR depth and confidence | `frameSemantics` `.sceneDepth`, `.smoothedSceneDepth`; `ARFrame.sceneDepth` | 14.0 | LiDAR |
| 3 | Room layout (walls, doors, openings, objects) on our own `ARSession` | `RoomCaptureSession(arSession:)`, `stop(pauseARSession:)`, `CapturedRoom` (Codable, USDZ export) | 17.0 | LiDAR |
| 4 | Map persistence and relocalization | `ARSession.getCurrentWorldMap`, `ARWorldMap` (NSSecureCoding), `initialWorldMap`, `ARFrame.worldMappingStatus` | 12.0 | any ARKit device |
| 5 | Camera tuning while tracking | `ARConfiguration.configurableCaptureDeviceForPrimaryCamera` (`AVCaptureDevice`) | 16.0 | any; `nil` if no ultra-wide (header) |
| 6 | 4K / HDR / high-res stills inside ARKit | `recommendedVideoFormatFor4KResolution`, `videoHDRAllowed`, `captureHighResolutionFrame(using:completion:)` + `ARVideoFormat.defaultPhotoSettings` | 16.0 / **26.0** | non-binned format |
| 7 | Orientation-correct display for all four orientations | `ARSession.viewRotationAngle`, `ARSessionObserver.session(_:didChangeViewRotationAngle:)`, `ARFrame.displayTransform(viewRotationAngle:viewportSize:)` | **27.0** | any |
| 8 | Full manual camera control (lens, zoom, focus, exposure, WB, format) when tracking is not needed | `AVCaptureSession`, `AVCaptureDevice` (+ iOS 26 `focusRectOfInterest`, `exposureRectOfInterest`, WB temperature/tint lock; iOS 27 exposure priority `AVCaptureDevice.autoISO` / `.autoExposureDuration`) | 26.0 / **27.0** | per format |
| 9 | Modern Swift Vision on raw frames | `ImageRequestHandler`, `CoreMLRequest`, `TrackObjectRequest`, `DetectLensSmudgeRequest` **[iOS 26]**, `GenerateIterativeSegmentationRequest` **[iOS 27]** | 18.0+ | any |
| 10 | On-device inference on the Neural Engine | `MLModelConfiguration.computeUnits = .cpuAndNeuralEngine`, async `prediction(from:)`, `MLComputePlan`, `MLState`, `MLTensor` | 16.0 / 17.0 / 17.4 / 18.0 | A18 Pro ANE (16 cores, unconfirmed) |
| 11 | Path planning on the scanned room | RealityKit `NavigationMeshResource`, `NavigationController.computePath(from:to:)` | **27.0** | any |
| 12 | Low-latency video encode for a remote inference server | VideoToolbox `kVTVideoEncoderSpecification_EnableLowLatencyRateControl` [iOS 14.5], `kVTCompressionPropertyKey_RealTime` [iOS 8] | 14.5 | hardware encoder |

Not available on iOS (checked): visionOS-style `WorldTrackingProvider`, `queryDeviceAnchor(atTimestamp:)`
(predicted poses), `RoomTrackingProvider`, `WorldAnchor`. A grep of every `.swiftinterface`
and header in the iOS SDK finds none of them. `SpatialTrackingSession` exists on iOS 18 but only
wraps an `ARSession` for RealityKit anchoring.

RoomPlan has **no iOS 26 or iOS 27 changes**: its `.swiftinterface` carries only `iOS 16.0`
and `iOS 17.0` annotations.

---

## 2. Spatial mapping and relocalization

### 2.1 Options

| Option | What you get | Persistence | Relocalization | Notes |
|---|---|---|---|---|
| RoomPlan `CapturedRoom` | Parametric walls, doors, windows, openings, floors, objects (`Object.Category`, attributes), `sections`, `story`, each with `transform` + `dimensions` | `Codable` (JSON); `export(to:exportOptions:)` → USDZ (`.parametric`, `.mesh`, `.model`) | None of its own; coordinates are in the `ARSession` world frame | Best minimap / dashboard layout. Merge rooms with `StructureBuilder` |
| Scene reconstruction mesh | `ARMeshAnchor` triangles (`ARMeshGeometry`) with per-face classification | Not saved by ARKit; serialise yourself | n/a | Best obstacle geometry, including furniture RoomPlan simplifies to boxes |
| `ARWorldMap` | Feature points (`rawFeaturePoints`), `center`, `extent`, non-trackable anchors | `NSKeyedArchiver` (`NSSecureCoding`) | `initialWorldMap`: session starts `.limited(.relocalizing)` until matched | The only relocalization primitive on iOS |
| `ARReferenceObject` / `trackingObjects` **[iOS 27]** | 6-DoF pose of a trained object at full frame rate | `.referenceobject` files (Create ML) | Object relocalizes, not the world | Candidate for docking station tracking |
| `ARCollaborationData` | Map sharing between live peers | n/a | Peer-to-peer | Not useful for single phone |

### 2.2 What coexists in one session

On one `ARSession` running `ARWorldTrackingConfiguration` on a LiDAR device, all of these are
compatible (they are independent properties of the same configuration):

- `sceneReconstruction = .meshWithClassification`
- `frameSemantics = [.sceneDepth, .smoothedSceneDepth]` (check `supportsFrameSemantics(_:)`)
- `planeDetection = [.horizontal, .vertical]`
- `initialWorldMap = savedMap`
- `environmentTexturing` (not needed; costs GPU)
- a non-default `videoFormat` (4K or high-res-capable), `videoHDRAllowed`
- RoomPlan via `RoomCaptureSession(arSession:)` **[iOS 17]**: WWDC23 states the session "honors"
  the custom `ARWorldTrackingConfiguration` ([WWDC23 10192](https://developer.apple.com/videos/play/wwdc2023/10192/)).
  Whether RoomPlan overrides `frameSemantics` or `videoFormat` while capturing is **unconfirmed**.
- `detectionObjects` and `trackingObjects` cannot mix `.arobject` and `.referenceobject` in one
  session (ARConfiguration.h comment).

ARGeoTracking is outdoor-only and irrelevant here.

### 2.3 Persistence formats (recommended layout per room)

```
rooms/<room-id>/
  worldmap.arexperience   NSKeyedArchiver(ARWorldMap)            relocalization
  room.json               JSONEncoder(CapturedRoom)              layout, minimap
  room.usdz               CapturedRoom.export(to:exportOptions:) dashboard three.js (optional)
  obstacles.bin           own format from ARMeshAnchor geometry   obstacle grid / navmesh input
```

`ARAnchor.h`: `getCurrentWorldMap` "automatically includes only non-trackable anchors". Whether
`ARMeshAnchor`s end up in the map is **unconfirmed**; plan to persist mesh geometry ourselves.

### 2.4 Relocalization behaviour and tuning

From `ARFrame.h` / `ARConfiguration.h`:

- Save only when `ARFrame.worldMappingStatus == .mapped` (highest reliability) or at least
  `.extending`. `.limited` maps "unlikely to be useful".
- With `initialWorldMap`, the session sits in `.limited(.relocalizing)` "indefinitely" if the
  device is not near where the map was recorded. There is no timeout or progress API.
- After an interruption, `sessionShouldAttemptRelocalization(_:)` returning `true` lets ARKit
  re-match its in-memory map.

Practical tuning (engineering judgement, verify on device):

- Scan the room from the robot's eye height as well as standing height. The phone on the robot
  sees the room from ~10–20 cm off the floor, and a map built only from 1.5 m may not match.
- Re-enter at a known pose (dock) to make relocalization fast. Rotate in place slowly to
  present more of the map.
- Run with `options: [.resetTracking, .removeExistingAnchors]` when loading a map.
- Light: WWDC23 recommends at least 50 lux for RoomPlan.
- Gate driving on `camera.trackingState == .normal` and publish tracking state with the pose
  (already in `docs/architecture.md`).

### 2.5 Recommended pipeline

1. **Scan.** Create one `ARSession`. Run `ARWorldTrackingConfiguration` with
   `.meshWithClassification`, `.sceneDepth`, and plane detection. Wrap it in
   `RoomCaptureSession(arSession:)` and run `RoomCaptureSession.Configuration()`.
2. **End scan.** Call `stop(pauseARSession: false)` so tracking continues. Build the `CapturedRoom`
   with `RoomBuilder(options: [.beautifyObjects]).capturedRoom(from:)` from the
   `CapturedRoomData` delivered in `captureSession(_:didEndWith:error:)`. Keep walking until
   `worldMappingStatus == .mapped`, then `getCurrentWorldMap`. Snapshot `ARMeshAnchor`s.
3. **Save.** Write the files from 2.3 atomically as one unit, so the layout and world map always
   share a coordinate frame.
4. **Relocalize.** On re-entry, decode the `ARWorldMap` and set `initialWorldMap`. Run without
   RoomPlan. Show `TrackingState` until `.normal`. The `CapturedRoom` and mesh are then valid in
   the live world frame with no transform.
5. **Pose stream.** In `session(_:didUpdate frame:)` on a dedicated `ARSession.delegateQueue`,
   read `frame.camera.transform` and `frame.timestamp`, then publish `spatial/phone_pose` at
   camera rate (60 Hz on 60 fps formats). Do not retain `ARFrame`. Copy what you need: WWDC22
   warns retained frames cause dropped frames and limited tracking
   ([WWDC22 10126](https://developer.apple.com/videos/play/wwdc2022/10126/)).

The DTS guidance for "take a non-AR photo then resume" matches this pipeline
([forum 860558](https://developer.apple.com/forums/thread/860558)): save the map in
`getCurrentWorldMap`'s handler, then `pause()`, then resume with it as `initialWorldMap`.

### 2.6 Pose rate, latency, timestamps

- Rate equals `ARConfiguration.VideoFormat.framesPerSecond` (60 or 30). There is no faster
  ARKit pose. 4K formats run at 30 fps (WWDC22), which halves pose rate. Keep tracking on a
  60 fps format.
- `ARFrame.timestamp` is `NSTimeInterval` "time at which the frame was captured". It is
  documented elsewhere as host uptime, the same base as `CMLogItem.timestamp` and
  `ProcessInfo.systemUptime` (**unconfirmed** in this SDK's headers). Convert to hub clock
  with the existing `HubClock` and send the capture time, not the send time.
- No predicted-pose API exists on iOS. To cut perceived latency, either:
  - extrapolate on the robot from the last two poses (simple, the robot already has `seq`), or
  - fuse `CMDeviceMotion` (`CMMotionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to:)`,
    up to 100 Hz in common practice, **unconfirmed** max on A18 Pro) to propagate rotation between
    ARKit frames. Translation from double-integrated IMU drifts in tens of milliseconds; do not do it.
- iOS 27 CoreMotion additions: `CMDeviceMotion.headingAccuracy` [iOS 27],
  `CMMotionManager.deviceMotionBody` (`id<CMBodyIdentifiable>`, `UIView` conforms) [iOS 27],
  `CMMotionManager.authorizationStatus` [iOS 27.2], `CMRecordedDeviceMotion` [iOS 27]. None of
  them change the pose path. The 27.2 `authorizationStatus` suggests device motion may now be
  permission-gated; include `NSMotionUsageDescription` (**unconfirmed** whether it prompts).
- Measure end-to-end latency once: show a hub-clock timestamp on a screen in view of the
  camera, and compare with the pose message's capture time.

---

## 3. Camera and optics control

### 3.1 ARKit camera vs raw `AVCaptureSession`

ARKit owns a private `AVCaptureSession`. World tracking uses the back wide (1x) camera. The
`ARVideoFormat` doc example selects ultra-wide only for face tracking. A second
`AVCaptureSession` on the back camera interrupts one of the two. Apple staff state this is "not
supported", and that ultra-wide capture during an AR session on iPhone 16 Pro has "no supported
way" ([forum 697994](https://developer.apple.com/forums/thread/697994),
[forum 769604](https://developer.apple.com/forums/thread/769604)). `AVCaptureMultiCamSession`
cannot attach to ARKit's session. So: **one owner of the back cameras at a time.**

### 3.2 Capability matrix

| Control | Under ARKit (world tracking) | Under `AVCaptureSession` |
|---|---|---|
| Lens selection | Wide only (formats list `captureDeviceType`); no tele / ultra-wide | Any: `.builtInWideAngleCamera`, `.builtInUltraWideCamera`, `.builtInTelephotoCamera`, virtual `.builtInTripleCamera`, `.builtInLiDARDepthCamera`. iOS 27: `setPrimaryConstituentDeviceSwitchingBehaviorLocked(with:)` pins a virtual device to one lens |
| Zoom | Not offered. Changing `videoZoomFactor` on the configurable device would break intrinsics (**unconfirmed**, do not) | `videoZoomFactor`, `ramp(toVideoZoomFactor:withRate:)`, `virtualDeviceSwitchOverVideoZoomFactors`; `nominalFocalLengthIn35mmFilm` [iOS 26] for lens labels |
| Focus mode / lens position | `ARWorldTrackingConfiguration.isAutoFocusEnabled`; via configurable device: `setFocusModeLocked(lensPosition:)` (WWDC22 lists "focus events") | All modes, `lensPosition`, `minimumFocusDistance`; `focusRectOfInterest` [iOS 26]; continuous AF subject tracking `isContinuousAutoFocusTrackingEnabled` [iOS 27] |
| Exposure mode / ISO / duration / bias | Via configurable device: custom duration+ISO, `setExposureTargetBias` (WWDC22: "exposure") | All; `exposureRectOfInterest` [iOS 26]; priority modes `AVCaptureDevice.autoISO`, `.autoExposureDuration` [iOS 27]; `enabledExposureSignals` [iOS 27] (aperture-related, fixed-aperture 16 Pro likely reports none) |
| White balance | Via configurable device: locked gains; `setWhiteBalanceModeLocked(whiteBalanceTemperatureAndTintValues:handler:)` [iOS 26] + presets (daylight, cloudy, shade, fluorescent) [iOS 26] | Same |
| Frame rate | 30 or 60 by format choice | `activeVideoMin/MaxFrameDuration`; `autoVideoFrameRateEnabled` [iOS 18]; locked frame duration `AVCaptureDeviceInput.activeLockedVideoFrameDuration` [iOS 26] |
| Resolution | `supportedVideoFormats` (binned 1920×1440 up to 60 fps, 4K 3840×2160 at 30 per WWDC22; full list on 16 Pro **unconfirmed**; one forum report counts 22 formats on a 13 Pro) | Any `AVCaptureDevice.Format` |
| Pixel format | Fixed: 420 bi-planar full range YCbCr (**unconfirmed** constant; verify at runtime) | `AVCaptureVideoDataOutput.videoSettings`: 420v/420f/BGRA/10-bit |
| HDR / Log | `videoHDRAllowed` on non-binned formats; `ARVideoFormat.defaultColorSpace` [iOS 26] | `isVideoHDREnabled`, `activeColorSpace` incl. Apple Log / Apple Log 2 (`AVCaptureColorSpace_AppleLog2` [iOS 26]) |
| Stabilisation | None (would corrupt tracking) | `preferredVideoStabilizationMode`; `.lowLatency` [iOS 26] adds "no additional latency" with reduced FOV |
| Depth | `sceneDepth` / `smoothedSceneDepth` (LiDAR, fused), aligned to `capturedImage` | `AVCaptureDepthDataOutput` with `.builtInLiDARDepthCamera` [iOS 15.4]; format sizes/rates **unconfirmed** |
| Stills | `captureHighResolutionFrame(using:completion:)` [iOS 26]; DTS: `.quality` prioritization is rejected while ARKit runs, `.balanced` max on non-binned formats, `.speed` on binned (forum 860558) | `AVCapturePhotoOutput`, ProRAW, constant color, deferred/ZSL |
| Camera Control button | Not attachable (controls hang off `AVCaptureSession`; **unconfirmed** for ARKit) | `AVCaptureSession.supportsControls`, `AVCaptureSystemZoomSlider`, `AVCaptureSystemExposureBiasSlider` [iOS 18] |
| Lens smudge | Use Vision `DetectLensSmudgeRequest` [iOS 26] on `capturedImage` | `setCameraLensSmudgeDetectionEnabled(_:detectionInterval:)` [iOS 26] |
| Thermal signal | `ProcessInfo.thermalState`; `RoomCaptureSession.CaptureError.deviceTooHot` | `AVCaptureDevice.systemPressureState` (+ `.batteryStress` factor [iOS 27]) |

WWDC22 warns that extreme changes to the configurable device degrade ARKit scene analysis, not
just the image.

### 3.3 Recommendation: dual-mode camera

Expose two explicit modes behind one `CameraController` shared module (with a simulated
implementation, per rule 6):

**Tracking mode (default, robot may drive).** ARKit owns the camera.

- Format picker: only `ARWorldTrackingConfiguration.supportedVideoFormats` with
  `framesPerSecond == 60`. Show 4K and HDR as opt-ins and warn that pose rate drops to 30 Hz.
- Tunable: exposure bias, exposure lock, white balance (temperature/tint presets), focus lock.
  Apply these through `configurableCaptureDeviceForPrimaryCamera` inside
  `lockForConfiguration()`. Keep autofocus on by default: locked focus at a mid lens position
  works for a floor robot and reduces focus hunting, but it must be tested against tracking.
- Snapshot: `captureHighResolutionFrame(using: format.defaultPhotoSettings)` [iOS 26].
- Lens, zoom, stabilisation, pixel format, and Log: shown as disabled, with the reason.

**Camera mode (robot must stop or run open-loop).** `AVCaptureSession` owns the cameras.

- Entering: `getCurrentWorldMap` (keep it in memory), then `ARSession.pause()`. Mark the pose
  stream `tracking = notAvailable` so the hub's watchdog and drive logic stop.
- Full matrix from 3.2: lens via `AVCaptureDevice.DiscoverySession`, zoom, focus/exposure ROI,
  iOS 27 exposure priority (for example a short fixed shutter with auto ISO, to cut motion
  blur), WB, frame rate, format, `.lowLatency` stabilisation.
- Leaving: stop the capture session, re-run ARKit with `initialWorldMap = inMemoryMap`, and
  wait for `.normal`.

Do not try to keep ARKit alive while showing a different lens. It is unsupported, and the
failures (frozen feeds, OSStatus -16409) are reported in forum 769604.

---

## 4. Frame access for inference

### 4.1 Zero-copy paths

- `ARFrame.capturedImage` is an IOSurface-backed `CVPixelBuffer` in YCbCr 4:2:0 bi-planar,
  landscape sensor orientation ("not adjusted for device orientation", ARFrame.h).
- Pass it straight to Vision: `ImageRequestHandler(pixelBuffer, orientation:)` or
  `request.perform(on: pixelBuffer, orientation:)` [iOS 18]. Vision and Core ML scale and
  convert internally.
- Core ML image inputs accept `CVPixelBuffer`. A 420f buffer into a BGRA model input costs one
  conversion and resize inside Core ML (GPU/ANE-side, not a CPU memcpy; exact path
  **unconfirmed**).
- To control the conversion, do YCbCr→RGB plus resize in Metal. Use `CVMetalTextureCache` views
  over the IOSurface for input and output, and write into a `CVPixelBufferPool` buffer created
  with `kCVPixelBufferIOSurfacePropertiesKey`. That buffer feeds Core ML without a copy.
- Swift-native buffer types: `CVReadOnlyPixelBuffer`, `CVMutablePixelBuffer` [iOS 26]
  (CoreVideo overlay). Vision's iOS 27 results already expose `pixelBuffer: CVReadOnlyPixelBuffer`.
- `AVCaptureVideoDataOutput`: set `alwaysDiscardsLateVideoFrames = true`. Request
  `kCVPixelFormatType_420YpCbCr8BiPlanarFullRange` or 32BGRA to match the model.

### 4.2 Orientation for four device orientations

`capturedImage` is in the back camera's native landscape. Map rotation angle to Vision's
`CGImagePropertyOrientation`:

| `viewRotationAngle` (iOS 27) | Interface orientation (iOS 26 fallback) | `CGImagePropertyOrientation` |
|---|---|---|
| 0 | landscapeRight | `.up` |
| 90 | portrait | `.right` |
| 180 | landscapeLeft | `.down` |
| 270 | portraitUpsideDown | `.left` |

- iOS 27: read `ARSession.viewRotationAngle` (Swift: `CGFloat?`, `nil` until `viewLayer` is
  set and on screen) and `session(_:didChangeViewRotationAngle:)`. For drawing, use
  `ARFrame.displayTransform(viewRotationAngle:viewportSize:)`,
  `ARCamera.projectionMatrix(viewRotationAngle:viewportSize:zNear:zFar:)`,
  `ARCamera.projectPoint(_:viewRotationAngle:viewportSize:)`, and `viewMatrix(viewRotationAngle:)`.
  The `UIInterfaceOrientation` variants are deprecated in iOS 27.
- iOS 26 fallback: `displayTransform(for:viewportSize:)` with the window scene's
  `interfaceOrientation`.
- AVCapture path: `AVCaptureDevice.RotationCoordinator` (`videoRotationAngleForHorizonLevelCapture`
  / `...Preview`). iOS 27 adds static `videoRotationAngleRelativeToDeviceOrientation(_:)` [iOS 27].
- Detections come back normalized in the oriented image. Map them to view coordinates with the
  same transform used for drawing, and to 3D by raycasting (`ARSession.raycast`) or by sampling
  `sceneDepth` at the pixel and unprojecting with `ARCamera.intrinsics`.
- **Inference does not need UI orientation at all** if the model is orientation-agnostic: the
  phone is rigidly mounted, so a fixed orientation per mount could be configured once. UI
  rotation and image orientation can then diverge without harm.

### 4.3 Throttling and backpressure

- Keep one inference in flight. When it finishes, take the newest frame and drop the rest
  (latest-wins, like `stream` topics). Never queue `ARFrame`s; copy or convert the pixel buffer
  into a pool buffer and release the frame.
- Run at a fixed budget (for example 10–15 Hz) independent of the 60 Hz pose path, on a separate
  actor or queue from the `ARSession` delegate queue.
- Shed load on `ProcessInfo.thermalState >= .serious`.

### 4.4 On-device execution

| API | Availability | Use |
|---|---|---|
| `MLModelConfiguration.computeUnits = .cpuAndNeuralEngine` | `MLComputeUnitsCPUAndNeuralEngine` [iOS 16] | Keep the GPU free for ARKit/RealityKit rendering |
| `MLModel.prediction(from:options:) async` | [iOS 17] | Structured concurrency, cancellable |
| `MLComputePlan` | [iOS 17.4] | Verify at load time that ops actually land on the ANE (`MLComputePlanDeviceUsage`) |
| `MLNeuralEngineComputeDevice.totalCoreCount` | in `MLNeuralEngineComputeDevice.h` | Diagnostics |
| `MLState`, `MLTensor` | [iOS 18] | Stateful/sequence models, tensor pre/post-processing; iOS 26 adds `Int8` `MLMultiArray` and scalar `pointwiseMin/Max` |
| Vision `CoreMLRequest` + `setComputeDevice(_:for:)` | [iOS 18] | Detectors/classifiers with Vision handling scaling and orientation |
| Core AI (`AIModel`, `InferenceFunction`, `ComputeUnitKind.neuralEngine`, `AIModelCache`) | [iOS 27] (`CoreAI.framework` + `CoreAIRuntime`/`CoreAIDelegates` subframeworks) | New runtime for `.aimodel` files; `InferenceValue(CVMutablePixelBuffer)`, `NDArray` over `IOSurface`. Experiment later (section 5) |

Prefer models converted with coremltools to fp16 or int8 (W8A8 runs well on the A17+ ANE,
**unconfirmed** for our models). Fixed input size, no dynamic shapes.

### 4.5 Unified interface for on-device vs remote

A single protocol in a shared module, for example
`protocol FrameInferencer: Sendable { func infer(_ frame: InferenceFrame) async throws -> InferenceResult }`.
It would have three implementations: `CoreMLInferencer`, `RemoteInferencer`, and
`SimulatedInferencer`. `InferenceFrame` carries the pixel buffer, orientation, capture
timestamp (hub clock), intrinsics, and camera pose, so results can be placed in the world
regardless of where they ran.

Project rule 1 applies: frames sent to a server cross a process boundary, so they must be a topic
in `contracts/`. Large binary frames may not fit the existing `stream` kind (one UDP datagram
per frame). Raise that in the PR rather than adding a side channel.

### 4.6 What to send to a remote server

| Encoding | API | Size / latency (estimates, **unconfirmed**) | When |
|---|---|---|---|
| JPEG per frame | `CIContext.jpegRepresentation` or ImageIO `CGImageDestination` | 640×480 q0.7 ≈ 30–60 KB, encode few ms | Simple, stateless, frame-independent; good up to ~10 Hz |
| HEIC per frame | ImageIO (`public.heic`), hardware HEVC | ~half of JPEG, slightly higher encode latency | Bandwidth-bound links |
| H.264/HEVC stream | `VTCompressionSession` with `kVTVideoEncoderSpecification_EnableLowLatencyRateControl` [iOS 14.5], `kVTCompressionPropertyKey_RealTime`, `MaxFrameDelayCount = 0`, `PrioritizeEncodingSpeedOverQuality` [iOS 14] | Lowest bandwidth; decoder state means a lost packet corrupts frames until next keyframe | Continuous 15–30 Hz streaming; send keyframes often |

- Downscale on the phone to the model's input size before encoding. Never ship 4K.
- Wi-Fi to a Jetson or LAN server adds roughly 2–10 ms RTT on a quiet 5 GHz link (estimate),
  with spikes of 50–200 ms under contention. Always timestamp, and discard stale results by
  capture time.
- iOS 26 adds `kVTCompressionPropertyKey_VariableBitRate` / `VBVMaxBitRate` / `VBVBufferDuration`
  for tighter rate control.

---

## 5. New in iOS 26 and iOS 27

### 5.1 Use now

| API | Availability | Device | Use for this robot | Effort / risk |
|---|---|---|---|---|
| `ARSession.viewRotationAngle`, `viewLayer`, `session(_:didChangeViewRotationAngle:)`, `ARFrame.displayTransform(viewRotationAngle:viewportSize:)`, `ARCamera.projectionMatrix/projectPoint/viewMatrix(viewRotationAngle:…)`, `unprojectPoint(_:ontoPlane:viewRotationAngle:viewportSize:)` | iOS 27 | any | Correct overlay and Vision orientation in all four orientations | Low; needs iOS 26 fallback |
| `ARSession.captureHighResolutionFrame(using:completion:)`, `ARVideoFormat.defaultPhotoSettings`, `.defaultColorSpace` | iOS 26 | non-binned format | Snapshots for dataset collection without leaving tracking | Low; `.balanced` max |
| `AVCaptureDevice.focusRectOfInterest`, `exposureRectOfInterest`, `defaultRectFor{Focus,Exposure}PointOfInterest:` | iOS 26 | check `is…RectOfInterestSupported` | Meter on the floor region ahead of the robot | Low |
| `setWhiteBalanceModeLocked(whiteBalanceTemperatureAndTintValues:handler:)` + temperature/tint presets | iOS 26 | any | Stable colour for inference across lighting | Low |
| `AVCaptureVideoStabilizationModeLowLatency` | iOS 26 | per format | Stabilised camera-mode preview without latency | Low |
| `setCameraLensSmudgeDetectionEnabled(_:detectionInterval:)` / Vision `DetectLensSmudgeRequest`, `SmudgeObservation` | iOS 26 | per format | Warn when the robot's lens is dirty (works on ARKit frames via Vision) | Low |
| Exposure priority: `AVCaptureDevice.autoISO`, `.autoExposureDuration`, `.currentLensAperture`, `automaticallyAdjustsISO/ExposureDuration` | iOS 27 | any (aperture parts need variable aperture) | Fix shutter at e.g. 1/500 s with auto ISO to remove motion blur while driving (camera mode; via configurable device in tracking mode, **unconfirmed**) | Low–medium |
| `setPrimaryConstituentDeviceSwitchingBehaviorLocked(with:)` | iOS 27 | virtual multi-lens devices | User picks a lens on the triple camera without auto-switching | Low |
| `AVCaptureSystemPressureFactorBatteryStress` | iOS 27 | any | Extra throttling trigger | Low |
| Spatial `Pose3DFloat`, `Rotation3DFloat`, `ProjectiveTransform3DFloat`, `CoordinateSpace3D` (Codable) | iOS 26 | any | Typed poses in `DevicePose` instead of raw `simd_float4x4` | Low |
| Network `NetworkConnection`, `NetworkListener`, `UDP`, `WebSocket` (Swift structured API) | iOS 26 (`DTLS` iOS 27) | any | Optional modernisation of `UDPTransport`; no functional need | Medium, not urgent |

### 5.2 Experiment later

| API | Availability | Device | Use for this robot | Effort / risk |
|---|---|---|---|---|
| RealityKit `NavigationMeshResource(mesh:/triangleIndices:vertices:/meshDescriptor:, configuration:)`, `Configuration(cellSize:cellHeight:walkableSlopeAngle:characterHeight:walkableClimb:characterRadius:)`, `NavigationMeshComponent`, `NavigationComponent`, `NavigationController.computePath(from:to:)`, `markAreaInBox`/`markFlagInCylinder` | iOS 27 | any | Navmesh from scene-reconstruction mesh with `characterRadius` = robot radius. Paths around furniture; mark keep-out zones | Medium. Needs an `Entity` with `NavigationMeshComponent`; whether it works without a rendered `RealityView`/`ARView` scene is **unconfirmed** |
| `ARWorldTrackingConfiguration.trackingObjects`, `.referenceobject` format, `ARObjectAnchor.isTracked`, `ARReferenceObject.usdzFile` | iOS 27 | any | Full-rate 6-DoF tracking of the charging dock or a target object | Medium; requires training a `.referenceobject` in Create ML on a Mac |
| `AnchoringComponent.ObjectAnchoringSource(referenceObject: Data)` | iOS 27 | any | Same, in RealityKit | Medium |
| Vision `GenerateIterativeSegmentationRequest(seedPoint:/seedBox:/seedScribbleBuffer:)`, `DownloadableAssetsRequest.downloadAssets()` | iOS 27 | any | Tap-to-segment an object for "go to this", then project mask to 3D with `sceneDepth` | Medium; model assets downloaded at runtime |
| `isContinuousAutoFocusTrackingEnabled`, `continuousAutoFocusTrackingLensPositionBias`, `AVMetadataObjectTypeFocusTrackedObject` | iOS 27 | formats with `isContinuousAutoFocusTrackingSupported` | Subject-following focus in camera mode | Low |
| Core AI (`AIModel(contentsOf:options:)`, `AIModel.specialize`, `InferenceFunction.run`, `SpecializationOptions(preferredComputeUnitKind: .neuralEngine)`) | iOS 27 | any | Lower-overhead ANE inference with IOSurface-backed `NDArray`/pixel-buffer inputs | High; new `.aimodel` format, toolchain and docs immature |
| VideoToolbox `VTMotionEstimationSession`, `VTFrameProcessor` + `VTOpticalFlowConfiguration` | iOS 26 | any | Dense motion vectors / optical flow for moving-obstacle detection | Medium |
| NearbyInteraction `NIDLTDOAConfiguration(networkIdentifier:)`, `NIDLTDOAMeasurement`, `NIDeviceCapability.supportsDLTDOAMeasurement` (iOS 26); `discoveryMethod` (iOS 27) | iOS 26 | UWB (16 Pro has U2) | Absolute indoor position from UWB DL-TDoA anchors as a drift-free prior | High; needs FiRa DL-TDoA anchor infrastructure; entitlement needs **unconfirmed** |
| USDKit (`USDStage`, `USDPrim`) and RealityKit `Entity.write(to:options:)` | iOS 27 | any | Read/write RoomPlan USDZ, export annotated maps for the dashboard | Low–medium |
| `CMDeviceMotion.headingAccuracy` | iOS 27 | any | Quality gate if magnetic heading is ever used | Low |

### 5.3 Checked and not relevant

Cinematic video (`cinematicVideoCaptureEnabled`, Cinematic.framework), smart framing / dynamic
aspect ratio, edge light (iOS 26.2), `AVCaptureBroadcastVideoOutput` (USB-C DP out, iOS 27),
`AVExternalSyncDevice` genlock, spatial audio and spatial video, Apple Log 2, MetalFX, ComputeGraph,
MediaIntelligence, MediaDevice, ImmersiveMediaSupport, Gaussian splats (`GaussianSplatComponent`),
`AVCaptureDeviceTypeBuiltIn{Outer,Inner}UltraWideCamera` (iOS 27.1, other hardware), CoreLocation
iOS 27 additions (maritime activity type, `headingBody`), WiFiAware (iOS 26; the Jetson has no
NAN stack, and it needs an entitlement: `WAError.entitlementMissing`).

---

## 6. Constraints and gotchas

**Thermal and battery.** Continuous world tracking + LiDAR + scene reconstruction + 60 fps
display + ANE inference will heat the phone in a closed mount. Mitigations:

- Turn off `sceneReconstruction` after the scan. Relocalization and pose need only world
  tracking. Re-enable only for obstacle updates.
- Drop `.smoothedSceneDepth` unless used.
- Lower display work: no RealityKit rendering of the mesh in production, and minimal HUD.
- Throttle inference on `thermalState` and RoomPlan's `deviceTooHot`.
- Set `UIApplication.isIdleTimerDisabled = true` while driving.
- Leave airflow in the mount.

**Background.** Camera, ARKit and RoomPlan stop when the app leaves the foreground (the session
is interrupted), and networking is suspended (already handled in architecture). On return,
ARKit attempts relocalization if `sessionShouldAttemptRelocalization` returns `true`. Treat
pose as invalid until `.normal`.

**Simulator.** `ARWorldTrackingConfiguration.isSupported` and `RoomCaptureSession.isSupported`
are false. There is no LiDAR and no back camera (camera availability in Xcode 27 simulators is
**unconfirmed**), and no Neural Engine, so Core ML runs on CPU. Keep the simulated `PoseSource`,
and add simulated camera and inferencer implementations.

**Free provisioning (personal team).**

- Profiles expire after 7 days. Limits apply to app IDs and devices.
- Nothing in the recommended stack needs a paid-only entitlement: camera, ARKit, RoomPlan,
  CoreMotion, Core ML, Vision, local-network UDP/WebSocket.
- Paid or approval-gated, avoid:
  - `com.apple.developer.networking.multicast` for UDP broadcast/multicast. Unicast to the hub
    and Bonjour do not need it.
  - Wi-Fi Aware.
  - NearbyInteraction DL-TDoA (**unconfirmed**).
  - App Groups / iCloud for sharing maps (use local files and the hub instead).
  - `com.apple.developer.kernel.increased-memory-limit` (availability on free teams
    **unconfirmed**).

**Info.plist and capabilities.**

- `NSCameraUsageDescription` (ARKit, RoomPlan, AVCapture).
- `NSLocalNetworkUsageDescription`, plus `NSBonjourServices` if the hub is discovered by Bonjour.
- `NSMotionUsageDescription` (CoreMotion; see the iOS 27.2 `authorizationStatus` note).
- `NSNearbyInteractionUsageDescription`, only if NI is used.
- `UIRequiredDeviceCapabilities`: `arkit`. LiDAR has no capability key; gate at runtime with
  `ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)` and
  `RoomCaptureSession.isSupported`.
- `UISupportedInterfaceOrientations`: all four. Note that Face ID iPhones have historically not
  rotated the UI to portrait-upside-down (**unconfirmed** on iOS 27). See open questions.

**Other gotchas.**

- Do not retain `ARFrame`s across the delegate callback (memory and tracking degradation).
- `ARFrame.capturedImage` and `sceneDepth` share a timestamp, but depth is much lower resolution
  (256×192 on current LiDAR devices, **unconfirmed** on 16 Pro). Sample depth with
  normalized coordinates, not pixel indices.
- The world origin is wherever tracking started in the scan session. After relocalization the
  frame is restored, but gravity-aligned yaw comes from the map, not compass
  (`worldAlignment = .gravity`).
- Changing `configurableCaptureDeviceForPrimaryCamera` settings must happen inside
  `lockForConfiguration()`. ARKit may reset some of them on `run(_:)` (**unconfirmed**), so
  re-apply after every run.
- RoomPlan's `RoomCaptureView` is UIKit-only. Wrap it, or use `RoomCaptureSession` with our own
  SwiftUI view.
- `captureHighResolutionFrame` with `.quality` throws an Objective-C exception (not an error)
  while ARKit runs (forum 860558). Always build settings from `defaultPhotoSettings`.

---

## 7. Open questions for a real-device test (iPhone 16 Pro, iOS 27)

1. Full `ARWorldTrackingConfiguration.supportedVideoFormats` list: resolutions, fps,
   `isVideoHDRSupported`, `isRecommendedForHighResolutionFrameCapturing`, `defaultColorSpace`.
   Does any format use a lens other than wide?
2. `capturedImage` pixel format constant and IOSurface backing. Does Vision/Core ML copy it
   (Instruments: Core ML / Metal traces)?
3. Is `configurableCaptureDeviceForPrimaryCamera` non-nil on 16 Pro? Which settings stick, and do
   locked focus or a fixed short exposure degrade tracking or relocalization? Do iOS 27
   `autoISO` / `autoExposureDuration` priority modes work through it?
4. Relocalization time and success rate from robot height (10–20 cm) against maps scanned
   standing, robot-height, and mixed; in daylight vs evening light.
5. Does `ARWorldMap` include `ARMeshAnchor`s? What is the map file size for one room?
6. Does RoomPlan alter our `frameSemantics`, `videoFormat` or `sceneReconstruction` while
   capturing on a shared session? Does `stop(pauseARSession: false)` keep scene reconstruction
   running?
7. Glass-to-glass and capture-to-hub pose latency, and jitter of the 60 Hz pose stream over UDP
   on the robot's Wi-Fi.
8. `ARFrame.timestamp` vs `CMDeviceMotion.timestamp` clock base and offset. Maximum stable
   device-motion rate.
9. `viewRotationAngle` behaviour in portrait-upside-down on a Face ID iPhone: does it ever
   report 270, and does the UI rotate?
10. Thermal: minutes to `.serious` with (a) tracking only, (b) tracking + mesh, (c) tracking + mesh
    + 10 Hz ANE detector, phone in the mount. Battery drain per hour.
11. Camera-mode round trip: time from `pause()` + `AVCaptureSession` start to first frame, and from
    re-run with in-memory `initialWorldMap` back to `.normal`.
12. RealityKit `NavigationController` usability without a displayed RealityKit view, and path
    quality on a navmesh built from `ARMeshAnchor` geometry or the RoomPlan `.mesh` export.
13. `AVCaptureDepthDataOutput` with `.builtInLiDARDepthCamera`: available formats and rates, for
    camera mode, which otherwise loses depth.
14. Whether the iOS 27.2 `CMMotionManager.authorizationStatus` implies a new user prompt for device
    motion.

---

### Sources

- SDK: `iPhoneOS27.2.sdk`. Headers under `ARKit.framework/Headers`,
  `AVFoundation.framework/Headers` (`AVCaptureDevice.h`, `AVCaptureSession.h`,
  `AVCaptureInput.h`, `AVCapturePhotoOutput.h`, `AVMetadataObject.h`),
  `CoreMotion.framework/Headers`, `NearbyInteraction.framework/Headers`,
  `VideoToolbox.framework/Headers`, `CoreML.framework/Headers`. Swift interfaces for RoomPlan,
  RealityFoundation, RealityKit, Vision, CoreML, CoreVideo, Spatial (`usr/lib/swift`),
  ARKit overlay (`usr/lib/swift`), CoreAI and `SubFrameworks/CoreAI*`, Network.
- [WWDC22 10126 – Discover ARKit 6](https://developer.apple.com/videos/play/wwdc2022/10126/)
- [WWDC23 10192 – What's new in RoomPlan](https://developer.apple.com/videos/play/wwdc2023/10192/)
- Apple Developer Forums: [697994](https://developer.apple.com/forums/thread/697994),
  [769604](https://developer.apple.com/forums/thread/769604),
  [860558](https://developer.apple.com/forums/thread/860558) (DTS answers on ARKit +
  AVCapture coexistence and high-res capture prioritization).
