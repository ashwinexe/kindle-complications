"""Prepare a local plugin config. Never display a secret or overwrite existing settings."""
import argparse
import os
from pathlib import Path
from urllib.parse import urlsplit

import feed

DEST = Path(__file__).resolve().parents[1] / "complications.koplugin" / "config.lua"


def quoted(value):
    if not value.isprintable():
        raise ValueError("Use a single printable line")
    return '"' + value.replace('\\', '\\\\').replace('"', '\\"') + '"'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--note")
    parser.add_argument("--feed-url", help="companion base URL, also initialises .feed_token")
    parser.add_argument("--dock", action="store_true")
    parser.add_argument("--calendar", action="store_true")
    parser.add_argument("--home-tap", action="store_true")
    parser.add_argument("--interactive", action="store_true")
    args = parser.parse_args()
    if DEST.exists():
        parser.error("config.lua already exists. Edit it locally to keep your settings.")
    if args.interactive:
        def ask(label):
            return input(label + " [y/N] ").strip().lower() in ("y", "yes")
        args.note = args.note or input("One-line note (optional) ").strip()
        args.dock = args.dock or ask("Start the dock and stay awake while charging?")
        args.calendar = args.calendar or ask("Generate a sleep calendar?")
        args.home_tap = args.home_tap or ask("Replace the reader's top-left shortcut with Home?")
        args.feed_url = args.feed_url or input("Companion URL (blank for offline) ").strip()
    lines = ["return {"]
    for key, enabled in [("dock_on_charge", args.dock), ("sleep_calendar", args.calendar),
                         ("home_tap", args.home_tap)]:
        if enabled:
            lines.append(f"    {key} = true,")
    if args.note:
        lines.append(f"    note = {quoted(args.note)},")
    if args.feed_url:
        url = urlsplit(args.feed_url)
        if (url.scheme not in ("http", "https") or not url.hostname or url.username is not None
                or url.query or url.fragment or any(ch.isspace() for ch in args.feed_url)):
            parser.error("Enter an HTTP(S) base URL without credentials, spaces, query or fragment")
        lines.extend([f"    feed_url = {quoted(args.feed_url.rstrip('/'))},",
                      f"    feed_token = {quoted(feed.token())},"])
    with os.fdopen(os.open(DEST, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w") as f:
        f.write("\n".join(lines + ["}", ""]))
    print("Created complications.koplugin/config.lua locally.")


if __name__ == "__main__":
    main()
