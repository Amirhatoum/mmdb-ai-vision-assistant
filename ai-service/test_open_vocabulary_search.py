"""Validation, status and route tests that do not load the large checkpoint."""

import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

import main
from open_vocabulary_routes import decode_query
from open_vocabulary_search import (
    OpenVocabularySearch,
    OpenVocabularyValidationError,
    normalize_search_terms,
)


class OpenVocabularySearchTests(unittest.TestCase):
    def test_terms_are_normalized_deduplicated_and_bounded(self):
        self.assertEqual(
            normalize_search_terms(["  Fire   extinguisher ", "fire extinguisher", "KEYS"]),
            ["fire extinguisher", "keys"],
        )
        self.assertEqual(decode_query('["chair", "door"]'), ["chair", "door"])
        with self.assertRaises(OpenVocabularyValidationError):
            normalize_search_terms(["chair", "door", "keys", "bag", "phone"])
        with self.assertRaises(OpenVocabularyValidationError):
            normalize_search_terms(["chair; rm -rf"])
        with self.assertRaises(OpenVocabularyValidationError):
            normalize_search_terms(["safe path"])
        with self.assertRaises(OpenVocabularyValidationError):
            normalize_search_terms(["obstacle ahead"])

    def test_missing_assets_report_disabled_without_downloading(self):
        with tempfile.TemporaryDirectory() as directory:
            runtime = OpenVocabularySearch(
                Path(directory) / "missing.pt", Path(directory) / "missing.ts", "cpu"
            )
            status = runtime.status()
            self.assertEqual(status["status"], "disabled")
            self.assertFalse(status["modelPresent"])
            self.assertFalse(status["textEncoderPresent"])

    def test_route_is_authenticated_and_rejects_bad_query_before_inference(self):
        token = "test-ai-service-token-at-least-32-characters"
        client = TestClient(main.app)
        files = {"image": ("frame.jpg", b"invalid", "image/jpeg")}
        with patch.dict(os.environ, {"AI_SERVICE_TOKEN": token}):
            missing = client.post("/vision/search", files=files, data={"query": "chair"})
            self.assertEqual(missing.status_code, 401)
            invalid = client.post(
                "/vision/search",
                headers={"Authorization": f"Bearer {token}"},
                files=files,
                data={"query": "chair; unsafe"},
            )
            self.assertEqual(invalid.status_code, 400)


if __name__ == "__main__":
    unittest.main()
