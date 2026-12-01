"""Validated, environment-driven configuration for local perception models."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class PerformanceProfile:
    name: str
    image_size: int
    confidence: float
    maximum_detections: int
    depth_every: int
    segmentation_every: int


PROFILES = {
    "low-resource": PerformanceProfile("low-resource", 416, 0.40, 24, 0, 0),
    "balanced": PerformanceProfile("balanced", 640, 0.35, 32, 3, 3),
    "high-performance": PerformanceProfile("high-performance", 768, 0.30, 40, 2, 2),
}


def configured_profile() -> PerformanceProfile:
    name = os.getenv("MMDB_PERCEPTION_PROFILE", "balanced").strip().lower()
    profile = PROFILES.get(name, PROFILES["balanced"])
    # MMDB_DEPTH_EVERY overrides how often depth runs (every Nth frame,
    # 1-10); obstacle warnings need it more often than the profile default.
    raw = os.getenv("MMDB_DEPTH_EVERY", "").strip()
    if raw.isdigit() and 1 <= int(raw) <= 10:
        from dataclasses import replace

        profile = replace(profile, depth_every=int(raw))
    return profile


def extended_vocabulary_every() -> int:
    """Run the YOLOE extra vocabulary on every Nth frame (0 = off)."""
    raw = os.getenv("MMDB_EXTENDED_VOCABULARY_EVERY", "0").strip()
    if raw.isdigit() and 0 <= int(raw) <= 10:
        return int(raw)
    return 0


def configured_device() -> str:
    return os.getenv("YOLO_DEVICE", "cpu").strip() or "cpu"


def _local_path(environment_name: str, default: str = "") -> Path | None:
    configured = os.getenv(environment_name, default).strip()
    if not configured:
        return None
    path = Path(configured).expanduser()
    if not path.is_absolute():
        path = Path(__file__).resolve().parent / path
    return path.resolve()


@dataclass(frozen=True)
class ModelSpec:
    role: str
    path: Path | None
    task: str
    required: bool = False

    @property
    def configured(self) -> bool:
        return self.path is not None


def _environment_flag(name: str) -> bool:
    return os.getenv(name, "").strip().lower() in {"1", "true", "yes", "on"}


def specialized_perception_enabled() -> bool:
    """Pothole, traffic-sign and road-segmentation models are research-only.

    They are excluded from the release pipeline unless explicitly re-enabled,
    even when their checkpoint paths are configured. Assets stay on disk.
    """
    return _environment_flag("MMDB_SPECIALIZED_PERCEPTION_ENABLED")


def depth_enabled() -> bool:
    """Relative depth is opt-in: it cost ~0.6-2.5 s per scheduled frame."""
    return _environment_flag("MMDB_DEPTH_ENABLED")


def configured_models() -> tuple[ModelSpec, ...]:
    """Return model roles without downloading or guessing any checkpoint."""
    specialized = specialized_perception_enabled()

    def optional(environment_name: str, default: str) -> Path | None:
        return _local_path(environment_name, default) if specialized else None

    return (
        ModelSpec(
            role="general",
            path=_local_path("YOLO_MODEL_PATH", "yolo11n.pt"),
            task="detect",
            required=True,
        ),
        ModelSpec(
            role="hazard",
            path=optional(
                "MMDB_HAZARD_MODEL_PATH",
                "models/hazards/pothole-yolo11n.pt",
            ),
            task="detect",
        ),
        ModelSpec(
            role="traffic-sign",
            path=optional(
                "MMDB_TRAFFIC_SIGN_MODEL_PATH",
                "models/traffic-signs/streetsignsense-yolo12n.pt",
            ),
            task="detect",
        ),
        ModelSpec(
            role="ground-segmentation",
            path=optional(
                "MMDB_SEGMENTATION_MODEL_PATH",
                "models/yolo26-semantic/yolo26n-sem.pt",
            ),
            task="semantic",
        ),
    )


def configured_depth_path() -> Path | None:
    if not depth_enabled():
        return None
    return _local_path("MMDB_DEPTH_MODEL_PATH")


def configured_face_model_path() -> Path | None:
    return _local_path("MMDB_FACE_MODEL_PATH", "face_detection_yunet_2026may.onnx")
