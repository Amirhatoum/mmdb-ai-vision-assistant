"""FastAPI route, readiness and authentication regression tests."""

import os
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient

import api_app
import main
from perception_config import ModelSpec
from perception_engine import UltralyticsModule


class APIRouteTests(unittest.TestCase):
    def test_canonical_app_exposes_all_vision_routes_and_health(self):
        self.assertIs(api_app.app, main.app)
        client = TestClient(main.app)
        health = client.get("/health")
        self.assertNotEqual(health.status_code, 404)
        self.assertIn("objectSearch", health.json()["components"])
        self.assertNotEqual(client.post("/detect").status_code, 404)
        self.assertNotEqual(client.post("/vision/ocr").status_code, 404)
        self.assertNotEqual(client.post("/vision/scene").status_code, 404)
        self.assertNotEqual(client.post("/vision/question").status_code, 404)
        self.assertNotEqual(client.post("/vision/search").status_code, 404)
        self.assertNotEqual(client.post("/embeddings/text").status_code, 404)
        self.assertNotEqual(client.post("/speech/transcribe").status_code, 404)
        self.assertNotEqual(client.get("/metrics/perception").status_code, 404)

    def test_detection_and_ocr_are_both_service_authenticated(self):
        token = "test-ai-service-token-at-least-32-characters"
        client = TestClient(main.app)

        with patch.dict(os.environ, {"AI_SERVICE_TOKEN": token}):
            missing = client.post(
                "/detect",
                files={"file": ("frame.jpg", b"invalid", "image/jpeg")},
            )
            self.assertEqual(missing.status_code, 401)

            wrong_type = client.post(
                "/vision/ocr",
                headers={
                    "Authorization": f"Bearer {token}",
                    "Content-Type": "application/octet-stream",
                },
                content=b"invalid",
            )
            self.assertEqual(wrong_type.status_code, 415)

            missing_speech_auth = client.post(
                "/speech/transcribe",
                headers={"Content-Type": "audio/wav"},
                content=b"RIFF invalid",
            )
            self.assertEqual(missing_speech_auth.status_code, 401)


class ModelReadinessTests(unittest.TestCase):
    def test_missing_local_weights_fail_without_implicit_download(self):
        # Construct the path directly; the module must fail before Ultralytics
        # gets a chance to interpret a model name and download it.
        from pathlib import Path

        missing = ModelSpec(
            role="general",
            path=Path(__file__).resolve().parent / "missing-test-model.pt",
            task="detect",
            required=True,
        )
        module = UltralyticsModule(missing)
        with patch.dict(main._perception_engine.modules, {"general": module}):
            with self.assertRaises(main.ModelUnavailableError) as context:
                main.load_detection_model()

            self.assertIn("do not exist", str(context.exception))
            status = main.detection_status()
            self.assertEqual(status["status"], "unavailable")
            self.assertFalse(status["weightsPresent"])


if __name__ == "__main__":
    unittest.main()
