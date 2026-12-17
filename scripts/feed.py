"""Optional, read-only companion. See docs/companion.md for setup and data boundaries."""
import argparse
import datetime as dt
import hashlib
import json
import os
import re
import secrets
import shutil
import socket
import subprocess
import sys
import textwrap
import threading
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOKEN_FILE = ROOT / ".feed_token"
PORT = 8377

PLACE = os.getenv("KC_PLACE", "")
LAT, LON = os.getenv("KC_LAT"), os.getenv("KC_LON")
TZ = os.getenv("KC_TZ", "auto")

# WMO weather code -> (words, icon key the Kindle knows how to draw)
WMO = {
    0: ("Clear", "sun"), 1: ("Mostly clear", "sun"), 2: ("Partly cloudy", "sun_cloud"), 3: ("Overcast", "cloud"),
    45: ("Fog", "fog"), 48: ("Rime fog", "fog"),
    51: ("Light drizzle", "rain"), 53: ("Drizzle", "rain"), 55: ("Heavy drizzle", "rain"),
    61: ("Light rain", "rain"), 63: ("Rain", "rain"), 65: ("Heavy rain", "rain"),
    66: ("Freezing rain", "rain"), 67: ("Freezing rain", "rain"),
    71: ("Light snow", "snow"), 73: ("Snow", "snow"), 75: ("Heavy snow", "snow"),
    80: ("Light showers", "rain"), 81: ("Showers", "rain"), 82: ("Heavy showers", "rain"),
    95: ("Thunderstorm", "storm"), 96: ("Thunderstorm, hail", "storm"), 99: ("Thunderstorm, hail", "storm"),
}

AGENTS = {"claude", "codex", "opencode", "gemini", "amp", "aider", "cursor-agent"}
SHELLS = {"zsh", "bash", "fish", "sh", "login", "nu"}
PANE_COLS = 64   # characters per line that fit the Kindle pane view
PANE_LINES = 56  # two screens of scrollback
PUSH_EVERY = 30  # seconds between pushes from another Mac
PUSH_TTL = 10 * 60  # a Mac that stops pushing (asleep, away) drops off the feed after this
NEEDS_YOU = re.compile(
    r"Do you want to|Would you like to|\(y/n\)|\[y/N\]|\[Y/n\]|❯\s*1\.\s*Yes|Allow .*\?|Press Enter to continue",
    re.I)
SPINNER = re.compile(r"^\s*\S\s+([A-Z][\w-]*…)\s*\(([^·)]*)")



# ---------------------------------------------------------------- weather
def weather():
    q = urllib.parse.urlencode({
        "latitude": LAT, "longitude": LON, "timezone": TZ, "forecast_days": 5,
        "current": "temperature_2m,relative_humidity_2m,weather_code",
        "daily": "temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,"
                 "uv_index_max,weather_code",
    })
    with urllib.request.urlopen("https://api.open-meteo.com/v1/forecast?" + q, timeout=30) as r:
        wx = json.load(r)
    cur, day = wx["current"], wx["daily"]
    words, icon = WMO.get(cur["weather_code"], ("", "cloud"))
    days = []
    for i in range(1, len(day["time"])):
        days.append({
            "day": dt.date.fromisoformat(day["time"][i]).strftime("%a"),
            "hi": round(day["temperature_2m_max"][i]), "lo": round(day["temperature_2m_min"][i]),
            "icon": WMO.get(day["weather_code"][i], ("", "cloud"))[1],
        })
    return {
        "place": PLACE, "now": round(cur["temperature_2m"]), "cond": words, "icon": icon,
        "hi": round(day["temperature_2m_max"][0]), "lo": round(day["temperature_2m_min"][0]),
        "rain": day["precipitation_probability_max"][0], "uv": round(day["uv_index_max"][0]),
        "humidity": cur["relative_humidity_2m"],
        "sunrise": day["sunrise"][0][-5:], "sunset": day["sunset"][0][-5:], "days": days,
    }


# ---------------------------------------------------------------- usage limits (CodexBar)
def window_name(minutes):
    if not minutes:
        return "limit"
    if minutes < 1440:
        return f"{round(minutes / 60)} h"
    return "week" if minutes == 10080 else f"{round(minutes / 1440)} d"


def usage():
    """Percent used per provider window. Account names and emails stay on the Mac."""
    exe = shutil.which("codexbar")
    if not exe:
        return []
    out = subprocess.run([exe, "usage", "--json", "--no-color"], capture_output=True, text=True, timeout=90)
    meters = []
    for p in json.loads(out.stdout or "[]"):
        name = str(p.get("provider", "?")).capitalize()
        u = p.get("usage") or {}
        found = False
        for key in ("primary", "secondary", "tertiary"):
            w = u.get(key)
            if w and w.get("usedPercent") is not None:
                found = True
                meters.append({"label": f"{name} · {window_name(w.get('windowMinutes'))}",
                               "pct": round(w["usedPercent"]), "resets": w.get("resetsAt")})
        if not found:
            meters.append({"label": name, "error": "no data"})
    return meters


# ---------------------------------------------------------------- Rex sessions
_seen = {}  # block id -> (digest of its last lines, time they last changed)


def rex(server, *args, timeout=20):
    exe = os.environ.get("REX_BIN") or shutil.which("rex")
    if not exe:
        raise RuntimeError("rex not found")
    cmd = [exe] + (["-S", server] if server else []) + list(args)
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, check=True).stdout


def ago(seconds):
    if seconds < 90:
        return ""
    if seconds < 3600:
        return f"{round(seconds / 60)} min"
    if seconds < 86400:
        return f"{round(seconds / 3600)} h"
    return f"{round(seconds / 86400)} d"


def pane_lines(text):
    """Trim a terminal capture to something a narrow e-ink pane can show."""
    out, blank = [], False
    for raw in text.splitlines():
        line = raw.rstrip()
        if len(line) > 8 and not line.strip("─━═-_ │╭╮╰╯"):
            continue  # horizontal rules and box edges
        if not line.strip():
            if not blank and out:
                out.append("")
            blank = True
            continue
        blank = False
        indent = line[: len(line) - len(line.lstrip())][:8]
        wrapped = textwrap.wrap(line.strip(), PANE_COLS - len(indent), break_long_words=True,
                                max_lines=3, placeholder=" …") or [""]
        out.extend(indent + w for w in wrapped)
    while out and not out[-1]:
        out.pop()
    return out[-PANE_LINES:]


def classify(proc, lines, block_id, now):
    fg = (proc.get("foreground") or {})
    name = os.path.basename(fg.get("argv0") or fg.get("name") or "").lstrip("-")
    tail = [ln for ln in lines if ln.strip()][-25:]
    digest = hashlib.sha1("\n".join(tail).encode()).hexdigest()
    prev = _seen.get(block_id)
    if not prev or prev[0] != digest:
        prev = (digest, now if prev else None)
        _seen[block_id] = prev
    quiet = ago(now - prev[1]) if prev[1] else ""

    if name in AGENTS:
        for ln in reversed(tail):
            if NEEDS_YOU.search(ln):
                return "needs_you", name, ln.strip(" │❯")[:60]
        if any("esc to interrupt" in ln.lower() for ln in tail[-12:]):
            for ln in reversed(tail):
                m = SPINNER.match(ln)
                if m:
                    return "working", name, f"{m.group(1)} {m.group(2).strip()}".strip()
            return "working", name, "working"
        return "idle", name, f"idle {quiet}".strip()
    if name and name not in SHELLS:
        return "running", name, f"running {name}"
    return "idle", "", f"idle {quiet}".strip()


RANK = {"needs_you": 0, "working": 1, "running": 2, "idle": 3}


def rex_sessions(servers, include_text=False):
    now = time.time()
    sessions = []

    def block(server, sid, bid):  # name the session: run inside a Rex pane, rex only looks in its own
        proc = json.loads(rex(server, "block", "call", "-s", sid, "-b", bid, "process") or "{}")
        lines = pane_lines(rex(server, "capture", "-s", sid, "-b", bid, "--trim"))
        return classify(proc, lines, bid, now), lines

    for server in servers:
        host = server or socket.gethostname().split(".")[0].replace("-", " ")
        try:
            listed = json.loads(rex(server, "ls", "--json")).get("sessions", [])
        except Exception as e:  # an unreachable host must not hide the others
            print(f"rex {host}: {e}", file=sys.stderr)
            continue
        for s in listed:
            try:
                blocks = json.loads(rex(server, "block", "ls", "-s", s["session_id"], "--json")).get("blocks", [])
                ids = [b["block_id"] for b in blocks if "terminal" in b.get("flavor", "")]
                with ThreadPoolExecutor(max_workers=6) as pool:
                    results = list(pool.map(lambda bid: block(server, s["session_id"], bid), ids))
            except Exception as e:
                print(f"rex {host} {s.get('label')}: {e}", file=sys.stderr)
                continue
            if not results:
                continue
            # the pane worth showing: an agent before a plain command, the busiest agent first
            (state, agent, detail), lines = min(results, key=lambda r: (not r[0][1], RANK[r[0][0]]))
            if not include_text:
                lines, detail = [], ""
            sessions.append({"text": include_text, "label": s.get("label") or "session", "host": host, "state": state,
                             "agent": agent, "detail": detail, "panes": len(results), "lines": lines})
    sessions.sort(key=lambda s: (RANK[s["state"]], s["label"]))
    return {"captured": int(now), "sessions": sessions}


# ---------------------------------------------------------------- document
class Cached:
    """A collector's last value. A stale value is refreshed behind the request; `wait` is how long a
    request may hold on for the new one. The Kindle gives up after 10 s, so nothing waits longer."""

    def __init__(self, name, fn, ttl, wait=0.0):
        self.name, self.fn, self.ttl, self.wait = name, fn, ttl, wait
        self.at, self.value, self.lock, self.idle = 0.0, None, threading.Lock(), threading.Event()
        self.idle.set()

    def refresh(self):
        try:
            self.value = self.fn()
            self.at = time.time()
        except Exception as e:  # keep the last good value, try again in a minute
            print(f"{self.name}: {e}", file=sys.stderr, flush=True)
            self.at = time.time() - self.ttl + min(self.ttl, 60)
        finally:
            self.idle.set()

    def get(self):
        with self.lock:
            if self.idle.is_set() and time.time() - self.at > self.ttl:
                self.idle.clear()
                threading.Thread(target=self.refresh, daemon=True).start()
        self.idle.wait(self.wait)
        return self.value


def document(parts, pushed=None):
    doc = {"v": 1, "generated": int(time.time())}
    doc.update({k: c.get() for k, c in parts.items()})
    for _, (at, theirs) in sorted((pushed or {}).items()):
        if time.time() - at <= PUSH_TTL:
            merge(doc, theirs)
    return doc


def clean_push(body, *, allow_text=False):
    """What another Mac pushed, cut down to the fields and sizes the Kindle expects."""
    sessions = []
    for s in ((body.get("rex") or {}).get("sessions") or [])[:20]:
        include_text = allow_text and s.get("text") is True
        lines = (s.get("lines") or []) if include_text else []
        sessions.append({
            "label": str(s.get("label") or "session")[:40], "host": str(s.get("host") or "")[:40],
            "state": s.get("state") if s.get("state") in RANK else "idle",
            "agent": str(s.get("agent") or "")[:20],
            "detail": str(s.get("detail") or "")[:60] if include_text else "",
            "panes": max(1, min(99, int(s.get("panes") or 1))), "text": include_text,
            "lines": [str(ln)[:200] for ln in lines[-PANE_LINES:]]})
    meters = [{"label": str(m["label"])[:40], "pct": max(0, min(100, int(m["pct"])))}
              for m in (body.get("usage") or [])[:12] if m.get("label") and m.get("pct") is not None]
    return {"sessions": sessions, "usage": meters}


def merge(doc, theirs):
    """Add another Mac's sessions to the list. Its usage meters replace ours with the same label, and
    a provider it has numbers for loses our "no data" line."""
    rex_doc = doc.get("rex") or {"captured": doc["generated"], "sessions": []}
    both = rex_doc["sessions"] + theirs["sessions"]
    if both:
        doc["rex"] = {**rex_doc, "sessions": sorted(both, key=lambda s: (RANK[s["state"]], s["label"]))}
    labels = {m["label"] for m in theirs["usage"]}
    providers = {m["label"].split(" · ")[0] for m in theirs["usage"]}
    ours = [m for m in doc.get("usage") or []
            if m["label"] not in labels and not ("error" in m and m["label"] in providers)]
    if theirs["usage"]:
        doc["usage"] = theirs["usage"] + ours


def push(to, parts):
    """Run on another Mac: send its Rex sessions and usage to the feed every PUSH_EVERY seconds."""
    if not TOKEN_FILE.exists():
        sys.exit(f"copy the feed's .feed_token to {TOKEN_FILE} first")
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # the feed is on the LAN
    host = socket.gethostname().split(".")[0].replace("-", " ")
    ok = None
    while True:
        try:
            body = json.dumps({"host": host, **document(parts)}).encode()
            req = urllib.request.Request(to.rstrip("/") + "/push", data=body, headers={
                "Authorization": "Bearer " + token(), "Content-Type": "application/json"})
            opener.open(req, timeout=10).close()
            err = None
        except Exception as e:
            err = str(e)
        if (err is None) != ok:  # log changes, not every round
            ok = err is None
            print(f"pushing to {to}" if ok else f"push failed: {err}", flush=True)
        time.sleep(PUSH_EVERY)


def token():
    if not TOKEN_FILE.exists():
        with os.fdopen(os.open(TOKEN_FILE, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
            f.write(secrets.token_urlsafe(24) + "\n")
    value = TOKEN_FILE.read_text().strip()
    if not re.fullmatch(r"[a-zA-Z0-9_-]{24,}", value):
        sys.exit("Invalid .feed_token")
    return value


def serve(bind, port, parts, allow_push, allow_push_text=False):
    want = ("Bearer " + token()).encode()
    for part in parts.values():  # warm up so the first request has something
        part.get()

    last = {}  # the last fetch from another device, so /health can tell whether the Kindle is syncing
    pushed = {}  # host -> (when, what) for Macs running `feed.py push`

    class Handler(BaseHTTPRequestHandler):
        def allowed(self):
            return secrets.compare_digest(self.headers.get("Authorization", "").encode("latin-1", "replace"), want)

        def do_GET(self):
            path = self.path.split("?")[0]
            if not self.allowed():
                return self.reply(401, {"error": "bad token"})
            if path == "/health":
                return self.reply(200, {"ok": True, "last_fetch": last or None})
            if path != "/home.json":
                return self.reply(404, {"error": "not found"})
            if self.client_address[0] != self.connection.getsockname()[0]:  # not this Mac itself
                last.update(at=int(time.time()), ip=self.client_address[0])
            self.reply(200, document(parts, dict(pushed)))

        def do_POST(self):
            if not allow_push or self.path.split("?")[0] != "/push":
                return self.reply(404, {"error": "not found"})
            if not self.allowed():
                return self.reply(401, {"error": "bad token"})
            try:
                size = int(self.headers.get("Content-Length") or 0)
                if not 0 < size <= 512 * 1024:
                    return self.reply(413, {"error": "too large"})
                body = json.loads(self.rfile.read(size))
                host, theirs = str(body["host"])[:40], clean_push(body, allow_text=allow_push_text)
                json.dumps([host, theirs], ensure_ascii=False, allow_nan=False).encode()  # must be servable
            except (ValueError, KeyError, TypeError, AttributeError, OverflowError):
                return self.reply(400, {"error": "bad body"})
            for old in [h for h, (at, _) in list(pushed.items()) if time.time() - at > PUSH_TTL]:
                pushed.pop(old, None)
            if host not in pushed and len(pushed) >= 8:
                return self.reply(400, {"error": "too many hosts"})
            pushed[host] = (time.time(), theirs)
            self.reply(200, {"ok": True})

        def reply(self, code, obj):
            body = json.dumps(obj, ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *a):
            pass

    class Server(ThreadingHTTPServer):
        def server_bind(self):  # the stock one looks up this Mac's hostname, which can take 30 s
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            self.socket.bind(self.server_address)
            self.server_name, self.server_port = "kindle-feed", port

    server = Server((bind, port), Handler)
    print(f"Complications on {bind}:{port}", flush=True)
    server.serve_forever()


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("mode", choices=["serve", "once", "push", "init"])
    ap.add_argument("--bind", default="127.0.0.1", help="serve on this interface")
    ap.add_argument("--port", type=int, default=PORT)
    ap.add_argument("--weather", action="store_true", help="use KC_LAT, KC_LON and optional KC_PLACE, KC_TZ")
    ap.add_argument("--usage", action="store_true", help="include CodexBar usage")
    ap.add_argument("--rex", action="store_true", help="read local sessions and classify their state")
    ap.add_argument("--rex-server", action="append", default=[], help="also read a named Rex host")
    ap.add_argument("--text", action="store_true", help="include terminal contents and details in Rex data")
    ap.add_argument("--allow-push", action="store_true", help="accept authenticated updates from another host")
    ap.add_argument("--allow-push-text", action="store_true", help="accept explicitly shared terminal text from push clients")
    ap.add_argument("--to", help="server base URL for push mode")
    a = ap.parse_args()
    if a.allow_push_text and (a.mode != "serve" or not a.allow_push):
        ap.error("--allow-push-text requires serve --allow-push")
    if a.mode == "init":
        token()
        return
    if (a.text or a.rex_server) and not a.rex:
        ap.error("--text and --rex-server require --rex")
    parts = {}
    if a.weather:
        if a.mode == "push" or not LAT or not LON:
            ap.error("weather needs KC_LAT and KC_LON in serve or once mode")
        parts["weather"] = Cached("weather", weather, 1200, wait=1)
    if a.usage:
        parts["usage"] = Cached("usage", usage, 300, wait=1)
    if a.rex:
        parts["rex"] = Cached("rex", lambda: rex_sessions([None] + a.rex_server, a.text), 15, wait=5)
    if a.mode == "serve":
        return serve(a.bind, a.port, parts, a.allow_push, a.allow_push_text)
    if a.mode == "push":
        if not a.to or not parts:
            ap.error("push needs --to and at least one of --rex or --usage")
        return push(a.to, parts)
    doc = {"v": 1, "generated": int(time.time())}
    doc.update({name: part.fn() for name, part in parts.items()})
    print(json.dumps(doc, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
