"""PaddleOCR output normalization tests without downloading model assets."""

import unittest

import numpy as np

from ocr_processor import _extract_paddle_lines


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


if __name__ == "__main__":
    unittest.main()
