# JBot

iPhone-guided JetBot: the phone scans the room, relocalizes in it and steers;
the robot runs the motors; a sync hub on your Mac or server connects them, the
web dashboard and object detection.

## Getting started

Requires macOS with Xcode 27 and [mise](https://mise.jdx.dev).

```bash
mise install
just setup
just up               # hub on :8765 (dashboard at /) and inference
just robot-dev        # robot agent with simulated motors, finds the hub over mDNS
just robot-sim-phone  # simulated phone pose for the dashboard and calibration
just dashboard-dev    # dashboard with hot reload
open ios/JBot.xcodeproj
```

See [AGENTS.md](AGENTS.md) for how the repository is organised and
[docs/architecture.md](docs/architecture.md) for the design.
