# pylib

`jbot-sdk`: what every Python package needs to talk to the hub. The generated
contracts and an async client. Python 3.12, uv. Read the root `AGENTS.md` first.

It runs on the robot too, so its runtime dependencies follow the robot's wheel
rule (see `robot/AGENTS.md`, "Platform constraint"). Heavy or platform-specific
dependencies belong in the package that needs them, never here.

## Modules

| Module              | What                                                                       |
| ------------------- | -------------------------------------------------------------------------- |
| `gen/jbot/`         | Generated protobuf types (`jbot.v1.*_pb2`) and topic registry (`jbot.topics`). Never edit; `just gen` |
| `src/jbot_client/`  | `HubClient` (`client.py`): connection, reconnects, typed publish/subscribe/call/serve; `HubClock` (`clock.py`); hub discovery over mDNS (`discovery.py`) |

Other packages depend on it through a uv path source, editable:

```toml
[tool.uv.sources]
jbot-sdk = { path = "../pylib", editable = true }
```

## Use what exists

| Need                                      | Use                                                                 |
| ----------------------------------------- | ------------------------------------------------------------------- |
| Find the hub                              | `url = await resolve_hub(args.hub)`: `"auto"` (`AUTO`, the CLI default) discovers it, a `ws://` URL is used as given; raises `HubNotFoundError` with a hint |
| Every hub on the network                  | `async for hub in browse_hubs()` (`AdvertisedHub(name, url)`)       |
| Connect to the hub as a role              | `async with HubClient(url, ROLE_X, "name") as hub:`; `await hub.wait_connected()` if you must |
| React to (re)connects and losses          | `await hub.wait_connected()` / `await hub.wait_disconnected()`      |
| Publish                                   | `await hub.publish(topics.X, msg)`; streams are dropped while offline, state waits |
| React to a topic                          | `async for msg in hub.subscribe(topics.X)`; streams latest-only, state every value |
| Know who published each message           | `async for d in hub.deliveries(topics.X)`: `d.message`, `d.sender` (role and name, stamped by the hub) |
| Read a state topic once                   | `await hub.retained(topics.X)` (None when the hub has none)          |
| Call a command topic                      | `await hub.call(topics.X, msg)`; raises `CallError`, `HubDisconnectedError` |
| Serve a command topic your role owns      | `await hub.serve(topics.X, handler)`; `handler(msg, caller)` raises `CallError` to refuse |
| A timestamp in the hub time base          | `hub.clock.now_ns()`                                                |
| Whether small streams go by UDP           | `hub.datagrams`; frames over `MAX_DATAGRAM_BYTES` always take the WebSocket |

`HubClient` reconnects with backoff on its own and renews subscriptions and
served commands. A
subscription survives a cancelled wait (`asyncio.timeout` around `anext`) and
ends when nothing references it. The hub does not echo a publish to its
sender; for state topics the client applies its own publishes locally, so
`retained` and state subscriptions include them (with this client as the
sender). Its TimeSync requests report the best round trip so far, which the
hub shows in `hub/presence`.

## Check

`just pylib-check` (ruff format, ruff check, pyright strict on `src`, pytest).
The tests run the client against a scripted hub in `tests/fake_hub.py` and
discovery against a real mDNS advertisement on loopback; the real hub exercises
the client in `hub/`, `robot/` and `inference/` tests.
