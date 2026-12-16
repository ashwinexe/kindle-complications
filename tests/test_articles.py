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
