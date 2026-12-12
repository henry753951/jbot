# hub

`jbot-hub`: the sync hub. Routes topics between clients, keeps retained state
(persisting `persist: true` topics), relays command calls to the client that
serves them, publishes `hub/presence`, advertises itself over mDNS and serves
the built dashboard. It owns no robot behaviour: the motors and every safety
rule live in the robot agent (`../robot`). Python 3.12, uv. Read the root
`AGENTS.md` and `docs/architecture.md` first.

Normally it runs on the owner's Mac or server (`just up`); in standalone mode it
runs on the JetBot next to the agent, so its dependencies follow the robot's
wheel rule (see `../robot/AGENTS.md`, "Platform constraint").

## Modules

| Module                    | What                                                                                     |
| ------------------------- | ---------------------------------------------------------------------------------------- |
| `src/jbot_hub/sync/`      | `Hub`: Frame protocol, routing, sender stamping, call relay, presence, retained and persisted state (`store.py`), hub clock |
| `src/jbot_hub/transport/` | Network adapters: sync WebSocket (`ws.py`), UDP stream channel (`udp.py`)                |
| `src/jbot_hub/discovery.py` | mDNS advertisement (`_jbot._tcp`, TXT `path` and `udp`)                                |
| `src/jbot_hub/app.py`     | Composition root and `jbot-hub` CLI; the only place that wires modules                   |

Dependency rule, enforced by import-linter (`uv run lint-imports`): `app` on
top; `transport` and `discovery` below it; `sync` at the bottom. The hub keeps
its own server-side protocol code and never imports `jbot_client`; generated
types (`jbot.topics`, `jbot.v1.*_pb2`) come from `../pylib` (`jbot-sdk`).

## Use what exists

| Need                                        | Use                                                                    |
| ------------------------------------------- | ---------------------------------------------------------------------- |
| Attach a new transport                      | `hub.connect(send)` returns a `Session` (`receive`, `close`); `send(frame, stream)` may drop an unsent older frame of the same stream topic, as `transport/ws.py` does |
| Carry streams over datagrams                | `hub.open_datagrams(port, send_to)` returns a `DatagramChannel`; see `transport/udp.py`. Stream frames over `MAX_DATAGRAM_BYTES` take the session instead |
| Read the current value of a state topic     | `hub.retained(topics.X)`                                               |
| A timestamp in the hub time base            | `hub_now_ns()` in `src/jbot_hub/sync/clock.py`                         |
| Know who sent a frame                       | `Publish.sender` / `Call.sender`, stamped by the hub from the session's Hello; never trust what a client wrote there |
| Who is online                               | the `hub/presence` topic, published by `Hub` on Hello, disconnect and round-trip reports |
| A hub-owned topic                           | `owner: hub` in `contracts/topics/`, published from `Hub` itself; the hub serves no commands |
| Advertise or find the hub                   | `advertised(...)` in `discovery.py`; clients use `jbot_client.discover_hub` |
| A real hub on a socket in tests             | the `hub_url` fixture in `tests/conftest.py`                           |

## Command routing

A client that serves a command topic sends `Serve` after Hello (and after every
reconnect); only the topic's owner role may. The hub forwards each `Call` to
the newest connection serving that topic under a call id of its own, stamped
with the caller, and relays the `Reply`. A call nobody serves, or whose server
disconnects before replying, gets `ok=false` from the hub.

## Run and test

- `just hub-dev` runs the hub on `:8765` (`/sync` WebSocket and UDP streams on
  the same port number; `../dashboard/dist` at `/` when built) and advertises
  it as "JBot hub on <host>" (`--name`). Persisted state goes to `var/state/`
  (`--state-dir`). `--udp-port` moves UDP, `--udp-port 0` turns it off.
- `just up` is the server-side entry point: builds the dashboard, then runs the
  hub and the inference service with prefixed logs; Ctrl-C stops both.
- `just hub-check` runs ruff format, ruff check, pyright (strict on `src`),
  import-linter and pytest. The tests drive `Hub` through sessions and the app
  over real sockets, including a loopback mDNS round trip with `jbot_client`.
