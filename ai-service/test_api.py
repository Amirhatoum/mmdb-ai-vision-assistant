"""FastAPI route, readiness and authentication regression tests."""

import os
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient

import api_app
import main


class APIRouteTests(unittest.TestCase):
    def test_canonical_app_exposes_all_vision_routes_and_health(self):
        self.assertIs(api_app.app, main.app)
        client = TestClient(main.app)
        self.assertNotEqual(client.get("/health").status_code, 404)
        self.assertNotEqual(client.post("/detect").status_code, 404)
        self.assertNotEqual(client.post("/vision/ocr").status_code, 404)
        self.assertNotEqual(client.post("/vision/scene").status_code, 404)
        self.assertNotEqual(client.post("/vision/question").status_code, 404)
        self.assertNotEqual(client.post("/embeddings/text").status_code, 404)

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


class ModelReadinessTests(unittest.TestCase):
    def test_missing_local_weights_fail_without_implicit_download(self):
        with (
            patch.dict(os.environ, {"YOLO_MODEL_PATH": "missing-test-model.pt"}),
            patch.object(main, "_model", None),
            patch.object(main, "_model_attempted", False),
            patch.object(main, "_model_error", None),
        ):
            with self.assertRaises(main.ModelUnavailableError) as context:
                main.load_detection_model()

            self.assertIn("do not exist", str(context.exception))
            status = main.detection_status()
            self.assertEqual(status["status"], "unavailable")
            self.assertFalse(status["weightsPresent"])


if __name__ == "__main__":
    unittest.main()
