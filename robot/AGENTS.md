# robot

`jbot-robot`: the robot agent on the JetBot. Drives the motors, keeps every
safety rule local (command timeout, `max_duty`, e-stop latch), owns the control
mode and runs calibration. It is a hub client: it dials out to the hub with
`jbot_client.HubClient` as `ROLE_ROBOT` and must keep the robot safe with the
network gone. Python 3.12 managed by uv. Read the root `AGENTS.md` first.

## Modules

| Module                         | What                                                                  |
| ------------------------------ | --------------------------------------------------------------------- |
| `src/jbot_robot/hardware/`     | `Motors` interface, PCA9685 Motor HAT driver (`motor_hat.py`), simulated motors |
| `src/jbot_robot/drive/`        | Kinematics and `DriveController`: `max_duty`, command timeout, e-stop latch, exclusive control. No network |
| `src/jbot_robot/control.py`    | `Control`: control mode, drive/command admission by sender, control/set_mode and control/estop |
| `src/jbot_robot/calibration/`  | Self-calibration: command handling (`service.py`), test motions (`motions.py`), pure estimators (`fit.py`) |
| `src/jbot_robot/publishing.py` | `LatestPublisher`: publish the newest value from sync code            |
| `src/jbot_robot/agent.py`      | Composition root and `jbot-robot` CLI; the only place that wires modules |
| `src/jbot_robot/sim/`          | Dev-only stand-ins for the phone, separate hub clients: `jbot-sim-phone` (simulated robot + pose, `phone.py`, `plant.py`) and `jbot-sim-camera` (`camera.py`) |

Dependency rule, enforced by import-linter (`uv run lint-imports`): `agent` on
top, then `calibration`, `control`, `drive`, with `publishing` and `hardware`
at the bottom. `calibration` moves the robot only through `control`. `drive`
and `hardware` never import `jbot_client`: the safety rules must not depend on
the network. `hardware` imports nothing from the project, not even `jbot`.
`sim` imports no agent module and the agent never imports `sim`.

## Control mode

`Control` publishes `control/state` and applies `drive/command` only from the
senders the mode admits, using the sender the hub stamps on every Publish:

| Mode          | drive/command applied from | Entered by                                      |
| ------------- | -------------------------- | ----------------------------------------------- |
| `MANUAL`      | dashboard and phone        | start, reconnect, end of calibration, clearing the e-stop, `control/set_mode` |
| `AUTONOMOUS`  | the pilot (role + name)    | `control/set_mode` from the dashboard or phone; pilot defaults to the caller |
| `CALIBRATION` | nobody                     | a calibration run starting                      |
| `ESTOPPED`    | nobody                     | `control/estop` engaged, by anyone              |

Every mode change stops the motors. The e-stop latches in `DriveController`
(nothing moves the motors, calibration included) until the dashboard or phone
clears it; the agent adopts an e-stop retained by the hub when it starts.
Dropped commands are logged once per sender per mode.

## Use what exists

| Need                                        | Use                                                      |
| ------------------------------------------- | -------------------------------------------------------- |
| Talk to the hub                             | the agent's `HubClient` (see `../pylib/AGENTS.md`)       |
| Serve a command topic                       | `await hub.serve(topics.X, handler)`; raise `CallError` to refuse |
| Publish from sync code (timers, context managers) | `LatestPublisher(hub, topics.X).put(msg)`, with `run()` in a task |
| Know who sent a message                     | `hub.deliveries(topics.X)` yields `Delivery(message, sender)` |
| Whether a sender may drive now              | `control.admits(sender)`                                 |
| Twist to wheel duty, enforce `max_duty`     | `twist_to_duty`, `limit_duty` in `src/jbot_robot/drive/kinematics.py` |
| Opt-in straight-line balancing | `WheelObserver` checks consistency, `Control.set_trim` leases a reduction to `DriveController` for 1.5 s. Only forward straight twists qualify. Never change persisted gains or initiate calibration. |
| Passive wheel response estimates | `WheelObserver` in `calibration/observer.py`, published on `calibration/observation` |
| The wheel model (deadband, m/s per duty)    | `wheel_speed` in `src/jbot_robot/drive/kinematics.py`    |
| Move the robot with nothing else interfering | `with control.calibrating() as apply:` (still `max_duty`, the timeout and the e-stop) |
| Motors in code and tests                    | `Motors`, `SimulatedMotors`, `MotorHat` in `src/jbot_robot/hardware/` |
| Default drive model                         | `DEFAULT_PARAMS` in `src/jbot_robot/drive/controller.py` |
| A phone in tests or on a laptop             | `SimPhone` + `Plant` in `src/jbot_robot/sim/`; `just robot-sim-phone` |
| Camera frames without a phone               | `just robot-sim-camera --images DIR` (or `--video`, `--webcam`) |
| A real hub in tests (stoppable)             | `hub_server` / `hub_url` fixtures and `HubServer` in `tests/conftest.py` |
| The agent in tests                          | `robot_agent(url, motors)` in `tests/conftest.py`        |
| Time-driven async tests that run instantly  | the `run_virtual` fixture in `tests/conftest.py`         |

## Run and test

- `just hub-dev` (or `just up`) in one terminal, then `just robot-dev`: the
  agent with simulated motors. It finds the hub over mDNS; `--hub
  ws://HOST:8765/sync` skips discovery. The `just` recipes here pass the
  token in `../hub/var/token` (`JBOT_HUB_TOKEN` overrides it; `--token` too).
- One robot agent per hub. It is named after its host (`--name`); while one
  serves the hub, a second one with another name is refused and exits with
  "another robot '…' is already connected to this hub" (exit status 1).
  The same name reconnecting takes over its old connection.
- `just robot-sim-phone` stands in for the phone: it follows the applied duty
  (`drive/state`) through a hidden drive model and streams
  `spatial/phone_pose`. Start calibration from the dashboard to watch it fit
  that model (about 35 s). Leave it off when a real phone is connected.
- `just robot-sim-camera --images DIR` (or `--video FILE`, `--webcam 0`)
  stands in for the phone camera: it publishes `camera/frame` shaped by
  `perception/config` and logs the `perception/detections` that come back.
  It needs OpenCV, a dev dependency, so it does not run on the robot.
- `just robot-check` runs ruff format, ruff check, pyright (strict on `src`),
  import-linter and pytest. The tests run the real hub (`jbot-hub`, a dev
  dependency) on loopback sockets; calibration runs on a virtual clock.

## Platform constraint

The robot is aarch64 Ubuntu 18.04 (glibc 2.27). Every runtime dependency must
ship a `manylinux2014_aarch64` wheel or be pure Python. Check before adding one,
here and in `../hub` (standalone mode runs it on the robot):

```bash
uv pip install --dry-run --only-binary :all: --python-version 3.12 \
  --python-platform aarch64-manylinux_2_17 --target /tmp/jbot-dry ../pylib . <deps>
```

The same holds for `jbot-sdk`'s dependencies in `../pylib`. Dev-only
dependencies (OpenCV for `jbot-sim-camera`) are exempt.

## Deploy

Steps 2 to 4 are verified on a JetBot with JetPack 4.5; the systemd units
(step 5) and standalone mode are not. Self-calibration ran on it but its fit was
rejected (32 % residual); until that is solved, measure `drive/params` by hand.

1. Install uv on the robot: `curl -LsSf https://astral.sh/uv/install.sh | sh`.
   On glibc 2.27 the installer picks the static musl build of uv; that is
   expected. Check the Python it installs is a glibc one:
   `uv run --no-dev python -c "import platform; print(platform.libc_ver())"`.
2. From the repo root on your laptop: `just robot-deploy jetbot@<robot>`. It
   rsyncs `pylib/`, `hub/`, `robot/` (and `dashboard/dist/` if built) to
   `~/jbot/` and runs `uv sync --no-dev --locked` for the agent and the hub.
   `var/` on the robot is left alone. It also writes this checkout's hub
   token (`hub/var/token`, created if missing) to `~/jbot/hub-token.env`
   (0600), which both systemd units read as `JBOT_HUB_TOKEN`. Run it again
   after changing the token.
3. I2C access: `sudo usermod -aG i2c $USER`, log in again, then
   `i2cdetect -y -r 1` must show `60`. Stop any notebook or service that
   created a `jetbot.Robot()`; two processes on the board fight.
4. Try it by hand: `~/jbot/robot/.venv/bin/jbot-robot`. Without `--sim` it
   exits with an error if the board does not answer. If a wheel turns the
   wrong way use `--invert-left`/`--invert-right`; `--left-motor`,
   `--right-motor`, `--i2c-bus` and `--motor-address` cover other wiring.
5. Run it as a service (`deploy/jbot-robot@.service`, restarts always, finds
   the hub over mDNS; after any exit, crash included, it switches every
   motor board output off with `i2cset`):

   ```bash
   sudo cp ~/jbot/robot/deploy/*.service /etc/systemd/system/
   sudo systemctl daemon-reload
   sudo systemctl enable --now jbot-robot@$USER
   journalctl -u jbot-robot@$USER -f
   ```

   `--hub auto` takes the first hub that requires a token and accepts the
   robot's, so it does not join another team's hub or an open one. It offers
   the token to every hub that requires one; to avoid that, or a fake hub
   that accepts anything, pin yours (`Environment=JBOT_HUB=ws://HOST:8765/sync`,
   as for standalone below). The agent exits when the hub refuses it (wrong
   token, another agent already connected); systemd restarts it every 2 s,
   so the journal shows why.

**Standalone** (no server): also run the hub on the robot and point the agent at
it directly, so it works without Wi-Fi or mDNS:

```bash
sudo systemctl enable --now jbot-hub@$USER
sudo systemctl edit jbot-robot@$USER   # add: [Service]  Environment=JBOT_HUB=ws://127.0.0.1:8765/sync
sudo systemctl restart jbot-robot@$USER
```

The dashboard is then at `http://<robot>:8765/` and persisted state in
`~/jbot/hub/var/state/`.
