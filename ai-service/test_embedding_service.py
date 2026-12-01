import json
import math
import os
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

try:
    import torch
except ImportError:  # the CI test environment does not install torch
    torch = None

from embedding_service import (
    EMBEDDING_DIMENSIONS,
    LOCAL_MODEL_ID,
    EmbeddingError,
    embed_text,
    embedding_runtime_status,
    warm_embedding_provider,
)


class _Response:
    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def read(self, _limit):
        return json.dumps({"embedding": {"values": [2.0] * EMBEDDING_DIMENSIONS}}).encode("utf-8")


class _Tokenizer:
    def __init__(self):
        self.text = ""

    def __call__(self, text, **_kwargs):
        self.text = text
        return {
            "input_ids": torch.tensor([[1, 2]]),
            "attention_mask": torch.tensor([[1, 1]]),
        }


class _Model:
    def eval(self):
        return self

    def __call__(self, **_tokens):
        hidden = torch.ones((1, 2, 384), dtype=torch.float32)
        hidden[0, 0, 0] = 3
        return SimpleNamespace(last_hidden_state=hidden)


@unittest.skipIf(torch is None, "torch is not installed")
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
                "MMDB_EMBEDDING_PROVIDER": "gemini",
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

    def test_local_provider_returns_normalized_padded_vector_without_network(self):
        tokenizer = _Tokenizer()
        with tempfile.TemporaryDirectory() as directory:
            for name in (
                "config.json",
                "model.safetensors",
                "tokenizer.json",
                "tokenizer_config.json",
            ):
                Path(directory, name).touch()
            with (
                patch.dict(
                    os.environ,
                    {
                        "MMDB_EMBEDDINGS_ENABLED": "true",
                        "MMDB_EMBEDDING_PROVIDER": "local",
                        "MMDB_LOCAL_EMBEDDING_MODEL_PATH": directory,
                    },
                    clear=False,
                ),
                patch(
                    "embedding_service._load_local_runtime",
                    return_value=(tokenizer, _Model()),
                ),
            ):
                result = embed_text("أين حقيبة الظهر؟", "query")
                status = embedding_runtime_status()

        self.assertEqual(result["model"], LOCAL_MODEL_ID)
        self.assertEqual(result["dimensions"], EMBEDDING_DIMENSIONS)
        self.assertEqual(result["values"][384:], [0.0] * 384)
        self.assertAlmostEqual(
            math.sqrt(sum(value * value for value in result["values"])),
            1.0,
            places=5,
        )
        self.assertTrue(tokenizer.text.startswith("query: "))
        self.assertEqual(status["status"], "available")
        self.assertEqual(status["provider"], "local")

    def test_invalid_provider_fails_closed(self):
        with patch.dict(
            os.environ,
            {
                "MMDB_EMBEDDINGS_ENABLED": "true",
                "MMDB_EMBEDDING_PROVIDER": "unknown",
            },
            clear=False,
        ):
            with self.assertRaisesRegex(EmbeddingError, "invalid"):
                embed_text("memory query", "query")

    def test_warmup_exercises_local_provider_but_never_cloud(self):
        with (
            patch.dict(
                os.environ,
                {
                    "MMDB_EMBEDDINGS_ENABLED": "true",
                    "MMDB_EMBEDDING_PROVIDER": "local",
                },
                clear=False,
            ),
            patch("embedding_service.embedding_runtime_status") as status,
            patch("embedding_service._embed_local") as embed,
        ):
            status.side_effect = [
                {"status": "available", "provider": "local"},
                {"status": "available", "provider": "local"},
            ]
            result = warm_embedding_provider()
        embed.assert_called_once_with("semantic memory readiness", "document")
        self.assertEqual(result["status"], "available")

        with (
            patch.dict(
                os.environ,
                {
                    "MMDB_EMBEDDINGS_ENABLED": "true",
                    "MMDB_EMBEDDING_PROVIDER": "gemini",
                },
                clear=False,
            ),
            patch("embedding_service.embedding_runtime_status") as status,
            patch("embedding_service._embed_local") as embed,
        ):
            status.return_value = {"status": "available", "provider": "gemini"}
            warm_embedding_provider()
        embed.assert_not_called()


if __name__ == "__main__":
    unittest.main()
