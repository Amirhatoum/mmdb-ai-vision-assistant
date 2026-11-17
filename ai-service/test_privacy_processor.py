import unittest

import numpy as np

from privacy_processor import (
    PrivacyProcessingError,
    _anonymize_region,
    _deduplicate_boxes,
    _expanded_box,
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

    def test_invalid_input_is_not_silently_accepted(self):
        from privacy_processor import PrivacyProcessor

        with self.assertRaises(PrivacyProcessingError):
            PrivacyProcessor(None).process(np.zeros((10, 10), dtype=np.uint8))


if __name__ == "__main__":
    unittest.main()
