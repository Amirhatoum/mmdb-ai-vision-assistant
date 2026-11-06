
"""Tests for OCR image preprocessing and validation."""

from io import BytesIO
import unittest

from PIL import Image
from unittest.mock import patch

from ocr_processor import recognize_text

from ocr_processor import MAX_IMAGE_BYTES, prepare_image


class OCRPreprocessingTests(unittest.TestCase):

    def test_dark_image_is_enhanced(self):
        image = Image.new(
            "RGB",
            (80, 40),
            (25, 25, 25),
        )

        buffer = BytesIO()
        image.save(buffer, format="PNG")

        processed, enhanced = prepare_image(
            buffer.getvalue()
        )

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
            prepare_image(
                b"x" * (MAX_IMAGE_BYTES + 1)
            )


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
                        "HELLO", 0.92,
                    )
                ]

        image = Image.new("RGB", (360, 640), "white")
        buffer = BytesIO()
        image.save(buffer, format="PNG")

        with patch("ocr_processor.get_reader", return_value=FallbackReader()):
            result = recognize_text(buffer.getvalue())

        self.assertEqual(result["text"], "HELLO")
        self.assertTrue(result["enhanced"])
        self.assertEqual(result["lines"][0]["box"][0], [15, 15])


if __name__ == "__main__":
    unittest.main()
