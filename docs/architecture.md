# Architecture

## Roles

| Process      | Runs on                 | Owns                                                          |
| ------------ | ----------------------- | ------------------------------------------------------------- |
| Hub          | Owner's Mac or server   | Routing, retained and persisted state, presence, mDNS advertisement, dashboard static files |
| Robot agent  | JetBot (Jetson)         | Motors, command timeout, `max_duty`, e-stop latch, control mode, calibration routine |
| Phone app    | iPhone on the bot       | Room scan, relocalization, pose, camera, navigation decisions, local HUD |
| Dashboard    | Any browser             | Remote view and control; no state of its own                  |
| Inference    | Next to the hub         | Object detection on camera frames (remote backend)            |
| Decision     | Next to the hub (later) | Autonomous driving as the AUTONOMOUS pilot                    |

```
                         ┌──────────── server ────────────┐
iPhone app ─────────────▶│ hub ◀── inference, decision    │
dashboard (browser) ────▶│  ▲   persisted state, dist/    │
                         └──┼─────────────────────────────┘
JetBot: robot agent ────────┘  (dials out; motors stay local)
```

The Jetson Nano is too weak to relay camera frames to inference and the
dashboard, so the hub runs on a stronger machine. Every process connects to the
hub, the robot agent included; nothing connects to the robot. Safety therefore
cannot depend on the hub: the agent stops the motors on its own when commands
stop arriving (the hub or the network went away), clamps every duty to
`max_duty` and latches the e-stop locally. The robot makes no navigation
decisions.

### Deployments

- **Server** (normal): `just up` on the Mac or server runs the hub (serving the
  built dashboard) and inference. The agent runs on the JetBot under systemd
  (`robot/deploy/jbot-robot@.service`) and finds the hub over mDNS.
- **Standalone** (no server): the hub and the agent both run on the JetBot as
  two processes (`jbot-hub@` and `jbot-robot@` units), the agent connecting to
  `ws://127.0.0.1:8765/sync`. Same code, no in-process shortcut; inference is
  off or runs elsewhere.

## Sync hub

All shared data is a **topic**: a name, a protobuf message type, a kind and an
owner. Topics are declared once in `contracts/` and code-generated into typed
registries for Python, Swift and TypeScript, so adding a synced value is a
contract change plus the code that reads or writes it. No per-feature
networking code exists on any platform.

| Kind      | Semantics                                                                 | Transport        | Examples                         |
| --------- | ------------------------------------------------------------------------- | ---------------- | -------------------------------- |
| `state`   | Last value retained by the hub, replayed to new subscribers, optionally persisted to disk | WebSocket (reliable) | `drive/params`, `calibration/status` |
| `stream`  | High rate, only the newest sample matters, stale samples dropped by `seq`; a slow consumer gets the newest, not a backlog | UDP when available and the frame fits one datagram, else WebSocket | `spatial/phone_pose`, `drive/command`, `camera/frame` |
| `command` | Request routed to the single owner, one reply                             | WebSocket        | `calibration/start`              |

`owner` names who may publish (`hub`, `robot`, `phone`, `dashboard`,
`service`, `any`). The hub rejects publishes from other roles and publishes
`hub`-owned topics itself. A command is served by the one client of its owner
role that sent `Serve` for it; the hub relays each `Call` to it and the
`Reply` back, and refuses the call itself when nobody serves it.

A client can drop stream subscriptions with `Subscribe.remove_streams` without
reconnecting. Removals apply before additions, affect only that session and
do not recall in-flight frames. Older hubs ignore the field. The dashboard
drops camera frames when hidden and resubscribes when visible and configured
for remote detection. State subscriptions stay active for the whole session.

**One server per command.** While one identity (role and `Hello.client_name`)
serves a command topic on a live connection, the hub refuses a `Serve` for it
from any other identity and closes that connection with
`CLOSE_CODE_SERVE_CONFLICT`; the robot agent exits with "another robot '…' is
already connected to this hub". The same identity serving again (an agent that
reconnected before the hub noticed its old connection drop) takes over, and
the hub closes the old connection. So a second agent, say a classmate's
`just robot-dev` pointed at your hub, cannot take the e-stop away from the
real one. Robot agents are named after their host by default (`--name`).
Because the agent serves before it publishes anything, a refused agent never
publishes robot-owned state either; a robot-role client that never serves
could still publish it (only someone holding the token). Python clients use `jbot_client` from `pylib/`; the hub keeps its
own server-side code.

**Sender identity.** The hub stamps every `Publish` and `Call` it delivers with
`Sender` (role and `Hello.client_name` of the connection it came from),
replacing anything the client put there. Receivers can make decisions on it;
the robot's control mode does. Values the hub publishes itself or restores from
disk carry no sender.

**Presence.** `hub/presence` (state, owner `hub`) lists the connected peers in
connection order with their role, name, connection time and best TimeSync
round trip (clients report it in their TimeSync requests). It changes on
Hello, disconnect and when a reported round trip changes.

**Discovery.** The hub advertises `_jbot._tcp` over Bonjour/mDNS ("JBot hub on
<host>", SRV port = the WebSocket port, TXT `path=/sync`, `udp=<port or 0>`
and `auth=token|none`, IPv4 LAN addresses; never the token). Python clients
default to `--hub auto`, which takes the first hub within 10 s that would
admit them: without a token, a hub that needs none; with one, a hub that
requires a token and accepts this one (checked with a Hello closed right
after the Welcome), never an open hub. The phone's Automatic follows the same
rule with the tokens it holds. An explicit `ws://` URL skips discovery
(`--no-advertise` keeps a test or scratch hub off mDNS).

### Access control

The hub takes an access token (`--token` or `JBOT_HUB_TOKEN`); every client
presents it in `Hello.token`, compared in constant time. A missing or wrong
token closes the connection with `CLOSE_CODE_TOKEN_REJECTED` and a reason;
clients stop and say so instead of retrying. The UDP channel only accepts
session tokens from a `Welcome`, so it is covered too. Without a token the
hub runs open and warns at startup.

`just up` (and `just hub-dev`) create a random token in `hub/var/token`
(0600, gitignored) on first run and print how each client gets it: `just`
recipes on the same machine read the file, `just robot-deploy` installs it on
the JetBot as `~/jbot/hub-token.env` for both systemd units, the dashboard
takes it from the printed URL's `#token=` fragment (never sent to the server;
stored in localStorage and removed from the address bar), and the phone keeps
one per hub in the Keychain, entered in Settings.

Threat model: a classroom or lab Wi-Fi with curious or careless peers. With a
token, they cannot connect as any role, drive the robot, clear the e-stop,
impersonate the robot or its commands, or get a configured client to
auto-join a hub of theirs. Not protected:

- **Anyone who can capture traffic.** There is no TLS: the token, and
  everything else, travels in clear text on the LAN. Someone sniffing the
  Wi-Fi reads the token and can then do anything a client can.
- **Fake hubs that accept any token.** A hub that advertises `auth=token` and
  welcomes everyone is joined by `--hub auto`, which also hands it the token.
  Pin the hub's URL (`--hub ws://HOST:8765/sync`) where that matters.
  Discovery offers the token to every hub that requires one.
- **Token holders.** Every client with the token is trusted with every role;
  the token says who may connect, not what they may do.
- **Open hubs.** Without a token the hub is as open as before.

Wire format: one `jbot.v1.Frame` per WebSocket binary message or UDP datagram
(`contracts/proto/jbot/v1/sync.proto`).

### Why this transport

- **WebSocket + protobuf** is the baseline: it is the only low-latency option
  browsers, `URLSession`/Network.framework and Python all speak natively, and
  with `TCP_NODELAY` on a LAN it adds well under a millisecond.
- **UDP for streams between phone and robot.** TCP's failure mode on Wi-Fi is
  head-of-line blocking: one lost packet stalls every later one for a
  retransmit. For pose and drive commands a late sample is worthless, so streams
  go over UDP datagrams and the receiver keeps the highest `seq`.
- QUIC/WebTransport was rejected: it needs TLS certificates on a LAN device and
  a userspace QUIC stack on a Jetson Nano costs more CPU than it saves.

### Large stream payloads

Streams carry camera frames as well as poses, so two rules keep a large stream
from costing latency or memory:

- **No fragmented datagrams.** A stream frame goes by UDP only if the
  serialized Frame is at most 1200 bytes, below every common path MTU. Larger
  frames take the WebSocket for that message, in both directions; on Wi-Fi a
  fragmented datagram is lost whenever any fragment is.
- **Latest-only delivery.** On the WebSocket the hub queues at most one unsent
  frame per stream topic for each client and replaces it when a newer one
  arrives; `jbot_client` subscriptions to streams hold only the newest unread
  sample. A slow consumer skips frames instead of falling behind. `state` and
  `command` frames are never dropped or reordered.

### Live depth

The saved RoomPlan layout remains the base map. In tracking mode the iPhone can
optionally sample scene depth at 5 Hz. Its HUD draws translucent range bands, contours and foreground edges
from a 65 × 49 sensor grid. Missing samples and discontinuities are left open.
A visible browser displaying live depth, editing a route or following a shared
route renews `spatial/surface_interest` every two seconds. Hiding the voxel
layer does not disable collision checking for an active preview.
The first renewal turns depth on, so nobody has to reach a phone that is already
mounted.
While depth is enabled, the phone integrates samples locally even offline.
Only a live lease (six seconds) enables publication of `spatial/surface_update`.
Both topics are streams.
Neither the raw depth image nor a mesh is uploaded or persisted by this feature.

The phone packs 5 cm cells into fixed32 keys. Inside a 3 m horizontal radius
of the camera, observations keep their last-seen time without expiring by age.
Outside it, observations expire 30 s after last sighting. Three successive
valid observations with a ray crossing a cell and returning over 10 cm farther
can clear it earlier. Occlusion alone does not erase it. At 12,000 cells,
evict older distant observations before nearby ones, preserving current hits.
This memory is scoped to tracking and room, not persisted across restarts.
Each delta carries only additions
and removals. The phone uses its own newest-only WebSocket queue for this topic,
keeping small deltas and large snapshots on the same transport, separate from
camera samples. A static scene emits an empty revision every ten ticks so loss
of the final patch is observable. On a missing revision or epoch change the viewer
clears its replica and requests a snapshot on the next renewal. The viewer also
expires silent replicas. A snapshot carries at most 48,000 bytes of cell keys.
These are sampled surfaces. Unobserved cells have unknown occupancy.

After relocalizing, the floor the phone sees can lie up to about 10 cm and a
degree or two off the floor of the saved map. The dashboard fits a plane to the
floor cells and moves all cells onto the map's floor before checking routes.
What sticks out less than about 7 to 10 cm, such as a cable, counts as floor.

The on-device detector reads `on_device_max_fps` (default 20, maximum 30).
Remote frame encoding still uses `max_fps` (phone limit 15). Both reduce the
target rate by half when thermal state is serious or critical.

### Clock

Scheduled actions ("start calibration at 14:32:00") and pose timestamps use the
hub clock, the wall clock of the machine running the hub. Clients estimate
their offset with `TimeSync` frames and convert; the robot agent does too, so
the robot's own clock does not matter.

## Drive and calibration

`DriveCommand` carries either a body twist (mapped to wheel duty through
`DriveParams`) or raw wheel duty. A watchdog zeroes the motors when no command
arrives within `command_timeout_ms`; the robot ignores `drive/params` with a
timeout over 2 s, or a `max_duty` outside (0, 1], since any client may publish
them. The watchdog runs on the agent's event loop, and the motor board keeps
its last duty if the agent dies; the systemd unit switches the board off after
any exit, but nothing stops the motors while the agent is alive and frozen.

### Control mode

The robot owns one authoritative mode, published as `control/state` (state,
persisted) and changed through `control/set_mode` and `control/estop`
(commands served by the robot). It applies `drive/command` only from the
senders the mode admits and drops the rest (logged once per sender per mode):

| Mode          | Applies drive/command from | Entered by                                                 |
| ------------- | -------------------------- | ---------------------------------------------------------- |
| `MANUAL`      | dashboard and phone        | agent start, reconnect to the hub, end of calibration, e-stop cleared, `set_mode` |
| `AUTONOMOUS`  | the pilot only (role+name) | `set_mode` from the dashboard or phone; the pilot is the caller unless named |
| `CALIBRATION` | nobody                     | a calibration run starting; `set_mode` is refused meanwhile |
| `ESTOPPED`    | nobody                     | `control/estop` engaged by anyone; cancels calibration       |

Every mode change stops the motors. The e-stop always wins: it latches in the
drive controller, below calibration and the mode logic, until the dashboard or
phone clears it, and the agent adopts an e-stop the hub still retains when it
restarts. Losing the hub stops the motors through the command timeout; after
reconnecting the mode is MANUAL unless e-stopped. The hub keeps the last
`control/state` while the robot is offline; `hub/presence` says whether it is
connected.

### Driving to a tapped place

The dashboard is the pilot. **Go to** plans from the robot's position to the
tapped point against live depth, takes the robot into `AUTONOMOUS` and sends
twists at 20 Hz while following the route (`Navigator` in
`dashboard/src/features/map`). It stands still without a fresh pose or fresh
depth, plans again when something enters the route, and hands the robot back in
`MANUAL` when the trip ends. A goal that is blocked or unseen is approached: the
robot drives to the closest reachable spot, faces the goal, looks, and plans
again. Only the page that planned a route checks and changes it. If the page
closes, the robot's command timeout stops the motors.

A JetBot with a phone on it needs more power to start than to keep moving, so
turns on the spot go in short pulses and a robot that does not start gets a
rising push.

### Calibration

Self-calibration runs on the robot. With the phone mounted, the phone pose is
ground truth: the routine drives short straight segments and in-place spins at
several duty levels, reads `spatial/phone_pose`, and fits per-wheel
speed-per-duty, deadband and effective track width. The spin also yields the
phone's offset from the rotation centre. It is started by the
`calibration/start` command, immediately from the dashboard or at a scheduled
time set on the phone before mounting it.

## Phone

- **Scan:** RoomPlan capture on a shared `ARSession` with LiDAR scene
  reconstruction. Saves the `CapturedRoom` (layout for the minimap and
  dashboard) and the `ARWorldMap` (for relocalization) together.
- **Relocalize:** `ARWorldTrackingConfiguration.initialWorldMap`; the app
  reports `TrackingState` until ARKit matches the map.
- ARKit does not run in the simulator. `PoseSource` has a simulated
  implementation so all UI is developed and tested there.

## Perception pipeline

Perception runs through the sync hub like everything else; there is no second
protocol.

```
REMOTE:     phone ─camera/frame─▶ hub ─▶ inference (role service) ─perception/detections─▶ hub ─▶ subscribers
ON_DEVICE:  phone (Core ML) ─perception/detections─▶ hub ─▶ subscribers
```

- The phone publishes `camera/frame` (stream): an upright JPEG or HEIC with
  intrinsics and the camera pose at capture, sized by `perception/config`.
- `perception/config` (state, persisted) selects the backend (`OFF`,
  `ON_DEVICE`, `REMOTE`), the model, the confidence threshold, the maximum
  inference rate and the frame size and quality. The inference service
  publishes a default only when the hub has none.
- With `REMOTE`, the inference service (`inference/`, a hub client with role
  `service`, normally next to the hub) runs the detector on the newest frame, one at a time off its event
  loop, drops frames rather than lag, and publishes `perception/detections`
  (stream) carrying the frame id and capture time. With `ON_DEVICE` the phone
  runs the same model in Core ML and publishes to the same topic, so consumers
  (dashboard, robot, phone) do not care where inference ran.
- Later consumers (re-identification, a face database, map data) follow the same
  pattern: a new message and topic in `contracts/`, a new subscriber or stage.

## Robot platform constraints

The course image is JetPack 4.5 (Ubuntu 18.04, glibc 2.27, system Python 3.6).
The agent (and, standalone, the hub) does not use the system Python or the
NVIDIA `jetbot` package: uv installs its own CPython 3.12, and every runtime
dependency of `robot/`, `hub/` and `pylib/` must ship a `manylinux2014_aarch64`
wheel or be pure Python. Motors are driven directly over I2C.

## Generated code is committed

So that Xcode, Vite and the robot need no protobuf toolchain to build. CI runs
`just gen-check` to catch drift.

### Route preview

The dashboard plans in the saved room's XZ plane, in metres. The editor's
clearance is the distance from the rotation centre to the farthest part of
the loaded robot plus a margin. The initial 20 cm is an example. The planner
checks the floor and inflated obstacles, searches a bounded visibility graph,
and checks the sampled curves again. A tight bend may require a pivot. This
does not verify turning dynamics, moving obstacles or doorway clearance.

Each edit replaces the non-persistent state on `spatial/route_preview` with
the room ID, body width and length, clearance, up to 24 waypoints and up to 512 path vertices. The
dashboard publishes both lists. The hub does not plan from raw waypoints.
The phone uses local pose and camera geometry to project the preview.
Clearing publishes the room ID with empty lists. No drive command consumes it.

The blue ribbon is the width of the chassis swept along the centreline.
The safety envelope is wider. For a centred pivot the radius is half the
diagonal of the loaded body plus the selected margin. A sample 18 × 24 cm
body and 5 cm margin yield a 20 cm radius. For an offset axle, enter twice
the maximum overhang from the pivot along each axis. This bounds all four
corners through turns, including rotations in place, but can reject a narrow
passage that an orientation-aware planner could traverse.

The browser renders observed cells as instanced 5 cm boxes. Ground samples
within 5 cm of the floor use flat tiles, possible obstacles up to 52.5 cm use
warm colours, and higher structure uses cooler colours. An absent 10 cm floor
bin marks a segment unknown. Nearby observations can be arbitrarily old.
Stream freshness does not establish individual cell freshness. No overlap in sampled data is not proof of free space.

A new conflict triggers bounded eight-neighbour A* in a Web Worker on an
8 cm lattice with a 12,000 node budget. A 25 cm spatial index retains the
individual occupied columns. Edge, shortcut and smoothed path tests include
half a voxel diagonal. The UI rechecks the worker result against the newest
surface before publishing. User waypoints stay fixed. If no path is found,
`no_route` withdraws the polyline and preserves the waypoints for retries.

Changes are published over `spatial/route_preview`. A nonzero `depth_check`
identifies the checked version. The browser echoes it as `active_check` on
its interest stream so the phone can distinguish retained geometry from a
live check without retransmitting the route every frame. Silent surface
replicas expire after 5.5 seconds. After five seconds without a matching
renewal, the phone labels the retained preview as map-only. Planning requires
a visible dashboard and for voxel checking the phone must enable Depth.
The drive agent never follows a preview.

### Wheel response

The robot compares applied duty and tracked phone motion to the calibrated
model during steady forward travel. It publishes robust per-wheel ratios and
spread on `calibration/observation`. Zero windows invalidates the reading.
Both clients expire readings after 30 seconds and hide old sessions. Robot state
combines live presence, control mode, calibration phase and wheel outputs.
Direction describes applied duty, so a stuck wheel can still read Forward.

The retained `drive/params.adaptive_trim` preference defaults to off. Turning
it on does not initiate a calibration or produce any command. The robot uses
at least five steady windows. With median absolute deviation at most 2% and
a consistent 2–8% mismatch across the last three windows, the faster wheel
can have up to 4% of its above-deadband output removed after saturation.
This affects subsequent straight forward twists only. It cannot increase
either duty, refresh a command timeout, or change a stored model or RL policy.
Expected travel integrates applied wheel output so existing trim does not
appear as a change of traction. The lease expires locally after 1.5 seconds.
Tracking discontinuities, room changes, mode, mount and model changes discard
old evidence. At 8% or larger sustained model or side-to-side deviation with
spread at most 4%, the robot sends `check_calibration` for a nonblocking
inspection prompt. No automatic test motion follows.

A confirmed full calibration fits and saves the drive model and phone mount
using the existing persistent state topics. Temporary trim is never written
into the fitted parameters. The system retains the current model only.

### Saved plans and live search

The phone publishes a compact retained `spatial/room_library` snapshot when
its local records change or the hub reconnects. The existing
`spatial/room_map` remains the active localization frame. Only layout
geometry, object types and section centers leave the phone on these topics.
A failed library read preserves the previous snapshot. A valid empty snapshot
clears the picker. The dashboard falls back to the active room only if no
library has arrived. Browsing a scan never switches the phone's active map.

The dashboard publishes `spatial/map_annotations` on explicit save. Each
override set is keyed by room ID and original scan timestamp. Surface,
object and section keys index immutable scan arrays. Custom rectangle
centers and dimensions are in metres in the map XZ plane. Keep the stored
ordering stable across renames and legacy imports. The editor and search
use the same SVG renderer. Neither annotations nor estimated semantic
boundaries are navigation constraints.

The library and annotations are whole retained states. Geometry is never
republished for annotation edits or pose changes. Annotation drafts detect
changes already received from another editor. Simultaneous publishes can
still overwrite each other. The publishing client's immediate local update
does not acknowledge a durable write. Removed scan annotations are retained
but never applied to another revision.

With depth enabled, the phone joins detections with their capture-time
geometry and emits `perception/located_detections` at most about 3 Hz.
Search subscribes to positions only for an active room and online phone.
Recent observations are session-local, limited to 60 seconds and 100 items.
The remote thumbnail option consumes the existing camera stream only while
visible, buffers up to 24 compressed frames, 4 MiB or 2 seconds, and joins
on both frame ID and capture timestamp. At most one decode runs at once.
Thumbnails and dynamic positions are never saved in map annotations.
