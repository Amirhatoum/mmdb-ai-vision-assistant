"""Modular, bounded local perception used by the authenticated vision API."""

from __future__ import annotations

import logging
from collections import deque
from dataclasses import dataclass, field
from math import ceil
from threading import Lock
from time import perf_counter

import cv2
import numpy as np

from depth_estimator import DepthEstimator
from perception_config import (
    ModelSpec,
    configured_depth_path,
    configured_device,
    configured_models,
    configured_profile,
    extended_vocabulary_every,
)
from metric_depth import distances_for_boxes, is_metric_model, path_summary, proximity_rank
from relative_depth import relative_proximity_for_boxes

_log = logging.getLogger(__name__)


class ModelUnavailableError(RuntimeError):
    """Raised when a required locally configured model cannot run."""


@dataclass
class _Metrics:
    requests: int = 0
    failures: int = 0
    total_ms: float = 0
    last_ms: int = 0
    maximum_ms: int = 0
    recent_ms: deque[int] = field(default_factory=lambda: deque(maxlen=128))


class UltralyticsModule:
    def __init__(self, spec: ModelSpec) -> None:
        self.spec = spec
        self.model = None
        self.attempted = False
        self.error = ""
        self._lock = Lock()

    def load(self):
        if self.model is not None:
            return self.model
        with self._lock:
            if self.model is not None:
                return self.model
            if self.attempted:
                raise ModelUnavailableError(self.error or f"{self.spec.role} model unavailable")
            self.attempted = True
            try:
                path = self.spec.path
                if path is None:
                    raise FileNotFoundError(f"{self.spec.role} model is not configured")
                if not path.is_file():
                    raise FileNotFoundError(f"Model weights do not exist at {path}")
                if path.stat().st_size < 1024:
                    raise ValueError(f"Model weights are not a valid checkpoint: {path}")
                from ultralytics import YOLO

                candidate = YOLO(str(path), task=self.spec.task)
                profile = configured_profile()
                candidate.predict(
                    source=np.zeros((64, 64, 3), dtype=np.uint8),
                    imgsz=64,
                    device=configured_device(),
                    verbose=False,
                    max_det=min(10, profile.maximum_detections),
                )
                self.model = candidate
                self.error = ""
                _log.info("Perception model ready role=%s model=%s", self.spec.role, path.name)
                return candidate
            except Exception as exc:
                self.error = f"{type(exc).__name__}: {exc}"
                if self.spec.required:
                    _log.exception("Required perception model failed role=%s", self.spec.role)
                else:
                    _log.warning(
                        "Optional perception model unavailable role=%s error=%s",
                        self.spec.role,
                        self.error,
                    )
                raise ModelUnavailableError(self.error) from exc

    def status(self) -> dict:
        path = self.spec.path
        if self.model is not None:
            state = "ready"
        elif path is None:
            state = "disabled"
        elif self.attempted:
            state = "unavailable"
        else:
            state = "configured"
        result = {
            "status": state,
            "role": self.spec.role,
            "task": self.spec.task,
            "model": path.name if path else "",
            "weightsPresent": bool(path and path.is_file()),
        }
        if path and path.is_file():
            result["weightsBytes"] = path.stat().st_size
        if self.error:
            result["error"] = self.error[:500]
        return result


def _spatial_position(box: dict) -> str:
    center = (box["left"] + box["right"]) / 2
    if center < 1 / 3:
        return "left"
    if center > 2 / 3:
        return "right"
    return "center"


def _visual_priority(box: dict, kind: str) -> str:
    """Prioritize lower/central large boxes without pretending this is depth."""
    width = max(0.0, box["right"] - box["left"])
    height = max(0.0, box["bottom"] - box["top"])
    area = width * height
    center = (box["left"] + box["right"]) / 2
    in_path = 0.18 <= center <= 0.82 and box["bottom"] >= 0.68
    if kind == "hazard" and in_path and area >= 0.015:
        return "high"
    if in_path and area >= 0.08:
        return "high"
    if in_path or area >= 0.04:
        return "medium"
    return "low"


def _display_class_name(value: str, kind: str) -> str:
    if kind != "traffic-sign":
        return value[:100]
    name = value.strip().lower()
    for prefix in ("prio_", "forb_", "info_", "warn_", "mand_"):
        if name.startswith(prefix):
            name = name.removeprefix(prefix)
            break
    specific = {
        "construction": "roadwork sign",
        "crosswalk": "pedestrian crossing sign",
        "children": "children crossing sign",
        "poor_road_surface": "poor road surface sign",
        "stop": "stop sign",
        "give_way": "yield sign",
    }
    if name in specific:
        return specific[name]
    return (name.replace("_", " ") + " sign")[:100]


def serialize_result(
    result, image_width: int, image_height: int, *, kind: str, source: str
) -> list[dict]:
    if image_width <= 0 or image_height <= 0:
        raise ValueError("Invalid image dimensions")
    detections = []
    for box in result.boxes[:100]:
        class_id = int(box.cls[0])
        confidence = float(box.conf[0])
        left, top, right, bottom = [float(value) for value in box.xyxy[0].tolist()]
        normalized = {
            "left": round(max(0.0, min(left / image_width, 1.0)), 4),
            "top": round(max(0.0, min(top / image_height, 1.0)), 4),
            "right": round(max(0.0, min(right / image_width, 1.0)), 4),
            "bottom": round(max(0.0, min(bottom / image_height, 1.0)), 4),
        }
        if normalized["left"] >= normalized["right"] or normalized["top"] >= normalized["bottom"]:
            continue
        detections.append(
            {
                "name": _display_class_name(str(result.names[class_id]), kind),
                "confidence": round(max(0.0, min(confidence, 1.0)), 3),
                "source": source[:100],
                "kind": kind,
                "spatialPosition": _spatial_position(normalized),
                "relativeProximity": "unknown",
                "visualPriority": _visual_priority(normalized, kind),
                "box": normalized,
            }
        )
    return detections


_GROUND_CLASSES = {
    "road",
    "sidewalk",
    "pavement",
    "path",
    "walkway",
    "crosswalk",
}


def _numpy_mask(value) -> np.ndarray:
    if hasattr(value, "detach"):
        value = value.detach()
    if hasattr(value, "cpu"):
        value = value.cpu()
    if hasattr(value, "numpy"):
        value = value.numpy()
    return np.asarray(value, dtype=np.float32)


def serialize_ground_segmentation(
    result, image_width: int, image_height: int, *, source: str
) -> dict:
    """Summarize only explicitly labeled ground masks without a safety claim."""
    semantic = getattr(result, "semantic_mask", None)
    if semantic is not None and getattr(semantic, "data", None) is not None:
        class_map = _numpy_mask(semantic.data)
        if class_map.ndim == 2 and class_map.size:
            if class_map.shape != (image_height, image_width):
                class_map = cv2.resize(
                    class_map,
                    (image_width, image_height),
                    interpolation=cv2.INTER_NEAREST,
                )
            class_map = class_map.astype(np.int32, copy=False)
            union = np.zeros((image_height, image_width), dtype=np.uint8)
            regions: list[dict] = []
            names = result.names
            for class_id in np.unique(class_map).tolist():
                if (isinstance(names, dict) and class_id not in names) or (
                    not isinstance(names, dict) and not 0 <= class_id < len(names)
                ):
                    continue
                name = str(names[class_id]).strip().lower()
                if name not in _GROUND_CLASSES:
                    continue
                binary = class_map == class_id
                if not np.any(binary):
                    continue
                union[binary] = 1
                center = binary[
                    int(image_height * 0.45) : image_height,
                    int(image_width * 0.30) : int(image_width * 0.70),
                ]
                regions.append(
                    {
                        "name": name,
                        # The predictor returns an argmax class map, not calibrated
                        # per-region confidence. Zero is an explicit unavailable value.
                        "confidence": 0.0,
                        "confidenceAvailable": False,
                        "coverage": round(float(binary.mean()), 4),
                        "centerCoverage": round(
                            float(center.mean()) if center.size else 0.0, 4
                        ),
                    }
                )
            center_union = union[
                int(image_height * 0.45) : image_height,
                int(image_width * 0.30) : int(image_width * 0.70),
            ]
            regions.sort(key=lambda item: item["centerCoverage"], reverse=True)
            return {
                "status": "observed" if regions else "no-supported-surface",
                "source": source[:100],
                "centerPathCoverage": round(
                    float(center_union.mean()) if center_union.size else 0.0, 4
                ),
                "regions": regions[:10],
            }

    masks = getattr(result, "masks", None)
    boxes = getattr(result, "boxes", None)
    if masks is None or boxes is None or getattr(masks, "data", None) is None:
        return {
            "status": "no-supported-surface",
            "source": source[:100],
            "centerPathCoverage": 0.0,
            "regions": [],
        }

    regions: list[dict] = []
    union = np.zeros((image_height, image_width), dtype=np.uint8)
    mask_data = masks.data
    maximum = min(len(mask_data), len(boxes), 20)
    for index in range(maximum):
        box = boxes[index]
        class_id = int(box.cls[0])
        name = str(result.names[class_id]).strip().lower()
        if name not in _GROUND_CLASSES:
            continue
        raw_mask = _numpy_mask(mask_data[index])
        if raw_mask.ndim != 2 or raw_mask.size == 0:
            continue
        resized = cv2.resize(
            raw_mask,
            (image_width, image_height),
            interpolation=cv2.INTER_NEAREST,
        )
        binary = resized >= 0.5
        if not np.any(binary):
            continue
        union[binary] = 1
        center = binary[
            int(image_height * 0.45) : image_height,
            int(image_width * 0.30) : int(image_width * 0.70),
        ]
        regions.append(
            {
                "name": name,
                "confidence": round(max(0.0, min(float(box.conf[0]), 1.0)), 3),
                "confidenceAvailable": True,
                "coverage": round(float(binary.mean()), 4),
                "centerCoverage": round(float(center.mean()) if center.size else 0.0, 4),
            }
        )
    center_union = union[
        int(image_height * 0.45) : image_height,
        int(image_width * 0.30) : int(image_width * 0.70),
    ]
    regions.sort(key=lambda item: item["centerCoverage"], reverse=True)
    return {
        "status": "observed" if regions else "no-supported-surface",
        "source": source[:100],
        "centerPathCoverage": round(
            float(center_union.mean()) if center_union.size else 0.0, 4
        ),
        "regions": regions[:10],
    }


class PerceptionEngine:
    def __init__(self) -> None:
        self.modules = {spec.role: UltralyticsModule(spec) for spec in configured_models()}
        self.depth = DepthEstimator(configured_depth_path(), configured_device())
        self.metric_depth = is_metric_model(self.depth.model_path)
        self._metrics = _Metrics()
        self._metrics_lock = Lock()
        self._sequence = 0

    def warm_required(self) -> None:
        self.modules["general"].load()

    def status(self) -> dict:
        return {
            "profile": configured_profile().name,
            "device": configured_device(),
            "models": {name: module.status() for name, module in self.modules.items()},
            "depth": self.depth.status(),
        }

    def metrics(self) -> dict:
        with self._metrics_lock:
            average = (
                self._metrics.total_ms / self._metrics.requests if self._metrics.requests else 0
            )
            recent = sorted(self._metrics.recent_ms)
            p95 = recent[ceil(len(recent) * 0.95) - 1] if recent else 0
            return {
                "requests": self._metrics.requests,
                "failures": self._metrics.failures,
                "averageProcessingMs": round(average, 1),
                "lastProcessingMs": self._metrics.last_ms,
                "maximumProcessingMs": self._metrics.maximum_ms,
                "recentSampleCount": len(recent),
                "p95ProcessingMs": p95,
            }

    def infer(self, image: np.ndarray) -> dict:
        started = perf_counter()
        used: list[str] = []
        self._sequence += 1
        profile = configured_profile()
        try:
            detections: list[dict] = []
            ground_segmentation = None
            path = None
            height, width = image.shape[:2]
            for role, kind in (
                ("general", "object"),
                ("hazard", "hazard"),
                ("traffic-sign", "traffic-sign"),
            ):
                module = self.modules[role]
                if role != "general" and not module.spec.configured:
                    continue
                try:
                    model = module.load()
                    results = model.predict(
                        source=image,
                        imgsz=profile.image_size,
                        conf=profile.confidence,
                        max_det=profile.maximum_detections,
                        device=configured_device(),
                        verbose=False,
                    )
                    if not results:
                        raise RuntimeError(f"{role} model returned no result object")
                    detections.extend(
                        serialize_result(
                            results[0],
                            width,
                            height,
                            kind=kind,
                            source=module.spec.path.stem,
                        )
                    )
                    used.append(role)
                except Exception as exc:
                    if module.spec.required:
                        raise
                    _log.warning(
                        "Optional perception inference skipped role=%s error=%s",
                        role,
                        exc,
                    )

            # Objects COCO does not know (dumbbell, door, stairs, keys, ...),
            # on the frames where depth does not run, so the two never add
            # up on one frame.
            vocabulary_every = extended_vocabulary_every()
            if vocabulary_every and self._sequence % vocabulary_every == 1 % vocabulary_every:
                try:
                    from open_vocabulary_search import open_vocabulary_search

                    detections.extend(open_vocabulary_search.detect_vocabulary(image))
                    used.append("extended-vocabulary")
                except Exception as exc:
                    _log.warning("Extended vocabulary unavailable: %s", exc)

            segmentation = self.modules["ground-segmentation"]
            if (
                segmentation.spec.configured
                and profile.segmentation_every
                and self._sequence % profile.segmentation_every == 0
            ):
                try:
                    model = segmentation.load()
                    results = model.predict(
                        source=image,
                        imgsz=profile.image_size,
                        conf=profile.confidence,
                        max_det=profile.maximum_detections,
                        device=configured_device(),
                        verbose=False,
                    )
                    if not results:
                        raise RuntimeError("ground-segmentation model returned no result")
                    ground_segmentation = serialize_ground_segmentation(
                        results[0], width, height, source=segmentation.spec.path.stem
                    )
                    used.append("ground-segmentation")
                except Exception as exc:
                    _log.warning("Ground segmentation unavailable: %s", exc)

            if (
                self.depth.model_path
                and profile.depth_every
                and self._sequence % profile.depth_every == 0
            ):
                try:
                    depth_map = self.depth.infer(image)
                    boxes = [item["box"] for item in detections]
                    if self.metric_depth:
                        distances = distances_for_boxes(depth_map, boxes)
                        ranks = [proximity_rank(value) for value in distances]
                        for item, distance in zip(detections, distances, strict=True):
                            if distance is not None:
                                item["distanceM"] = distance
                        path = path_summary(depth_map)
                        used.append("metric-depth")
                    else:
                        ranks = relative_proximity_for_boxes(depth_map, boxes)
                        used.append("relative-depth")
                    for item, rank in zip(detections, ranks, strict=True):
                        item["relativeProximity"] = rank
                        if rank == "near" and item["visualPriority"] == "medium":
                            item["visualPriority"] = "high"
                except Exception as exc:
                    _log.warning("Relative depth unavailable: %s", exc)

            priority_rank = {"high": 2, "medium": 1, "low": 0}
            kind_rank = {"hazard": 2, "traffic-sign": 1, "object": 0}
            detections.sort(
                key=lambda item: (
                    kind_rank.get(item["kind"], 0),
                    priority_rank.get(item["visualPriority"], 0),
                    item["confidence"],
                ),
                reverse=True,
            )

            elapsed_ms = round((perf_counter() - started) * 1000)
            self._record(elapsed_ms, failed=False)
            return {
                "objects": detections[: profile.maximum_detections],
                "processingMs": elapsed_ms,
                "profile": profile.name,
                "componentsUsed": used,
                "distanceUnit": "meters" if path is not None else "relative-only",
                "groundSegmentation": ground_segmentation,
                "depth": path,
            }
        except Exception:
            elapsed_ms = round((perf_counter() - started) * 1000)
            self._record(elapsed_ms, failed=True)
            raise

    def _record(self, elapsed_ms: int, *, failed: bool) -> None:
        with self._metrics_lock:
            self._metrics.requests += 1
            self._metrics.failures += int(failed)
            self._metrics.total_ms += elapsed_ms
            self._metrics.last_ms = elapsed_ms
            self._metrics.maximum_ms = max(self._metrics.maximum_ms, elapsed_ms)
            self._metrics.recent_ms.append(elapsed_ms)
