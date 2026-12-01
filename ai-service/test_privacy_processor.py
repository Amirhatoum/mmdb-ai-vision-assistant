import unittest

import numpy as np

from privacy_processor import (
    PrivacyProcessingError,
    _anonymize_region,
    _contains_center,
    _deduplicate_boxes,
    _expanded_box,
    _head_box,
)


class PrivacyProcessorTests(unittest.TestCase):
    def test_anonymization_changes_only_the_requested_region(self):
        image = np.zeros((80, 100, 3), dtype=np.uint8)
        for y in range(20, 60):
            for x in range(25, 75):
                image[y, x] = [(x * 7) % 255, (y * 9) % 255, ((x + y) * 5) % 255]
        original = image.copy()
        _anonymize_region(image, (25, 20, 50, 40))
        self.assertTrue(np.any(image[20:60, 25:75] != original[20:60, 25:75]))
        self.assertTrue(np.array_equal(image[:15], original[:15]))

    def test_box_expansion_is_bounded_and_duplicates_are_removed(self):
        self.assertEqual(_expanded_box((5, 4, 20, 20), 30, 30, 0.5), (0, 0, 30, 30))
        boxes = _deduplicate_boxes([(10, 10, 30, 30), (12, 12, 28, 28), (60, 10, 20, 20)])
        self.assertEqual(len(boxes), 2)

    def test_only_the_head_of_a_person_is_hidden(self):
        # A standing person 100 x 400: the middle half at the top.
        self.assertEqual(_head_box((0, 0, 100, 400)), (25, 0, 50, 65))
        # Upper body only (wide box): no more than a quarter of the height.
        self.assertEqual(_head_box((10, 20, 200, 120)), (60, 20, 100, 30))
        self.assertTrue(_contains_center((0, 0, 100, 400), (40, 10, 20, 20)))
        self.assertFalse(_contains_center((0, 0, 100, 400), (140, 10, 20, 20)))

    def test_invalid_input_is_not_silently_accepted(self):
        from privacy_processor import PrivacyProcessor

        with self.assertRaises(PrivacyProcessingError):
            PrivacyProcessor(None).process(np.zeros((10, 10), dtype=np.uint8))

    def test_face_blur_threshold_defaults_to_the_benchmarked_value(self):
        import os
        from unittest import mock
        from privacy_processor import face_score_threshold

        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("MMDB_FACE_SCORE_THRESHOLD", None)
            self.assertEqual(face_score_threshold(), 0.5)
        with mock.patch.dict(os.environ, {"MMDB_FACE_SCORE_THRESHOLD": "0.1"}):
            self.assertEqual(face_score_threshold(), 0.3)
        with mock.patch.dict(os.environ, {"MMDB_FACE_SCORE_THRESHOLD": "x"}):
            self.assertEqual(face_score_threshold(), 0.5)


if __name__ == "__main__":
    unittest.main()
