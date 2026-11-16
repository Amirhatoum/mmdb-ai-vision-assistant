import unittest
from unittest.mock import patch

import numpy as np

from ocr_processor import _order_lines_for_reading, recognize_text


def _line(text, left, top, right, bottom):
    return {
        "text": text,
        "confidence": 0.9,
        "box": [
            [left, top],
            [right, top],
            [right, bottom],
            [left, bottom],
        ],
    }


class OCRReadingOrderTests(unittest.TestCase):
    def test_orders_english_fragments_by_visual_row(self):
        lines = [
            _line("GULF", 80, 70, 180, 100),
            _line("ORCHID", 170, 10, 300, 40),
            _line("PEACH", 10, 12, 140, 42),
        ]

        ordered = _order_lines_for_reading(lines)

        self.assertEqual(
            [line["text"] for line in ordered],
            ["PEACH", "ORCHID", "GULF"],
        )

    def test_orders_arabic_fragments_right_to_left(self):
        lines = [
            _line("آمن", 40, 10, 120, 42),
            _line("خروج", 180, 12, 300, 44),
        ]

        ordered = _order_lines_for_reading(lines)

        self.assertEqual(
            [line["text"] for line in ordered],
            ["خروج", "آمن"],
        )

    def test_orders_mixed_label_without_changing_characters(self):
        lines = [
            _line("P٤٤٥", 210, 12, 300, 44),
            _line("PEACH", 10, 10, 180, 42),
        ]

        ordered = _order_lines_for_reading(lines)

        self.assertEqual(
            [line["text"] for line in ordered],
            ["PEACH", "P٤٤٥"],
        )
        self.assertCountEqual(
            [line["text"] for line in ordered],
            [line["text"] for line in lines],
        )

    def test_uses_row_major_order_for_aligned_grid(self):
        lines = [
            _line("RIGHT-2", 180, 70, 300, 100),
            _line("LEFT-1", 10, 10, 130, 40),
            _line("LEFT-2", 10, 72, 130, 102),
            _line("RIGHT-1", 180, 12, 300, 42),
        ]

        ordered = _order_lines_for_reading(lines)

        self.assertEqual(
            [line["text"] for line in ordered],
            ["LEFT-1", "RIGHT-1", "LEFT-2", "RIGHT-2"],
        )

    def test_recognize_text_aggregates_fragments_with_spaces(self):
        lines = [
            _line("GULF", 80, 70, 180, 100),
            _line("ORCHID", 170, 10, 300, 40),
            _line("PEACH", 10, 12, 140, 42),
        ]
        image = np.zeros((100, 300, 3), dtype=np.uint8)

        with (
            patch("ocr_processor.prepare_image", return_value=(image, False)),
            patch("ocr_processor._enlarge_for_ocr", side_effect=lambda value: value),
            patch("ocr_processor.get_reader", return_value=object()),
            patch("ocr_processor._extract_lines", return_value=lines),
        ):
            result = recognize_text(b"frame")

        self.assertEqual(result["text"], "PEACH ORCHID GULF")
        self.assertNotIn("\n", result["text"])
        self.assertEqual(
            [line["text"] for line in result["lines"]],
            ["PEACH", "ORCHID", "GULF"],
        )


if __name__ == "__main__":
    unittest.main()
