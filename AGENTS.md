# JBot

A JetBot driven by an iPhone mounted on it. The phone owns perception and
decisions (ARKit room scan, relocalization, pose). The robot runs a thin agent
that owns the motors and every safety rule. The sync hub runs on the owner's
Mac or server (or, standalone, on the robot) and everything dials in to it. A
web dashboard gives remote control while the phone is strapped to the robot. An
inference service next to the hub runs object detection on the camera frames.

```
iPhone app ──┐                                 ┌── robot agent (JetBot) ── motors (I2C)
dashboard  ──┼── sync hub (server) ────────────┤
             │   WebSocket / UDP, mDNS          └── inference (server)
             └── persisted state, dashboard files
```

| Path         | What                                                                          | Stack                                 |
| ------------ | ----------------------------------------------------------------------------- | ------------------------------------- |
| `contracts/` | Messages and topics shared by everyone                                        | Protobuf, buf, `topics/*.yaml`        |
| `pylib/`     | `jbot-sdk`: generated Python contracts and the async hub client `jbot_client` | Python 3.12, uv, websockets           |
| `hub/`       | Sync hub: routing, retained state, presence, mDNS, serves the dashboard       | Python 3.12, uv, Starlette, zeroconf  |
| `robot/`     | Robot agent: motors, drive safety, control mode, calibration; phone sims      | Python 3.12, uv                       |
| `inference/` | Remote object detection service (YOLO26)                                      | Python 3.12, uv, Ultralytics, PyTorch |
| `ios/`       | Phone app                                                                     | Swift 6, SwiftUI, ARKit, RoomPlan     |
| `dashboard/` | Web dashboard, served by the hub                                              | React 19, Vite, Astryx, three.js      |
| `mechanical/` | Printable phone mount                                                        | FreeCAD Python                        |
| `tools/`     | Code generators                                                               | Python scripts run with `uv run`      |
| `docs/`      | Architecture and decision records                                             |                                       |

Each package has its own `AGENTS.md`. Read the root one and the one for the
package you are changing. `docs/architecture.md` explains the design.

## Commands

`just` lists everything. The ones you need:

- `just setup` once after cloning
- `just gen` after any change under `contracts/`
- `just fmt` to format (ruff, swiftformat, prettier); `just lint` for the fast checks
- `just check` before every push; CI runs the same thing, except that it only
  builds the iOS tests and cannot run them
- `just up` runs the server side (dashboard build, hub, inference);
  `just robot-dev`, `just robot-sim-phone` and `just robot-sim-camera --images
  DIR` add a simulated robot and phone, found over mDNS
- `just robot-deploy USER@HOST` installs the agent (and the hub, for
  standalone mode) on a JetBot

## Rules

1. **Data that crosses a process boundary is a topic.** Add the message to
   `contracts/proto/jbot/v1/`, declare the topic in `contracts/topics/`, run
   `just gen`, then use the generated type through the package's sync client.
   No hand-written copies of message types, no extra HTTP endpoints, no extra
   sockets, no JSON side channels. If a topic kind does not fit your case, raise
   it in the PR instead of working around the hub.
2. **Look before you build.** Every package `AGENTS.md` has a "Use what exists"
   table. If what you need is there, use it. If it is nearly there, extend it in
   place. Add the new shared piece to the table in the same PR.
3. **Respect module boundaries.** Features depend on shared modules, never on
   each other. The build enforces this (SwiftPM targets, import-linter, ESLint);
   a boundary error means the design needs a shared home for the code, not a
   lint exception.
4. **One concern per PR, one package per PR** (plus `contracts/` when needed).
   A contract change lands first in its own PR when more than one package
   consumes it.
5. **Never edit generated code.** It lives in `pylib/gen/`,
   `dashboard/src/gen/` and `ios/.../JBotContracts/Generated/`. On merge
   conflicts there, run `just gen`.
6. **Hardware stays behind an interface.** Motors, ARKit and the network all
   have a simulated implementation so every package runs on a laptop and in the
   iOS simulator. New hardware code ships with its simulated counterpart.

## Code style

Write what a careful engineer on the team would write.

- Build what the task needs. No speculative options, config flags, base classes
  or "manager" layers for a single implementation.
- Names carry the meaning. Comments explain why, not what; no comments that
  restate the code, narrate the change, or mark sections. A doc comment on a
  public type or function is worth writing when it states a contract the
  signature cannot: units, coordinate frame, ownership, failure behaviour.
- Handle errors where something useful can be done with them. Do not wrap code
  in catch-all handlers that log and continue.
- Delete code instead of commenting it out. No TODO without an issue link.
- Tests assert behaviour through public interfaces. No tests that restate the
  implementation or only exercise mocks.
- Formatting and lint are whatever the package tooling says; do not argue with
  it in code review.

## Git

- Branch from `main`: `feat/…`, `fix/…`, `chore/…`. Rebase, do not merge `main`
  into your branch.
- Conventional Commits, scoped by package: `feat(ios): minimap heading arrow`.
- Keep PRs under ~400 changed lines excluding generated code. Split otherwise.
- Say in the PR what you verified and on what (simulator, real phone, real
  robot). Unverified hardware behaviour must be stated, not implied.

## Safety

The robot moves. Drive code keeps the command timeout (motors stop when
commands stop arriving), and nothing may bypass `DriveParams.max_duty` or the
e-stop latch. These rules live in the robot agent and must hold with the hub
and the network gone; never move them to the hub or another client.
