"""Modular, bounded local perception used by the authenticated vision API."""

from __future__ import annotations

import logging
from dataclasses import dataclass
from threading import Lock
from time import perf_counter

import numpy as np

from depth_estimator import DepthEstimator, DepthUnavailableError
from perception_config import (
    ModelSpec,
    configured_depth_path,
    configured_device,
    configured_models,
    configured_profile,
)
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
                "name": str(result.names[class_id])[:100],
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


class PerceptionEngine:
    def __init__(self) -> None:
        self.modules = {spec.role: UltralyticsModule(spec) for spec in configured_models()}
        self.depth = DepthEstimator(configured_depth_path(), configured_device())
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
            return {
                "requests": self._metrics.requests,
                "failures": self._metrics.failures,
                "averageProcessingMs": round(average, 1),
                "lastProcessingMs": self._metrics.last_ms,
                "maximumProcessingMs": self._metrics.maximum_ms,
            }

    def infer(self, image: np.ndarray) -> dict:
        started = perf_counter()
        used: list[str] = []
        self._sequence += 1
        profile = configured_profile()
        try:
            detections: list[dict] = []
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
                except ModelUnavailableError:
                    if module.spec.required:
                        raise
                    continue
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
                        results[0], width, height, kind=kind, source=module.spec.path.stem
                    )
                )
                used.append(role)

            if (
                self.depth.model_path
                and profile.depth_every
                and self._sequence % profile.depth_every == 0
            ):
                try:
                    depth_map = self.depth.infer(image)
                    ranks = relative_proximity_for_boxes(
                        depth_map, [item["box"] for item in detections]
                    )
                    for item, rank in zip(detections, ranks, strict=True):
                        item["relativeProximity"] = rank
                        if rank == "near" and item["visualPriority"] == "medium":
                            item["visualPriority"] = "high"
                    used.append("relative-depth")
                except DepthUnavailableError as exc:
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
                "distanceUnit": "relative-only",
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
