"""Tests for OCR image preprocessing and validation."""

import unittest
from io import BytesIO
from unittest.mock import patch

import numpy as np
from PIL import Image

from ocr_processor import (
    MAX_IMAGE_BYTES,
    MIN_OCR_SHORT_SIDE,
    _enlarge_for_ocr,
    prepare_image,
    recognize_text,
)


class OCRPreprocessingTests(unittest.TestCase):
    def test_dark_image_is_enhanced(self):
        image = Image.new(
            "RGB",
            (80, 40),
            (25, 25, 25),
        )

        buffer = BytesIO()
        image.save(buffer, format="PNG")

        processed, enhanced = prepare_image(buffer.getvalue())

        self.assertEqual(
            processed.shape,
            (40, 80, 3),
        )
        self.assertTrue(enhanced)

    def test_invalid_image_is_rejected(self):
        with self.assertRaises(ValueError):
            prepare_image(b"not-an-image")

    def test_oversized_request_is_rejected(self):
        with self.assertRaises(ValueError):
            prepare_image(b"x" * (MAX_IMAGE_BYTES + 1))

    def test_target_sized_phone_frame_is_not_enlarged(self):
        image = np.zeros((1067, MIN_OCR_SHORT_SIDE, 3), dtype=np.uint8)

        processed = _enlarge_for_ocr(image)

        self.assertIs(processed, image)

    def test_small_phone_frame_is_enlarged_to_bounded_target(self):
        image = np.zeros((480, 270, 3), dtype=np.uint8)

        processed = _enlarge_for_ocr(image)

        self.assertEqual(processed.shape[1], MIN_OCR_SHORT_SIDE)
        self.assertEqual(processed.shape[0], 1067)


class OCRRecognitionTests(unittest.TestCase):
    def test_empty_results_do_not_invent_text(self):
        class EmptyReader:
            def readtext(self, image, **kwargs):
                return []

        image = Image.new("RGB", (360, 640), "white")
        buffer = BytesIO()
        image.save(buffer, format="PNG")

        with patch("ocr_processor.get_reader", return_value=EmptyReader()):
            result = recognize_text(buffer.getvalue())

        self.assertEqual(result["text"], "")
        self.assertEqual(result["lines"], [])

    def test_binary_fallback_keeps_original_coordinates(self):
        class FallbackReader:
            def readtext(self, image, **kwargs):
                if image.ndim == 3:
                    return []
                return [
                    (
                        [[30, 30], [130, 30], [130, 70], [30, 70]],
                        "HELLO",
                        0.92,
                    )
                ]

        image = Image.new("RGB", (360, 640), "white")
        buffer = BytesIO()
        image.save(buffer, format="PNG")

        with patch("ocr_processor.get_reader", return_value=FallbackReader()):
            result = recognize_text(buffer.getvalue())

        self.assertEqual(result["text"], "HELLO")
        self.assertTrue(result["enhanced"])
        self.assertEqual(result["lines"][0]["box"][0], [18, 18])

    def test_paddle_binary_fallback_receives_three_channels(self):
        shapes = []

        def paddle_lines(image):
            shapes.append(image.shape)
            return []

        image = Image.new("RGB", (360, 640), "white")
        buffer = BytesIO()
        image.save(buffer, format="PNG")
        with patch("ocr_processor._provider_lines", return_value=([], "paddleocr")), patch(
            "ocr_processor._extract_paddle_provider_lines", side_effect=paddle_lines
        ):
            result = recognize_text(buffer.getvalue())

        self.assertEqual(result["text"], "")
        self.assertEqual(len(shapes), 1)
        self.assertEqual(shapes[0][2], 3)

    def test_slow_empty_first_pass_skips_binary_retry(self):
        class EmptyReader:
            def __init__(self):
                self.calls = 0

            def readtext(self, image, **kwargs):
                self.calls += 1
                return []

        reader = EmptyReader()
        image = Image.new("RGB", (540, 960), "white")
        buffer = BytesIO()
        image.save(buffer, format="PNG")

        with (
            patch("ocr_processor.get_reader", return_value=reader),
            patch(
                "ocr_processor.perf_counter",
                side_effect=[0.0, 8.0, 8.1],
            ),
        ):
            result = recognize_text(buffer.getvalue())

        self.assertEqual(result["text"], "")
        self.assertEqual(result["lines"], [])
        self.assertEqual(reader.calls, 1)


if __name__ == "__main__":
    unittest.main()
