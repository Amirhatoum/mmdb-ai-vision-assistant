import json
import os
import unittest
from unittest.mock import patch

from question_analyzer import QuestionAnalysisError, answer_text_question
from test_question_analyzer import _Response


def _gemini(answer):
    return _Response(
        {"candidates": [{"content": {"parts": [{"text": json.dumps({"answer": answer})}]}}]}
    )


class GeneralQuestionTests(unittest.TestCase):
    def test_disabled_without_opt_in(self):
        disabled = {"MMDB_TEXT_QUESTIONS_ENABLED": "false", "GEMINI_API_KEY": "k"}
        with patch.dict(os.environ, disabled):
            with self.assertRaisesRegex(QuestionAnalysisError, "disabled"):
                answer_text_question({"question": "Who wrote Hamlet?", "language": "en"})

    def test_sends_text_only_and_returns_arabic(self):
        captured = {}

        def opener(request, timeout):
            captured["payload"] = json.loads(request.data)
            return _gemini("كتبها شكسبير.")

        with patch.dict(os.environ, {"MMDB_TEXT_QUESTIONS_ENABLED": "true", "GEMINI_API_KEY": "k"}):
            result = answer_text_question(
                {"question": "مين كتب هاملت؟", "language": "ar", "location": {"latitude": 1}},
                opener=opener,
            )
        self.assertEqual(result["answer"], "كتبها شكسبير.")
        parts = captured["payload"]["contents"][0]["parts"]
        self.assertEqual(len(parts), 1)
        self.assertNotIn("inlineData", parts[0])
        self.assertNotIn("latitude", parts[0]["text"])
        self.assertIn("no live data", parts[0]["text"])

    def test_wrong_language_is_rejected(self):
        with patch.dict(os.environ, {"MMDB_TEXT_QUESTIONS_ENABLED": "true", "GEMINI_API_KEY": "k"}):
            with self.assertRaises(QuestionAnalysisError):
                answer_text_question(
                    {"question": "مين كتب هاملت؟", "language": "ar"},
                    opener=lambda request, timeout: _gemini("Shakespeare."),
                )


if __name__ == "__main__":
    unittest.main()
