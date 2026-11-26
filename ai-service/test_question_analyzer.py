import json
import os
import unittest
from unittest.mock import patch

from question_analyzer import (
    QuestionAnalysisError,
    answer_image_question,
    question_runtime_status,
    spoken_style,
)


class _Response:
    def __init__(self, payload):
        self.payload = payload

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def read(self, _limit):
        return json.dumps(self.payload).encode("utf-8")


class QuestionAnalyzerTests(unittest.TestCase):
    def test_disabled_without_explicit_opt_in(self):
        with patch.dict(os.environ, {"MMDB_VLM_ENABLED": "false"}, clear=False):
            self.assertEqual(question_runtime_status()["status"], "disabled")
            with self.assertRaisesRegex(QuestionAnalysisError, "disabled"):
                answer_image_question(
                    b"jpeg",
                    {"question": "What is here?", "language": "en"},
                )

    def test_returns_bounded_grounded_provider_answer(self):
        captured = {}

        def opener(request, timeout):
            captured["url"] = request.full_url
            captured["timeout"] = timeout
            captured["payload"] = json.loads(request.data)
            return _Response(
                {
                    "candidates": [
                        {
                            "content": {
                                "parts": [
                                    {
                                        "text": json.dumps(
                                            {"answer": "A red backpack is visible on a chair."}
                                        )
                                    }
                                ]
                            }
                        }
                    ]
                }
            )

        with patch.dict(
            os.environ,
            {
                "MMDB_VLM_ENABLED": "true",
                "GEMINI_API_KEY": "test-secret",
                "GEMINI_QUESTION_MODEL": "test-model",
            },
            clear=False,
        ):
            result = answer_image_question(
                b"jpeg-bytes",
                {
                    "question": "What color is the bag?",
                    "language": "en",
                    "observations": "YOLO: backpack in the center",
                    "context": [
                        {
                            "question": "What is on the chair?",
                            "answer": "A bag may be on the chair.",
                        }
                    ],
                },
                opener=opener,
            )

        self.assertEqual(result["source"], "gemini:test-model")
        self.assertIn("red backpack", result["answer"])
        self.assertIn("test-model:generateContent", captured["url"])
        self.assertEqual(captured["timeout"], 20)
        prompt = captured["payload"]["contents"][0]["parts"][0]["text"]
        self.assertIn("not current visual evidence", prompt)
        self.assertIn("What color is the bag?", prompt)

    def test_rejects_empty_question(self):
        with patch.dict(
            os.environ,
            {
                "MMDB_VLM_ENABLED": "true",
                "GEMINI_API_KEY": "test-secret",
            },
            clear=False,
        ):
            with self.assertRaisesRegex(QuestionAnalysisError, "required"):
                answer_image_question(b"jpeg", {"question": " "})

    def test_arabic_question_requires_an_arabic_provider_answer(self):
        def opener(_request, timeout):
            self.assertEqual(timeout, 20)
            return _Response(
                {
                    "candidates": [
                        {
                            "content": {
                                "parts": [
                                    {"text": json.dumps({"answer": "A laptop is visible."})}
                                ]
                            }
                        }
                    ]
                }
            )

        with patch.dict(
            os.environ,
            {
                "MMDB_VLM_ENABLED": "true",
                "GEMINI_API_KEY": "test-secret",
            },
            clear=False,
        ):
            with self.assertRaisesRegex(QuestionAnalysisError, "wrong language"):
                answer_image_question(
                    b"jpeg",
                    {"question": "شو في قدامي؟", "language": "ar"},
                    opener=opener,
                )


if __name__ == "__main__":
    unittest.main()


class SpokenStyleTest(unittest.TestCase):
    def test_arabic_answers_are_lebanese_short_and_direct(self):
        style = spoken_style("ar")
        self.assertIn("Lebanese", style)
        self.assertIn("Start directly with the answer", style)
        self.assertIn("Modern Standard Arabic", style)
        self.assertIn("ما في", style)
        self.assertNotIn("Lebanese", spoken_style("en"))
