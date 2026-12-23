# One entry point for humans, agents and CI. `just` lists every recipe.

# The hub's access token for this checkout: created by `just up` or `just hub-dev`, gitignored.
hub_token_file := justfile_directory() / "hub/var/token"

# Hub clients started from here present that token, unless JBOT_HUB_TOKEN is set (even empty).
with_token := 'JBOT_HUB_TOKEN="${JBOT_HUB_TOKEN-$(cat "' + hub_token_file + '" 2>/dev/null)}"'

default:
    @just --list

# Print the hub access token, creating a random one on first use (readable by you only).
_hub-token:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ ! -s "{{hub_token_file}}" ]]; then
        mkdir -p "$(dirname "{{hub_token_file}}")"
        (umask 077 && openssl rand -hex 16 > "{{hub_token_file}}")
    fi
    cat "{{hub_token_file}}"

# Install toolchains and dependencies for all packages.
setup:
    mise install
    cd pylib && uv sync
    cd hub && uv sync
    cd robot && uv sync
    cd inference && uv sync
    cd dashboard && bun install
    just ios-project

# Regenerate code from contracts/ for all platforms.
gen:
    cd contracts && buf lint && buf generate
    uv run tools/gen_topics.py

# Fail when generated code is out of date with contracts/.
# `git status` rather than `git diff`: a new generated file that is not committed is drift too.
gen-check: gen
    #!/usr/bin/env bash
    set -euo pipefail
    generated=(pylib/gen dashboard/src/gen ios/Packages/JBotKit/Sources/JBotContracts/Generated)
    if [[ -n "$(git status --porcelain -- "${generated[@]}")" ]]; then
        git status --short -- "${generated[@]}"
        git diff -- "${generated[@]}"
        echo "generated code is out of date with contracts/: run just gen and commit the result" >&2
        exit 1
    fi

# Run the hub on :8765 (/sync, UDP, dashboard at /), advertised, requiring the token in hub/var/token; `--no-advertise` for scratch hubs, `JBOT_HUB_TOKEN= just hub-dev` runs it open.
hub-dev *args:
    #!/usr/bin/env bash
    set -euo pipefail
    export JBOT_HUB_TOKEN="${JBOT_HUB_TOKEN-$(just _hub-token)}"
    cd hub && exec uv run jbot-hub {{args}}

hub-check:
    cd hub && uv run ruff format --check && uv run ruff check && uv run pyright && uv run lint-imports && uv run pytest -q

# Server side in one terminal: build the dashboard, run the hub (token in hub/var/token, created on first run) and inference with prefixed logs; Ctrl-C stops both.
up *inference_args:
    #!/usr/bin/env bash
    set -uo pipefail
    (cd dashboard && bun run build) || exit 1
    export JBOT_HUB_TOKEN="${JBOT_HUB_TOKEN-$(just _hub-token)}" || exit 1
    echo "just recipes on this machine (robot-dev, robot-sim-*, inference-dev) read the token from hub/var/token"
    export PYTHONUNBUFFERED=1
    prefixed() { awk -v tag="$1" '{ printf "%-9s | %s\n", tag, $0; fflush() }'; }
    # Background jobs of a script ignore Ctrl-C; this trap stops them once, gracefully.
    trap 'trap - INT TERM; kill $(jobs -p) 2>/dev/null; wait' INT TERM
    (cd hub && exec uv run jbot-hub) 2>&1 | prefixed hub &
    (cd inference && exec uv run jbot-inference --hub ws://127.0.0.1:8765/sync {{inference_args}}) 2>&1 | prefixed inference &
    wait

# Run the robot agent with simulated motors; it finds the hub over mDNS (or pass --hub ws://HOST:8765/sync).
robot-dev *args:
    cd robot && {{with_token}} uv run jbot-robot --sim {{args}}

# Stand in for the phone: stream a simulated robot's pose, following the agent's applied duty.
robot-sim-phone *args:
    cd robot && {{with_token}} uv run jbot-sim-phone {{args}}

# Stand in for the phone camera (--images DIR, --video FILE or --webcam 0); logs detections that come back.
robot-sim-camera *args:
    cd robot && {{with_token}} uv run jbot-sim-camera {{args}}

robot-check:
    cd robot && uv run ruff format --check && uv run ruff check && uv run pyright && uv run lint-imports && uv run pytest -q

# Copy the agent, the hub (for standalone mode) and the hub token (~/jbot/hub-token.env, 0600) to a JetBot and install them, e.g. `just robot-deploy jetbot@jetbot.local`.
robot-deploy host:
    #!/usr/bin/env bash
    set -euo pipefail
    token=$(just _hub-token)
    excludes=(--exclude .venv --exclude var --exclude tests --exclude __pycache__ --exclude .pytest_cache --exclude .ruff_cache --exclude .import_linter_cache)
    ssh {{host}} 'mkdir -p jbot/dashboard'
    for package in pylib hub robot; do
        rsync -az --delete "${excludes[@]}" "$package/" "{{host}}:jbot/$package/"
    done
    if [[ -d dashboard/dist ]]; then
        rsync -az --delete dashboard/dist/ "{{host}}:jbot/dashboard/dist/"
    fi
    ssh {{host}} 'umask 077 && cat > jbot/hub-token.env && chmod 600 jbot/hub-token.env' <<<"JBOT_HUB_TOKEN=$token"
    ssh {{host}} 'export PATH="$HOME/.local/bin:$PATH" && cd jbot/robot && uv sync --no-dev --locked && cd ../hub && uv sync --no-dev --locked'

pylib-check:
    cd pylib && uv run ruff format --check && uv run ruff check && uv run pyright && uv run pytest -q

# Run remote object detection against the hub (found over mDNS), e.g. `just inference-dev --track`.
inference-dev *args:
    cd inference && {{with_token}} uv run jbot-inference {{args}}

inference-check:
    cd inference && uv run ruff format --check && uv run ruff check && uv run pyright && uv run pytest -q

dashboard-dev:
    cd dashboard && bun run dev

dashboard-check:
    cd dashboard && bun run check

# Generate ios/JBot.xcodeproj from ios/project.yml.
ios-project:
    cd ios && xcodegen generate --quiet

# Lint and build the app and its tests without running them.
ios-build-check: ios-project
    cd ios && swiftformat --lint .
    cd ios && xcodebuild build-for-testing -project JBot.xcodeproj -scheme JBot -destination "generic/platform=iOS Simulator" ARCHS=arm64 -quiet

# Lint, build the app and run the JBotKit tests on an available iPhone simulator.
ios-check: ios-project
    #!/usr/bin/env bash
    set -euo pipefail
    cd ios
    swiftformat --lint .
    devices=$(xcrun simctl list devices available)
    device=$(grep -m1 -E '^ +iPhone [0-9]+ Pro \(' <<<"$devices" || grep -m1 -E '^ +iPhone' <<<"$devices")
    simulator=$(grep -oE '[0-9A-F-]{36}' <<<"$device")
    xcodebuild test -project JBot.xcodeproj -scheme JBot -destination "platform=iOS Simulator,id=$simulator" -quiet

# Format every package in place (ruff, swiftformat, prettier).
fmt:
    cd pylib && uv run ruff format && uv run ruff check --fix
    cd hub && uv run ruff format && uv run ruff check --fix
    cd robot && uv run ruff format && uv run ruff check --fix
    cd inference && uv run ruff format && uv run ruff check --fix
    cd ios && swiftformat .
    cd dashboard && bun run format && bun run lint --fix

# Lint and format checks only, no tests or builds.
lint:
    cd pylib && uv run ruff format --check && uv run ruff check && uv run pyright
    cd hub && uv run ruff format --check && uv run ruff check && uv run pyright && uv run lint-imports
    cd robot && uv run ruff format --check && uv run ruff check && uv run pyright && uv run lint-imports
    cd inference && uv run ruff format --check && uv run ruff check && uv run pyright
    cd ios && swiftformat --lint .
    cd dashboard && bun run typecheck && bun run lint && bunx prettier --check .

# Everything a pull request must pass.
check: gen-check pylib-check hub-check robot-check inference-check dashboard-check ios-check
