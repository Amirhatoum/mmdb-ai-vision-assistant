"""Metric depth summaries for obstacle warnings (synthetic depth maps)."""

import json
import tempfile
import unittest
from pathlib import Path

import numpy as np

from metric_depth import distances_for_boxes, is_metric_model, path_summary, proximity_rank


def floor_then_far_wall(rows=100, cols=60, wall=4.0):
    """Phone held at chest height: floor in the lower part getting farther
    towards the middle, a far wall above."""
    depth = np.full((rows, cols), wall, dtype=np.float32)
    for row in range(rows // 2, rows):
        # 0.5 m at the bottom row, the wall distance at the horizon.
        fraction = (row - rows // 2) / (rows // 2)
        depth[row, :] = wall - (wall - 0.5) * fraction
    return depth


class MetricDepthTests(unittest.TestCase):
    def test_wall_fills_the_view_ahead(self):
        depth = np.full((100, 60), 1.0, dtype=np.float32)
        summary = path_summary(depth)
        self.assertEqual(summary["aheadM"], 1.0)
        self.assertTrue(summary["aheadVertical"])
        self.assertGreater(summary["aheadSurface"], 0.95)

    def test_floor_near_the_feet_is_not_a_wall(self):
        summary = path_summary(floor_then_far_wall())
        self.assertGreater(summary["aheadM"], 2.0, summary)

    def test_wall_two_meters_ahead_is_seen_above_the_floor(self):
        # Floor in the lower half, a wall at 2 m above: the main check sees
        # the floor, the upper-view check sees the wall.
        summary = path_summary(floor_then_far_wall(wall=2.0))
        self.assertTrue(summary["wallVertical"], summary)
        self.assertEqual(summary["wallM"], 2.0)
        self.assertGreater(summary["wallSurface"], 0.9)

    def test_open_room_upper_view_finds_only_the_far_wall(self):
        depth = np.full((100, 60), 5.0, dtype=np.float32)
        depth[20:60, 25:35] = 1.2  # a chair in the middle
        summary = path_summary(depth)
        # The far wall (5 m) is beyond the 2 m warning range; the chair is
        # an object, not a wall.
        self.assertEqual(summary["wallM"], 5.0, summary)

    def test_looking_down_at_the_floor_is_not_vertical(self):
        rows = 100
        depth = np.zeros((rows, 60), dtype=np.float32)
        for row in range(rows):
            depth[row, :] = 3.0 - 2.5 * row / rows  # farther towards the top
        self.assertFalse(path_summary(depth)["aheadVertical"])

    def test_single_object_ahead_is_not_a_wall(self):
        depth = np.full((100, 60), 5.0, dtype=np.float32)
        depth[20:60, 25:35] = 1.2  # a chair in the middle of an open room
        summary = path_summary(depth)
        self.assertAlmostEqual(summary["aheadM"], 1.2, places=1)
        self.assertLess(summary["aheadSurface"], 0.5)
        self.assertEqual(summary["leftM"], 5.0)

    def test_box_distance_ignores_background_around_the_object(self):
        depth = np.full((100, 100), 6.0, dtype=np.float32)
        depth[30:90, 30:70] = 2.0
        box = {"left": 0.25, "top": 0.25, "right": 0.75, "bottom": 0.95}
        self.assertEqual(distances_for_boxes(depth, [box]), [2.0])

    def test_scale_correction(self):
        import os

        os.environ["MMDB_DEPTH_SCALE"] = "1.5"
        try:
            self.assertEqual(path_summary(np.full((100, 60), 1.0, dtype=np.float32))["aheadM"], 1.5)
        finally:
            del os.environ["MMDB_DEPTH_SCALE"]

    def test_ranks(self):
        self.assertEqual(
            [proximity_rank(v) for v in (0.8, 2.0, 5.0, None)],
            ["near", "mid", "far", "unknown"],
        )

    def test_metric_flag_is_read_from_config(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            self.assertFalse(is_metric_model(path))
            (path / "config.json").write_text(json.dumps({"depth_estimation_type": "metric"}))
            self.assertTrue(is_metric_model(path))
            (path / "config.json").write_text(json.dumps({"depth_estimation_type": "relative"}))
            self.assertFalse(is_metric_model(path))
        self.assertFalse(is_metric_model(None))


if __name__ == "__main__":
    unittest.main()
