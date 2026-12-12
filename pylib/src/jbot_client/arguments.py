"""The `--hub` and `--token` options every hub client CLI takes."""

import argparse
import os

from jbot_client.discovery import AUTO


def add_hub_arguments(parser: argparse.ArgumentParser) -> None:
    """Add `--hub` (default AUTO) and `--token` (default $JBOT_HUB_TOKEN, else none)."""
    parser.add_argument(
        "--hub",
        default=AUTO,
        help="hub sync endpoint, ws://HOST:8765/sync, or 'auto' to discover it over mDNS "
        "(default: %(default)s)",
    )
    parser.add_argument(
        "--token",
        default=os.environ.get("JBOT_HUB_TOKEN", ""),
        help="the hub's access token (default: $JBOT_HUB_TOKEN)",
    )
