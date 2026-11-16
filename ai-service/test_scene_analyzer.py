"""Tests for structured scene-provider validation without network access."""

import json
import os
import unittest
from unittest.mock import patch

from scene_analyzer import SceneAnalysisError, analyze_scene, validate_scene_result


class FakeResponse:
    def __init__(self, value):
        self.value = value

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def read(self, _maximum):
        return self.value


class SceneAnalyzerTests(unittest.TestCase):
    def test_unclear_values_remain_abstentions(self):
        result = validate_scene_result(
            {
                "doorState": "probably_open",
                "pathState": "safe",
                "dogContext": "maybe",
            },
            "test-model",
        )

        self.assertEqual(result["doorState"], "unclear")
        self.assertEqual(result["pathState"], "unclear")
        self.assertEqual(result["dogContext"], "unclear")

    def test_structured_provider_result_is_bounded(self):
        structured = {
            "doorState": "partially_open",
            "doorEvidence": "visible gap",
            "pathState": "blocked",
            "pathEvidence": "barrier crosses walkway",
            "dogContext": "depiction",
            "roadClosureSignText": "ROAD CLOSED",
        }
        provider = {
            "candidates": [
                {
                    "content": {"parts": [{"text": json.dumps(structured)}]},
                }
            ],
        }

        def opener(request, timeout):
            self.assertEqual(timeout, 15)
            self.assertNotIn("test-secret", request.full_url)
            self.assertEqual(request.headers["X-goog-api-key"], "test-secret")
            return FakeResponse(json.dumps(provider).encode())

        with patch.dict(
            os.environ,
            {
                "GEMINI_API_KEY": "test-secret",
                "GEMINI_MODEL": "test-model",
            },
            clear=False,
        ):
            result = analyze_scene(b"jpeg", opener=opener)

        self.assertEqual(result["doorState"], "partially_open")
        self.assertEqual(result["pathState"], "blocked")
        self.assertEqual(result["source"], "gemini:test-model")

    def test_missing_key_fails_without_network(self):
        with patch.dict(os.environ, {"GEMINI_API_KEY": ""}, clear=False):
            with self.assertRaises(SceneAnalysisError):
                analyze_scene(b"jpeg")


if __name__ == "__main__":
    unittest.main()
