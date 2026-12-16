"""Seed an isolated KOReader emulator with fictional titles, sessions and meters."""
import datetime as dt
import json
import sys
import time
from pathlib import Path
from book import write_book

root, face = Path(sys.argv[1]), sys.argv[2]
today = dt.datetime.utcnow().date()
titles = [
    "The quiet side of the moon", "A field guide to small screens",
    "How to draw a city from memory", "Why the tide comes in twice",
    "The last train to the coast", "Notes from a midnight garden",
    "A short history of the pocket watch", "Maps for wandering",
    "The architecture of a library", "Building a wooden radio",
]
items = {}
for i, title in enumerate(titles if face != "empty" else []):
    name = f"{today - dt.timedelta(days=i)}-sample.epub"
    items[name] = {"title": title, "url": f"https://example.org/{i}", "words": 230*(6 + (i*7+5)%19)}
    write_book(root / "Stack" / name, title, ["This sample chapter lives only in the preview."] * 48)
    if i == 0:
        print(f"/emu/docs/Complications/Stack/{name}=0.38")
(root / "library.json").write_text(json.dumps({"items": items}))
if face in ("offline", "desk", "empty"):
    sys.exit()

days = [{"day": (today + dt.timedelta(days=i+1)).strftime("%a"), "icon": icon, "hi": hi, "lo": lo}
        for i, (icon, hi, lo) in enumerate([("sun", 23, 15), ("sun_cloud", 21, 13),
                                            ("rain", 19, 14), ("cloud", 20, 12)])]
feed = {
    "generated": int(time.time()),
    "weather": {"place": "Lisbon", "now": 21, "cond": "Partly cloudy", "icon": "sun_cloud",
                "hi": 24, "lo": 15, "sunset": "18:42", "uv": 4, "rain": 10, "days": days},
    "usage": [{"label": label, "pct": pct} for label, pct in
              [("Codex · 5 h", 42), ("Codex · week", 17), ("Claude · 5 h", 68)]],
    "rex": {"sessions": [
        {"label": "atlas", "host": "Laptop", "state": "needs_you", "agent": "codex",
         "detail": "Review the new map", "lines": [
             "Atlas  /  map styles", "", "Updated the contour lines for e-ink displays.",
             "The new palette has four shades of grey.", "",
             "  ✓  coastlines", "  ✓  street labels", "  ✓  elevation marks", "",
             "Ready for review."]},
        {"label": "journal", "host": "Studio", "state": "working", "detail": "working", "agent": "claude"},
        {"label": "type", "host": "Studio", "state": "idle", "detail": "idle 8 min", "agent": "codex"},
    ]},
}
(root / ".feed.json").write_text(json.dumps(feed))
