import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
try:
    import articles
except ModuleNotFoundError:
    articles = None


@unittest.skipIf(articles is None, "optional article dependencies unavailable")
class ArticleTests(unittest.TestCase):
    def test_export(self):
        url = "https://example.org/story"
        data = {"Children": [{"Title": "com.apple.ReadingList", "Children": [{"URLString": url}]}]}
        self.assertEqual(list(articles.safari(data)), [url])
        page = MagicMock()
        page.__enter__.return_value.iter_content.return_value = [
            b"<html><head><title>A story</title></head><body><article><p>" +
            b"Here are some words to read on an e-reader. " * 20 + b"</p></article></body></html>"]
        with tempfile.TemporaryDirectory() as tmp, patch.object(articles, "OUTPUT", Path(tmp)), \
                patch.object(articles.requests, "get", return_value=page) as get:
            self.assertTrue(articles.build([url, url], 10))
            self.assertTrue(articles.build([url], 10))
            get.assert_called_once()
            items = json.loads((Path(tmp) / "library.json").read_text())["items"]
            self.assertEqual(len(items), 1)
            for name, item in items.items():
                self.assertTrue((Path(tmp) / "Stack" / name).is_file())
                self.assertGreater(item["words"], 50)

    def test_nested_blocks_preserve_order_and_intentional_repeats(self):
        markup = ("<blockquote>Intro<p>One <em>word</em></p><p>Again</p>End</blockquote>"
                  "<ul><li>Outer<ul><li>Inner</li></ul></li></ul><p>Again</p>")
        with patch.object(articles.requests, "get"), patch.object(articles, "Document") as doc:
            doc.return_value.summary.return_value = markup
            _, paragraphs = articles.extract("https://example.org")
        self.assertEqual(paragraphs, ["Intro", "One word", "Again", "End", "Outer", "Inner", "Again"])

    def test_interrupted_import(self):
        for suffix in (".json", ".epub"):
            with self.subTest(suffix=suffix):
                self.check_retry(suffix)

    def check_retry(self, suffix):
        url = "https://example.org/retry"
        with tempfile.TemporaryDirectory() as tmp, patch.object(articles, "OUTPUT", Path(tmp)), \
                patch.object(articles, "extract", return_value=("A title", ["body text"])):
            original = Path.replace

            def interrupt(path, target):
                if target.suffix == suffix:
                    raise OSError("interrupted import")
                return original(path, target)

            with patch.object(Path, "replace", interrupt), self.assertRaises(OSError):
                articles.build([url], 1)
            self.assertTrue(articles.build([url], 1))
            self.assertTrue(articles.build([url], 1))
            books = list((Path(tmp) / "Stack").glob("*.epub"))
            self.assertEqual(len(books), 1)
            items = json.loads((Path(tmp) / "library.json").read_text())["items"]
            self.assertEqual(list(items), [books[0].name])
            self.assertEqual(items[books[0].name]["url"], url)
