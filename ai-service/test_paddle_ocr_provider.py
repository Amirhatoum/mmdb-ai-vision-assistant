"""PaddleOCR output normalization tests without downloading model assets."""

import unittest
from unittest.mock import patch

import numpy as np

from ocr_processor import (
    _contains_arabic,
    _extract_paddle_lines,
    _extract_paddle_provider_lines,
)


class _PaddleResult:
    json = {
        "res": {
            "rec_texts": ["مرحبا", "EXIT"],
            "rec_scores": [0.96, 0.91],
            "rec_polys": [
                [[120, 10], [220, 10], [220, 40], [120, 40]],
                [[10, 60], [90, 60], [90, 90], [10, 90]],
            ],
        }
    }


class _PaddleReader:
    def predict(self, _image):
        return [_PaddleResult()]


class PaddleOCRProviderTests(unittest.TestCase):
    def test_normalizes_arabic_and_english_unicode(self):
        lines = _extract_paddle_lines(_PaddleReader(), np.zeros((100, 240, 3), dtype=np.uint8))
        self.assertEqual([item["text"] for item in lines], ["مرحبا", "EXIT"])
        self.assertEqual(lines[0]["confidence"], 0.96)
        self.assertEqual(lines[0]["box"][0], [120, 10])

    def test_detects_arabic_script_without_treating_latin_as_arabic(self):
        self.assertTrue(_contains_arabic([{"text": "مرحبا"}]))
        self.assertFalse(_contains_arabic([{"text": "EXIT 24"}]))

    @patch("ocr_processor._configured_paddle_directory")
    @patch("ocr_processor.get_paddle_english_reader")
    @patch("ocr_processor.get_paddle_reader")
    @patch("ocr_processor._extract_paddle_lines")
    def test_english_refinement_never_replaces_arabic_result(
        self, extract, primary_reader, english_reader, configured_directory
    ):
        configured_directory.return_value.is_dir.return_value = True
        extract.return_value = [{"text": "مرحبا EXIT", "confidence": 0.9, "box": [[0, 0]] * 4}]
        result = _extract_paddle_provider_lines(np.zeros((10, 10, 3), dtype=np.uint8))
        self.assertEqual(result[0]["text"], "مرحبا EXIT")
        primary_reader.assert_called_once()
        english_reader.assert_not_called()

    @patch("ocr_processor._configured_paddle_directory")
    @patch("ocr_processor.get_paddle_english_reader")
    @patch("ocr_processor.get_paddle_reader")
    @patch("ocr_processor._extract_paddle_lines")
    def test_latin_only_result_uses_better_english_refinement(
        self, extract, primary_reader, english_reader, configured_directory
    ):
        configured_directory.return_value.is_dir.return_value = True
        primary = [{"text": "EX1T", "confidence": 0.6, "box": [[0, 0]] * 4}]
        english = [{"text": "EXIT", "confidence": 0.99, "box": [[0, 0]] * 4}]
        extract.side_effect = [primary, english]
        result = _extract_paddle_provider_lines(np.zeros((10, 10, 3), dtype=np.uint8))
        self.assertEqual(result, english)
        primary_reader.assert_called_once()
        english_reader.assert_called_once()


if __name__ == "__main__":
    unittest.main()
