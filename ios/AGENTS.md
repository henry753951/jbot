# iOS app

SwiftUI app for the iPhone mounted on the robot. iOS 26+, Swift 6 language
mode, Liquid Glass. The app target in `App/` is only the composition root;
everything else is a module in the local package `Packages/JBotKit`.

## Modules

| Module            | What                                                                 |
| ----------------- | -------------------------------------------------------------------- |
| `JBotContracts`   | Generated protobuf messages (`JB*`) and `Topics`. Never edit.        |
| `JBotSync`        | Hub client: publish/subscribe, `call` for commands, reconnect, hub clock, UDP stream channel with WebSocket fallback; Bonjour hub discovery and the hub choice; hub access tokens in the Keychain; robot control state, presence and control commands. |
| `JBotSpatial`     | Owner of the back camera: ARKit session, camera mode on AVCapture (tracking paused), camera settings and capabilities, RoomPlan scan, saved room maps, relocalization, camera feed, latest-only camera frames, hardware frame scaling, lens smudge check; simulated session and camera for the simulator. |
| `JBotPerception`  | Object detection on camera frames behind one `Detector` protocol: Core ML YOLO26 on the phone, or frames published on `camera/frame` for the inference service; follows `perception/config`, publishes on-device results. |
| `JBotDesign`      | Tokens and Liquid Glass primitives. The only place glass APIs appear. |
| `JBotMap`         | Room map geometry and rendering shared by features: floor plan and 2D viewport, 3D room meshes, orbit camera, camera glyph with live picture (RealityKit), off-screen warm-up of the 3D renderer. |
| `FeatureHome`     | Main screen: app-supplied camera view, HUD, tracking chip and notices (tracking paused, smudged lens), e-stop / robot offline chip, minimap with the room layout, layout modes, Scan Room call to action, camera controls panel, detections overlay and readout. |
| `FeatureScan`     | Scan Room flow (intro, capture, save sheet) and the Saved Maps list. |
| `FeatureSidebar`  | Leading edge panel: robot control centre (connection, room, mode, calibration, drive, who is online, e-stop). |
| `FeatureSettings` | Settings sheet: hub picker (automatic, discovered, manual address), connection, rotation lock, camera defaults, `perception/config`, `drive/params` and `phone/mount` editors. |
| `FeatureCalibration` | Calibration sheet: status, scheduled start in hub time, countdown, result. |

Dependency rule, enforced by `Package.swift`: features depend on `JBotDesign`,
`JBotMap`, `JBotSync`, `JBotSpatial`, `JBotPerception` and `JBotContracts`,
never on each other. `JBotMap` depends only on `JBotDesign`, `JBotSpatial` and
`JBotContracts`; `JBotPerception` only on `JBotSpatial`, `JBotSync` and
`JBotContracts`. Shared
modules never depend on features. The app target wires features together
through closures and bindings (see `App/JBotApp.swift`).

## Use what exists

| Need                                   | Use                                                       |
| -------------------------------------- | --------------------------------------------------------- |
| Spacing, corner radius, animation      | `Spacing`, `Radius`, `Motion` in `JBotDesign/Tokens.swift` |
| Round icon button over content         | `GlassIconButton` in `JBotDesign/GlassIconButton.swift`   |
| Main action over camera or map         | `GlassCapsuleButton` in `JBotDesign/GlassIconButton.swift` |
| Floating card over camera or map       | `HUDPanel`, or `.buttonStyle(.hudPanel)` if tappable, in `JBotDesign/HUDPanel.swift`; `isInteractive:` for a tappable card holding its own controls |
| Controls inside a glass panel          | `InsetIconButton`, `InsetSegmentedPicker`, `InsetChip` (text pill) in `JBotDesign/InsetControls.swift` |
| Map ink (walls, trail, glyph opacities) | `MapInk` in `JBotDesign/Tokens.swift`                    |
| Plain text that hides with the HUD     | `.hudChrome()`; hide all HUD glass with `.hudChromeHidden(_:)` (`JBotDesign/HUDChrome.swift`) |
| Full-height panel on the leading edge  | `EdgePanel` in `JBotDesign/EdgePanel.swift`               |
| Sheet presentation over camera | Native `.sheet` on the stable root in `App/JBotApp.swift`; let UIKit animate the presenter |
| Rotation lock                          | `OrientationLock` in `JBotDesign/OrientationLock.swift` (owned by `App/AppDelegate.swift`) |
| Pick one of a few modes                | `GlassSegmentedPicker` in `JBotDesign/GlassSegmentedPicker.swift` |
| Status line with a coloured dot        | `StatusLabel` in `JBotDesign/StatusLabel.swift`           |
| Read or write a synced value           | `SyncClient.subscribe` / `publish` / `latest` in `JBotSync/SyncClient.swift` |
| Send a command and await its reply     | `try await SyncClient.call(topic, message)`; throws `CallError` |
| Hub time (`*_unix_ns` fields, schedules) | `sync.clock.hubTime(at:)` / `date(atHubTime:)` (`JBotSync/HubClock.swift`) |
| Hub address, saved across launches     | `HubEndpoint`, `.saved()` / `.save()` in `JBotSync/HubEndpoint.swift` |
| Find hubs on the local network         | `HubDiscovery`: `BonjourHubDiscovery` on device, `SimulatedHubDiscovery` in tests and previews (`JBotSync/`) |
| Open hub settings directly             | `ConnectionSheet` in `FeatureSettings/HubSection.swift` |
| Which hub to connect to, link status   | `HubConnector` (`choose(_:)`, `status`, `browse`) in `JBotSync/HubConnector.swift`; owns `sync.connect` |
| Hub access token: current hub, set it  | `HubConnector.hubKey`, `hasToken`, `setToken(_:)`; `status` is `.tokenRequired` / `.tokenRejected` when the hub refuses |
| Store access tokens per hub            | `HubTokenStore`: `KeychainHubTokenStore` in the app, `InMemoryHubTokenStore` in tests and previews (`JBotSync/HubTokenStore.swift`) |
| Robot mode, e-stop, who is online      | `RobotControl` (`summary`, `engageEstop()`, `setAutonomous(pilot:)`) and `ControlSummary` / `PresenceSummary` in `JBotSync/RobotControl.swift` |
| Current motor activity and fresh wheel estimates | `RobotActivity`, `WheelAction`, `JBDriveObservation.isRecent` in `JBotSync/RobotActivity.swift` |
| Edit a synced state message in a form  | `SyncedStateSection` and `NumberRow` in `FeatureSettings/SyncedStateSection.swift` |
| Grouped rows in the control centre     | `PanelSection`, `RowGroup`, `PanelRow` in `FeatureSidebar/ControlCentrePanel.swift` |
| Peer display name, round-trip label    | `PeerName`, `RoundTrip` in `FeatureSidebar/ControlRows.swift` |
| Fake hub in tests                      | `InMemoryTransport`, `InMemoryDatagramTransport`, `HubPeer` (`nextFrame`, `nextTimeSync`, `rejectToken`) in `Tests/JBotSyncTests/` |
| Wheel and controller diagnostics | `RobotDiagnostics` in `FeatureSidebar/RobotDiagnostics.swift` |
| Optional depth HUD and live surface | `SpatialSession.sampleDepth()`, `DepthGrid`, `DepthMesh`, `DepthRenderer`, `DepthShader`, `SurfaceMap` in `JBotSpatial/` |
| Device pose and tracking state         | `PoseSource` / `DevicePose` in `JBotSpatial/`             |
| Pose in the simulator or without a map | `SimulatedPoseSource` in `JBotSpatial/SimulatedPoseSource.swift` |
| Session state, tracking, active map, scanning | `SpatialSession` (`JBotSpatial/SpatialSession.swift`); `ARKitSpatialSession` on device, `SimulatedSpatialSession` in the simulator (picked in `App/JBotApp.swift`) |
| Saved room maps on disk, active map    | `RoomMapLibrary` (observable) over `RoomMapStore` in `JBotSpatial/` |
| `CapturedRoom` to `JBRoomMap`          | `RoomMapBuilder` in `JBotSpatial/RoomMapBuilder.swift`    |
| Live camera behind the HUD             | `SpatialCameraView(spatial:isActive:)` in `JBotSpatial/FrameFeedView.swift`: ARKit's feed while tracking, the frame feed in camera mode and the simulator, tap to focus |
| Camera frames for vision / Core ML     | `SpatialSession.cameraFrames()`, an `AsyncStream<CameraFrame>` that keeps only the newest frame, in every camera mode and the simulator |
| Camera mode, lenses, formats, exposure, white balance, focus | `SpatialSession.camera` (`CameraControl` in `JBotSpatial/CameraControl.swift`); settings in `CameraSettings`, saved on change |
| Where a camera pixel is on screen      | `CameraViewGeometry(viewRotationAngle:sensorSize:viewSize:)` in `JBotSpatial/CameraViewGeometry.swift`; `CameraFrame.imageOrientation` for Vision and Core ML |
| Scale and turn a frame upright (hardware) | `FrameScaler` in `JBotSpatial/FrameScaler.swift`; one per actor |
| Object detection results, backend choice | `Perception` (`latest`, `stats`, `select(_:)`, unavailable reasons) in `JBotPerception/Perception.swift` |
| Run detection on frames                | `Detector`: `OnDeviceDetector(model:)` with `YOLOModel`, or `RemoteDetector` (`JBotPerception/`) |
| `perception/config` with defaults      | `PerceptionOptions` in `JBotPerception/PerceptionOptions.swift` |
| Encode a frame for `camera/frame`      | `FrameEncoder` in `JBotPerception/FrameEncoder.swift` |
| Detection box on screen                | `FrameDetections.viewRect(of:in:)` in `JBotPerception/FrameDetections.swift` |
| Fan a value out to several streams     | `Broadcast` in `JBotSpatial/Broadcast.swift`              |
| Small status capsule over the camera   | `StatusChip` in `JBotDesign/StatusChip.swift`             |
| Floor plan geometry, world-to-view fit | `RoomFloorPlan`, `MapViewport(framing:…)` in `JBotMap/RoomFloorPlan.swift` |
| Room-filtered route and camera projection | `FloorRoute` in `JBotMap/FloorRoute.swift` |
| 3D walls, cut-outs, objects of a room  | `RoomGeometry` in `JBotMap/RoomGeometry.swift`            |
| 3D room view (orbit, zoom, follow)     | `RoomMap3DView(source:assets:camera:showsCameraView:)`, one `RoomSceneAssets` per screen, `MapCamera` to remember the view (`JBotMap/`) |
| Avoid the first-show stall of the 3D map | `RoomMapWarmUp(source:assets:after:)` in `JBotMap/RoomMapWarmUp.swift`, placed once on the screen that shows the map |
| Furniture category colours (dashboard's) | `RoomGeometry.FurnitureKind(category:)`; materials in `ScenePalette` (`JBotMap/RoomSceneAssets.swift`) |
| Orbit camera math, auto-fit            | `OrbitCamera`, `OrbitLimits`, `MapLens` in `JBotMap/OrbitCamera.swift` |
| Camera field of view from intrinsics   | `CameraLens` on `DevicePose` (`JBotSpatial/DevicePose.swift`) |
| Camera view pyramid at a pose          | `CameraFrustum` in `JBotMap/CameraFrustum.swift`          |
| Camera frames as a RealityKit texture  | `CameraPicture` in `JBotMap/CameraPicture.swift` (GPU only) |

Paths are under `Packages/JBotKit/Sources/` unless they start with `Tests/`.

## UI rules

- Liquid Glass only through `JBotDesign`. Features never call `glassEffect`,
  `GlassEffectContainer` or glass button styles, and never hard-code spacing.
- Native presentations first: `.sheet`, `NavigationStack`, `Form`, system
  button roles. Build custom chrome only when no system presentation fits.
- Support Dynamic Type, VoiceOver labels on every icon-only control, Reduce
  Motion (`Motion.*(reduceMotion:)`) and Reduce Transparency.
- Every screen works in all four orientations; the phone is mounted on the
  robot in any of them. Lay out from the safe area, never from the device
  orientation. (iOS does not rotate to upside-down portrait on Face ID iPhones.)
- The status bar stays visible. Camera layouts are full-bleed under it with
  only the subtle scrim in `HomeView`; corner controls sit inside the safe
  area. Sheets and the scan flow use system defaults.
- Home HUD: the bottom bar is laid out first, the minimap card and the Scan
  Room call to action share the space above it and never overlap; the call to
  action falls back to its compact form, and is gone once a room map exists.
- Restraint: system materials, system typography, one accent used sparingly.
  No gradients, glows or decorative colour; prefer the stock control.
- Glass variants: `.clear` for small controls over the camera, `.regular`
  for panels; foregrounds use `.primary`/`.secondary`, never fixed colours.

## UI performance

- Per-pose data is read only inside small leaf views (`LiveRoomMap`), so
  layout changes and drags never re-evaluate them; draw with `Canvas`.
- Keep pose-driven views' identity across layout changes (`AnyLayout`, no
  `if` branches swapping parents); rotation must not reset them.
- Bounded buffers only (the trail is capped); no implicit animation on pose
  values.
- Group neighbouring glass in `GlassEffectContainer`; never glass over glass
  (hide the HUD under panels with `hudChromeHidden`).
- Gestures drive `@State` offsets directly; settle with
  `Motion.panelSettle(initialVelocity:)` in a transaction that disables
  implicit animations.
- Transforms on full-bleed content go through `visualEffect`: geometry
  effects change the safe area and cut off full-bleed layers. Do not `mask`
  full-bleed content either; a mask can keep a stale frame across safe-area
  changes.
- Heavy views (camera feed, 3D map) are not torn down on layout switches:
  the camera stays alive and pauses while hidden. Switch layouts in one
  `Motion.panel` transaction, not an implicit animation over the hierarchy.
- HUD rows must fit the narrowest phone at the capped Dynamic Type size;
  map-only controls go in the trailing column, never into the bottom row.

## Add a feature module

1. Add `Sources/Feature<Name>/` and a `.target` in `Package.swift` depending
   only on shared modules; add the product to `project.yml`.
2. Expose one public view taking its dependencies and callbacks.
3. Compose it in `App/JBotApp.swift`, run `just ios-project`.

## Run

- `just ios-project` generates `JBot.xcodeproj` (gitignored) from `project.yml`.
- Open it in Xcode and run the `JBot` scheme on an iPhone simulator.
  `just hub-dev` starts a local hub (`just robot-dev` adds a simulated robot);
  Settings > Hub > Automatic finds it over Bonjour (`_jbot._tcp`). Other
  Address takes a host and port where discovery does not work.
- Access token: a hub started by `just up` or `just hub-dev` requires the
  token it prints at startup (also in `hub/var/token` on that machine). Enter
  it in Settings > Hub > Access Token for the selected hub; the paste button
  takes it from the clipboard (Universal Clipboard from the Mac, or
  `xcrun simctl pbcopy booted < hub/var/token` for the simulator; the
  simulator cannot type into the secure field from the Mac keyboard). Tokens
  live in the Keychain per hub (Bonjour name, or `host:port` for Other
  Address). Automatic connects to a hub that requires a token only once one is
  stored for it, and never joins an open hub while any token is stored, so a
  stray hub on the network cannot take the phone over. The token is sent in
  clear text on the LAN (see `docs/architecture.md`).
- `just ios-check` lints with SwiftFormat, builds the app and runs the package
  tests on a simulator (`JBotSyncTests`, `JBotSpatialTests`,
  `JBotPerceptionTests`, `JBotMapTests`). `YOLOModelTests` runs the real model
  from `Resources/Models/` on `Resources/SimulatorFrames/bus.jpg`. Format with `swiftformat .` in `ios/`.
- The simulator uses `SimulatedSpatialSession`: a scripted scan (about 8 s to
  a good map) and a 2 s relocalization, so the whole flow can be clicked
  through without ARKit. Its camera cycles through the images in
  `Resources/SimulatorFrames/` (Ultralytics samples, AGPL-3.0), so detection
  runs end to end: `just up` (hub and inference) plus `just robot-dev`.
- `Resources/Models/yolo26n.mlpackage` is Ultralytics YOLO26n, AGPL-3.0; see
  `inference/AGENTS.md` for the export and the licence.
- Running on a device: copy `Local.xcconfig.example` to `Local.xcconfig`
  (bundle ID and team come from `Config/Signing.xcconfig`, not `project.yml`).
- The app reconnects on launch (automatic follows the hub's address if it
  changes) and keeps the screen awake while connected.
- Local Network access is needed for discovery and the hub; if it is off,
  Settings explains it and links to the app's settings page.

## Testing on a device

- Needs a LiDAR iPhone (RoomPlan). Without LiDAR the app still runs; Scan
  Room shows why it is unavailable.
- Build and install:
  `xcodebuild build -project JBot.xcodeproj -scheme JBot -destination "platform=iOS,id=<UDID>" -allowProvisioningUpdates`,
  then `xcrun devicectl device install app --device <UDID> <path to JBot.app>`.
  The first launch needs the developer profile trusted in Settings > General >
  VPN & Device Management.
- Logs: Console.app, select the phone, filter `subsystem:JBotSpatial`
  (`subsystem:JBotSync category:HubConnector` for discovery and connects).
  Categories: `Session` (video formats, first frame pixel format, interruptions),
  `Scan` (RoomPlan delegate and configuration), `Maps` (save, size, active map),
  `Relocalization` (time to relocalize), `Camera` (camera mode, tuning before
  and after ARKit runs), `CaptureCamera` (camera-mode device, format, lens),
  `LensSmudge`.  `subsystem:JBotPerception`: `Frames` (encode time and
  size per 60 frames), `CoreML` (model load, prediction failures),
  `Perception` (backend changes). Signposts `Encode` and `Detect` show in
  Instruments' os_signpost track.
- Saved maps live in Application Support/RoomMaps/<id>/ (`map.json`,
  `worldmap.arexperience`, `layout.pb`, `room.json`).

## Where future pieces go

- Lens controls, an AVCapture mode, frame publishing and Core ML: consume
  `ARKitSpatialSession.cameraFrames()` (newest frame only, `CVReadOnlyPixelBuffer`
  plus intrinsics and pose); do not add a second `ARSession` or `AVCaptureSession`
  while ARKit runs. Lens controls go next to `videoFormat()` in
  `ARKitSpatialSession`.
- Multi-room or map merging: `RoomMapLibrary` holds one active map; extend it
  there, not in features.
