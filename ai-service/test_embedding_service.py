import json
import math
import os
import unittest
from unittest.mock import patch

from embedding_service import EMBEDDING_DIMENSIONS, EmbeddingError, embed_text


class _Response:
    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def read(self, _limit):
        return json.dumps({"embedding": {"values": [2.0] * EMBEDDING_DIMENSIONS}}).encode("utf-8")


class EmbeddingServiceTests(unittest.TestCase):
    def test_requires_explicit_enablement(self):
        with patch.dict(os.environ, {"MMDB_EMBEDDINGS_ENABLED": "false"}, clear=False):
            with self.assertRaisesRegex(EmbeddingError, "disabled"):
                embed_text("red backpack on a chair", "document")

    def test_returns_normalized_768_dimension_vector(self):
        captured = {}

        def opener(request, timeout):
            captured["payload"] = json.loads(request.data)
            captured["timeout"] = timeout
            return _Response()

        with patch.dict(
            os.environ,
            {
                "MMDB_EMBEDDINGS_ENABLED": "true",
                "GEMINI_API_KEY": "test-key",
                "GEMINI_EMBEDDING_MODEL": "gemini-embedding-2",
            },
            clear=False,
        ):
            result = embed_text(
                "أين حقيبتي الحمراء؟",
                "query",
                opener=opener,
            )

        self.assertEqual(result["dimensions"], EMBEDDING_DIMENSIONS)
        self.assertAlmostEqual(
            math.sqrt(sum(value * value for value in result["values"])),
            1.0,
        )
        prompt = captured["payload"]["content"]["parts"][0]["text"]
        self.assertIn("search query", prompt)
        self.assertEqual(captured["timeout"], 15)


if __name__ == "__main__":
    unittest.main()
