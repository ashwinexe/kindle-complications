import json
import os
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import book
import feed
import setup


class PluginTests(unittest.TestCase):
    def test_no_implicit_collectors(self):
        raw = subprocess.check_output([sys.executable, feed.__file__, "once"])
        self.assertEqual(set(json.loads(raw)), {"generated", "v"})

    def test_setup(self):
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp) / "config.lua"
            secret = Path(tmp) / ".feed_token"
            with patch.object(setup, "DEST", dest), patch.object(feed, "TOKEN_FILE", secret), \
                    patch.object(sys, "argv", ["setup.py", "--note", 'a "quote"', "--feed-url", "http://host:8377"]):
                setup.main()
                self.assertIn(secret.read_text().strip(), dest.read_text())
                self.assertIn(r'a \"quote\"', dest.read_text())
                if os.name == "posix":
                    self.assertEqual(secret.stat().st_mode & 0o777, 0o600)
                with self.assertRaises(SystemExit), patch("sys.stderr"):
                    setup.main()

    def test_rex_redacts_text(self):
        def fake(server, *args):
            if args[0] == "ls":
                return '{"sessions":[{"session_id":"s","label":"demo"}]}'
            if args[0] == "capture":
                return "Do you want to see private text?"
            if args[1] == "ls":
                return '{"blocks":[{"block_id":"b","flavor":"terminal"}]}'
            return '{"foreground":{"name":"codex"}}'
        with patch.object(feed, "rex", fake):
            doc = feed.rex_sessions([None])
            self.assertEqual(doc["sessions"][0]["state"], "needs_you")
            self.assertNotIn("private text", json.dumps(doc))
            self.assertIn("private text", json.dumps(feed.rex_sessions([None], True)))

    def test_push_expiry(self):
        extra = feed.clean_push({"usage": [{"label": "Demo", "pct": 123}]})
        self.assertEqual(feed.document({}, {"test": (feed.time.time(), extra)})["usage"][0]["pct"], 100)
        self.assertNotIn("usage", feed.document({}, {"test": (0, extra)}))

    def test_epub(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "sample.epub"
            book.write_book(path, "Coffee & tea", ["a < b"])
            with zipfile.ZipFile(path) as z:
                self.assertEqual(z.read("mimetype"), b"application/epub+zip")
                for name in z.namelist()[1:]:
                    ET.fromstring(z.read(name))

    def test_pushed_terminal_text_needs_explicit_consent(self):
        for value in (False, None, "false", 1, True):
            with self.subTest(text=value):
                session = {"label": "atlas", "state": "working", "lines": ["PRIVATE"], "detail": "PRIVATE"}
                if value is not None:
                    session["text"] = value
                body = {"rex": {"sessions": [session]}}
                cleaned = feed.clean_push(body)
                self.assertNotIn("PRIVATE", json.dumps(cleaned))
                allowed = feed.clean_push(body, allow_text=True)["sessions"][0]
                self.assertEqual(allowed["label"], "atlas")
                self.assertEqual(allowed["state"], "working")
                self.assertIs(allowed["text"], value is True)
                self.assertEqual(allowed["detail"], "PRIVATE" if value is True else "")
                self.assertEqual(allowed["lines"], ["PRIVATE"] if value is True else [])
