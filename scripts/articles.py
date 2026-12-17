# /// script
# requires-python = ">=3.11"
# dependencies = ["readability-lxml==0.9", "lxml-html-clean", "requests", "beautifulsoup4"]
# ///
"""Make an offline, text-only reading stack from chosen URLs or Safari Reading List."""
import argparse
import datetime
import hashlib
import json
import plistlib
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlsplit

import requests
from bs4 import BeautifulSoup, NavigableString
from readability import Document
from book import write_book

OUTPUT = Path(__file__).resolve().parents[1] / "out" / "Complications"


def safari(node):
    if node.get("Title") == "com.apple.ReadingList":
        for entry in node.get("Children", []):
            if entry.get("URLString"):
                yield entry["URLString"]
    else:
        for child in node.get("Children", []):
            yield from safari(child)


def extract(url):
    if urlsplit(url).scheme not in ("http", "https"):
        raise ValueError("Expected an HTTP(S) URL")
    with requests.get(url, stream=True, timeout=20) as response:
        response.raise_for_status()
        content = bytearray()
        for chunk in response.iter_content(65536):
            content.extend(chunk)
            if len(content) > 5_000_000:
                raise ValueError("Page exceeds 5 MB")
    article = Document(bytes(content))
    parsed = BeautifulSoup(article.summary(), "html.parser")
    # Assign each text node to its nearest block. A quote can contain several
    # paragraphs, and a list item can contain both prose and a nested list.
    paragraphs = []
    previous = None
    words = []
    for node in parsed.find_all(string=True):
        if type(node) is not NavigableString or not node.strip():
            continue
        block = node.find_parent(["p", "h2", "h3", "li", "blockquote", "pre"])
        if block is None:
            continue
        if block is not previous and words:
            paragraphs.append(" ".join(words))
            words = []
        words.append(node.strip())
        previous = block
    if words:
        paragraphs.append(" ".join(words))
    if not paragraphs:
        raise ValueError("No readable paragraphs")
    return article.short_title() or urlsplit(url).hostname, paragraphs


def build(urls, limit):
    stack = OUTPUT / "Stack"
    stack.mkdir(parents=True, exist_ok=True)
    index = OUTPUT / "library.json"
    items = json.loads(index.read_text())["items"] if index.exists() else {}
    known = {v["url"]: v["file"] for v in items.values()}
    attempts = added = 0
    for url in dict.fromkeys(urls):
        if attempts >= limit:
            break
        if url in known and (stack / known[url]).is_file():
            continue
        attempts += 1
        try:
            title, body = extract(url)
        except Exception as exc:
            print(f"Skipped item {attempts} ({type(exc).__name__})", file=sys.stderr)
            continue
        digest = hashlib.sha256(url.encode()).hexdigest()[:16]
        filename = f"{datetime.date.today()}-{digest}.epub"
        # Stage both files on the same filesystem. Commit the index first so
        # a retry can detect a missing book even if the date changes overnight.
        with tempfile.TemporaryDirectory(dir=OUTPUT) as work:
            staged_book = Path(work) / filename
            staged_index = Path(work) / index.name
            write_book(staged_book, title, [url, *body])
            if url in known:
                items.pop(known[url], None)
            items[filename] = {"file": filename, "title": title, "url": url,
                               "words": sum(len(p.split()) for p in body)}
            staged_index.write_text(json.dumps({"items": items}, indent=2))
            staged_index.replace(index)
            staged_book.replace(stack / filename)
        added += 1
    print(f"Added {added} of {attempts} new links to out/Complications")
    return attempts == added


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--safari", action="store_true")
    parser.add_argument("--url", action="append", default=[])
    parser.add_argument("--limit", type=int, default=10)
    args = parser.parse_args()
    if args.limit < 1 or not (args.safari or args.url):
        parser.error("Choose --safari or --url and a positive limit")
    if args.safari:
        with (Path.home() / "Library/Safari/Bookmarks.plist").open("rb") as f:
            args.url.extend(safari(plistlib.load(f)))
    sys.exit(0 if build(args.url, args.limit) else 1)
