# JBot

iPhone-guided JetBot: the phone scans the room, relocalizes in it and steers;
the robot runs the motors; a sync hub on your Mac or server connects them, the
web dashboard and object detection.

## Getting started

Requires macOS with Xcode 27 and [mise](https://mise.jdx.dev).

```bash
mise install
just setup
just up               # hub on :8765 (dashboard at /) and inference; prints the access token and dashboard URL
just robot-dev        # robot agent with simulated motors, finds the hub over mDNS
just robot-sim-phone  # simulated phone pose for the dashboard and calibration
just dashboard-dev    # dashboard with hot reload
open ios/JBot.xcodeproj
```

The hub requires an access token, created in `hub/var/token` on the first
`just up`. `just` recipes on the same machine use it automatically. Open the
dashboard through the URL the hub prints (it carries the token in `#token=`),
paste the token into the phone under Settings > Hub > Access Token, and
`just robot-deploy` installs it on the JetBot. The token travels unencrypted
on the LAN; see "Access control" in [docs/architecture.md](docs/architecture.md).

To install the phone app without Xcode, sideload the IPA from Releases with
AltStore: [docs/install-iphone.md](docs/install-iphone.md) (Chinese). The
printable phone mount is in [mechanical/](mechanical/README.md).

See [AGENTS.md](AGENTS.md) for how the repository is organised and
[docs/architecture.md](docs/architecture.md) for the design.

## Licence

[AGPL-3.0](LICENSE). The app and the inference service include Ultralytics
YOLO26, which is AGPL-3.0.
