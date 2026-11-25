"""Safety and contract tests for modular perception metadata."""

import unittest

import numpy as np

from depth_estimator import configured_input_size
from perception_engine import (
    PerceptionEngine,
    serialize_ground_segmentation,
    serialize_result,
)
from relative_depth import relative_proximity_for_boxes


class _TensorValue:
    def __init__(self, value):
        self._value = value

    def __getitem__(self, _index):
        return self

    def __int__(self):
        return int(self._value)

    def __float__(self):
        return float(self._value)

    def tolist(self):
        return list(self._value)


class _Box:
    cls = _TensorValue(0)
    conf = _TensorValue(0.91)
    xyxy = _TensorValue([20, 30, 180, 190])


class _Result:
    boxes = [_Box()]
    names = {0: "person"}


class PerceptionContractTests(unittest.TestCase):
    def test_metrics_report_bounded_recent_p95_without_frame_data(self):
        engine = PerceptionEngine()
        for elapsed_ms in range(1, 101):
            engine._record(elapsed_ms, failed=elapsed_ms == 100)

        metrics = engine.metrics()
        self.assertEqual(metrics["requests"], 100)
        self.assertEqual(metrics["failures"], 1)
        self.assertEqual(metrics["recentSampleCount"], 100)
        self.assertEqual(metrics["p95ProcessingMs"], 95)
        self.assertNotIn("objects", metrics)
        self.assertNotIn("image", metrics)

        for elapsed_ms in range(101, 141):
            engine._record(elapsed_ms, failed=False)
        self.assertEqual(engine.metrics()["recentSampleCount"], 128)

    def test_detection_has_direction_and_no_fake_meter_distance(self):
        result = serialize_result(_Result(), 200, 200, kind="object", source="yolo26n")[0]
        self.assertEqual(result["spatialPosition"], "center")
        self.assertEqual(result["relativeProximity"], "unknown")
        self.assertEqual(result["visualPriority"], "high")
        self.assertNotIn("distanceMeters", result)
        self.assertNotIn("meters", result)

    def test_traffic_sign_class_is_spoken_as_a_human_label(self):
        class _RoadworkResult:
            boxes = [_Box()]
            names = {0: "warn_construction"}

        result = serialize_result(
            _RoadworkResult(), 200, 200, kind="traffic-sign", source="sign-model"
        )[0]
        self.assertEqual(result["name"], "roadwork sign")
        self.assertEqual(result["kind"], "traffic-sign")

    def test_hazard_class_remains_a_bounded_pothole_observation(self):
        class _PotholeResult:
            boxes = [_Box()]
            names = {0: "pothole"}

        result = serialize_result(
            _PotholeResult(), 200, 200, kind="hazard", source="pothole-model"
        )[0]
        self.assertEqual(result["name"], "pothole")
        self.assertEqual(result["kind"], "hazard")
        self.assertEqual(result["relativeProximity"], "unknown")
        self.assertNotIn("safe", result)

    def test_relative_depth_is_ranked_only_within_current_frame(self):
        depth = np.tile(np.arange(100, dtype=np.float32), (100, 1))
        boxes = [
            {"left": 0.0, "top": 0.0, "right": 0.2, "bottom": 1.0},
            {"left": 0.4, "top": 0.0, "right": 0.6, "bottom": 1.0},
            {"left": 0.8, "top": 0.0, "right": 1.0, "bottom": 1.0},
        ]
        self.assertEqual(relative_proximity_for_boxes(depth, boxes), ["far", "mid", "near"])

    def test_constant_depth_abstains(self):
        depth = np.ones((10, 10), dtype=np.float32)
        boxes = [{"left": 0.0, "top": 0.0, "right": 1.0, "bottom": 1.0}]
        self.assertEqual(relative_proximity_for_boxes(depth, boxes), ["unknown"])

    def test_ground_segmentation_reports_coverage_without_a_safety_claim(self):
        class _SidewalkBox:
            cls = _TensorValue(0)
            conf = _TensorValue(0.91)

        class _PersonBox:
            cls = _TensorValue(1)
            conf = _TensorValue(0.99)

        class _Masks:
            data = np.stack(
                [
                    np.ones((4, 4), dtype=np.float32),
                    np.ones((4, 4), dtype=np.float32),
                ]
            )

        class _SegmentationResult:
            masks = _Masks()
            boxes = [_SidewalkBox(), _PersonBox()]
            names = {0: "sidewalk", 1: "person"}

        result = serialize_ground_segmentation(
            _SegmentationResult(), 8, 8, source="licensed-sidewalk-model"
        )
        self.assertEqual(result["status"], "observed")
        self.assertEqual(len(result["regions"]), 1)
        self.assertEqual(result["regions"][0]["name"], "sidewalk")
        self.assertTrue(result["regions"][0]["confidenceAvailable"])
        self.assertEqual(result["centerPathCoverage"], 1.0)
        self.assertNotIn("safe", result)

    def test_semantic_ground_map_reports_road_and_sidewalk_without_fake_confidence(self):
        class _SemanticMask:
            data = np.array(
                [
                    [2, 2, 2, 2],
                    [0, 0, 1, 1],
                    [0, 0, 1, 1],
                    [0, 0, 1, 1],
                ],
                dtype=np.uint8,
            )

        class _SemanticResult:
            semantic_mask = _SemanticMask()
            names = {0: "road", 1: "sidewalk", 2: "building"}

        result = serialize_ground_segmentation(
            _SemanticResult(), 4, 4, source="yolo26n-sem"
        )
        self.assertEqual(result["status"], "observed")
        self.assertEqual(
            {region["name"] for region in result["regions"]}, {"road", "sidewalk"}
        )
        self.assertTrue(
            all(region["confidenceAvailable"] is False for region in result["regions"])
        )
        self.assertTrue(all(region["confidence"] == 0.0 for region in result["regions"]))
        self.assertEqual(result["centerPathCoverage"], 1.0)


class DepthInputSizeTests(unittest.TestCase):
    def test_defaults_to_measured_phone_frame_size(self):
        self.assertEqual(configured_input_size(""), 392)
        self.assertEqual(configured_input_size("not-a-number"), 392)

    def test_is_bounded_and_patch_aligned(self):
        self.assertEqual(configured_input_size("10"), 224)
        self.assertEqual(configured_input_size("9999"), 518)
        self.assertEqual(configured_input_size("400"), 392)
        for value in ("224", "300", "392", "518"):
            self.assertEqual(configured_input_size(value) % 14, 0)


class ReleasePerceptionScopeTests(unittest.TestCase):
    def setUp(self):
        import os

        self._saved = {
            name: os.environ.get(name)
            for name in (
                "MMDB_SPECIALIZED_PERCEPTION_ENABLED",
                "MMDB_DEPTH_ENABLED",
                "MMDB_HAZARD_MODEL_PATH",
                "MMDB_DEPTH_MODEL_PATH",
            )
        }

    def tearDown(self):
        import os

        for name, value in self._saved.items():
            if value is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = value

    def test_specialized_models_and_depth_are_off_even_when_paths_exist(self):
        import os

        from perception_config import configured_depth_path, configured_models

        os.environ.pop("MMDB_SPECIALIZED_PERCEPTION_ENABLED", None)
        os.environ.pop("MMDB_DEPTH_ENABLED", None)
        os.environ["MMDB_HAZARD_MODEL_PATH"] = "models/hazards/pothole-yolo11n.pt"
        os.environ["MMDB_DEPTH_MODEL_PATH"] = "models/depth-anything-v2-small"
        roles = {spec.role: spec for spec in configured_models()}
        self.assertTrue(roles["general"].configured)
        self.assertTrue(roles["general"].required)
        for role in ("hazard", "traffic-sign", "ground-segmentation"):
            self.assertFalse(roles[role].configured, role)
        self.assertIsNone(configured_depth_path())

    def test_explicit_flags_restore_research_models(self):
        import os

        from perception_config import configured_depth_path, configured_models

        os.environ["MMDB_SPECIALIZED_PERCEPTION_ENABLED"] = "true"
        os.environ["MMDB_DEPTH_ENABLED"] = "true"
        os.environ["MMDB_DEPTH_MODEL_PATH"] = "models/depth-anything-v2-small"
        roles = {spec.role: spec for spec in configured_models()}
        self.assertTrue(roles["hazard"].configured)
        self.assertIsNotNone(configured_depth_path())


if __name__ == "__main__":
    unittest.main()
