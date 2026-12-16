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
from pathlib import Path
from urllib.parse import urlsplit

import requests
from bs4 import BeautifulSoup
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
    paragraphs = [p.get_text(" ", strip=True) for p in parsed.select("p,h2,h3,li,blockquote,pre")]
    if not any(paragraphs):
        raise ValueError("No readable paragraphs")
    return article.short_title() or urlsplit(url).hostname, paragraphs


def build(urls, limit):
    stack = OUTPUT / "Stack"
    stack.mkdir(parents=True, exist_ok=True)
    index = OUTPUT / "library.json"
    items = json.loads(index.read_text())["items"] if index.exists() else {}
    known = {v["url"] for v in items.values() if (stack / v["file"]).is_file()}
    attempts = added = 0
    for url in dict.fromkeys(urls):
        if attempts >= limit:
            break
        if url in known:
            continue
        attempts += 1
        try:
            title, body = extract(url)
        except Exception as exc:
            print(f"Skipped item {attempts} ({type(exc).__name__})", file=sys.stderr)
            continue
        digest = hashlib.sha256(url.encode()).hexdigest()[:16]
        filename = f"{datetime.date.today()}-{digest}.epub"
        write_book(stack / filename, title, [url, *body])
        items[filename] = {"file": filename, "title": title, "url": url,
                           "words": sum(len(p.split()) for p in body)}
        temp = index.with_suffix(".tmp")
        temp.write_text(json.dumps({"items": items}, indent=2))
        temp.replace(index)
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
