"""Fail-closed in-memory privacy processing for persisted visual memories."""

from __future__ import annotations

import hashlib
import os
from dataclasses import dataclass
from threading import Lock

import cv2
import numpy as np

from perception_config import (
    configured_device,
    configured_face_model_path,
    configured_profile,
)


class PrivacyProcessingError(RuntimeError):
    """Raised when a frame cannot be safely processed for persistence."""


@dataclass(frozen=True)
class PrivacyResult:
    jpeg: bytes
    face_count: int
    person_count: int
    version: str = "opencv-yunet-yolo-head-v2"


def face_score_threshold() -> float:
    """YuNet confidence needed to blur a face.

    0.5 (was 0.75): on 400 WIDER FACE photos at phone size it found 78% of
    faces of 24 px or more instead of 66%; the cost is a few blurred patches
    that are not faces, the safe direction for privacy
    (docs/VISION_BENCHMARKS_2026-12-01.md).
    """
    try:
        value = float(os.getenv("MMDB_FACE_SCORE_THRESHOLD", "0.5"))
    except ValueError:
        value = 0.5
    return min(max(value, 0.3), 0.95)


class PrivacyProcessor:
    def __init__(self, general_module) -> None:
        self._general_module = general_module
        self._face_detector = None
        self._lock = Lock()
        # One OpenCV detector object: setInputSize + detect must not
        # interleave between the memory and live-view routes.
        self._detect_lock = Lock()

    def _load_face_detector(self):
        if self._face_detector is not None:
            return self._face_detector
        with self._lock:
            if self._face_detector is not None:
                return self._face_detector
            path = configured_face_model_path()
            if path is None or not path.is_file():
                raise PrivacyProcessingError("YuNet face detector is not configured")
            expected = os.getenv(
                "MMDB_FACE_MODEL_SHA256",
                "ebafce4e3c118d6554634be5c27ab333b4c047a9a8c3faf1d7cf93101c22f0f0",
            ).strip().lower()
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            if expected and digest != expected:
                raise PrivacyProcessingError("YuNet face detector checksum mismatch")
            try:
                detector = cv2.FaceDetectorYN.create(
                    model=str(path),
                    config="",
                    input_size=(320, 320),
                    score_threshold=face_score_threshold(),
                    nms_threshold=0.3,
                    top_k=5000,
                    backend_id=0,
                    target_id=0,
                )
            except Exception as exc:
                raise PrivacyProcessingError("YuNet face detector failed to load") from exc
            self._face_detector = detector
            return detector

    def _face_boxes(self, image: np.ndarray) -> list[tuple[int, int, int, int]]:
        detector = self._load_face_detector()
        height, width = image.shape[:2]
        try:
            with self._detect_lock:
                detector.setInputSize((width, height))
                _, detected = detector.detect(image)
        except Exception as exc:
            raise PrivacyProcessingError("YuNet face detection failed") from exc
        if detected is None:
            return []
        return _deduplicate_boxes(
            [
                (
                    int(round(face[0])),
                    int(round(face[1])),
                    int(round(face[2])),
                    int(round(face[3])),
                )
                for face in detected
                if len(face) >= 15 and float(face[14]) >= face_score_threshold()
            ]
        )

    def _person_boxes(self, image: np.ndarray) -> list[tuple[int, int, int, int]]:
        try:
            model = self._general_module.load()
            profile = configured_profile()
            results = model.predict(
                source=image,
                imgsz=profile.image_size,
                device=configured_device(),
                verbose=False,
                max_det=profile.maximum_detections,
            )
        except Exception as exc:
            raise PrivacyProcessingError("person anonymization model failed") from exc
        boxes: list[tuple[int, int, int, int]] = []
        for result in results:
            for box in result.boxes:
                class_id = int(box.cls[0])
                if str(result.names[class_id]).lower() != "person" or float(box.conf[0]) < 0.35:
                    continue
                left, top, right, bottom = [int(round(value)) for value in box.xyxy[0].tolist()]
                boxes.append((left, top, right - left, bottom - top))
        return _deduplicate_boxes(boxes)

    def face_boxes_normalized(self, image: np.ndarray) -> list[dict]:
        """Face boxes for blurring live caregiver views, as 0-1 fractions."""
        if image is None or image.ndim != 3 or image.shape[2] != 3 or image.size == 0:
            raise PrivacyProcessingError("invalid privacy input image")
        height, width = image.shape[:2]
        boxes = []
        for x, y, box_width, box_height in self._face_boxes(image):
            left = min(max(x / width, 0.0), 1.0)
            top = min(max(y / height, 0.0), 1.0)
            right = min(max((x + box_width) / width, 0.0), 1.0)
            bottom = min(max((y + box_height) / height, 0.0), 1.0)
            if right > left and bottom > top:
                boxes.append(
                    {"left": round(left, 4), "top": round(top, 4),
                     "right": round(right, 4), "bottom": round(bottom, 4)}
                )
        return boxes[:50]

    def process(self, image: np.ndarray) -> PrivacyResult:
        if image is None or image.ndim != 3 or image.shape[2] != 3 or image.size == 0:
            raise PrivacyProcessingError("invalid privacy input image")
        try:
            faces = self._face_boxes(image)
            people = self._person_boxes(image)
            protected = image.copy()
            height, width = protected.shape[:2]
            # Only faces are hidden, not whole people. A person whose face
            # the face detector missed (profile, facing away, far) gets the
            # head area of their box hidden instead.
            for box in people:
                if any(_contains_center(box, face) for face in faces):
                    continue
                _anonymize_region(
                    protected, _expanded_box(_head_box(box), width, height, 0.1)
                )
            for box in faces:
                _anonymize_region(protected, _expanded_box(box, width, height, 0.22))
            encoded, data = cv2.imencode(".jpg", protected, [cv2.IMWRITE_JPEG_QUALITY, 85])
            if not encoded or data.size == 0:
                raise PrivacyProcessingError("protected JPEG encoding failed")
            return PrivacyResult(
                jpeg=data.tobytes(),
                face_count=len(faces),
                person_count=len(people),
            )
        except PrivacyProcessingError:
            raise
        except Exception as exc:
            raise PrivacyProcessingError("privacy processing failed") from exc


def _expanded_box(
    box: tuple[int, int, int, int],
    image_width: int,
    image_height: int,
    ratio: float,
) -> tuple[int, int, int, int]:
    x, y, width, height = box
    extra_x = int(width * ratio)
    extra_y = int(height * ratio)
    left = max(0, x - extra_x)
    top = max(0, y - extra_y)
    right = min(image_width, x + width + extra_x)
    bottom = min(image_height, y + height + extra_y)
    return left, top, max(0, right - left), max(0, bottom - top)


def _head_box(person: tuple[int, int, int, int]) -> tuple[int, int, int, int]:
    """Where the head is in a person box: the middle half of its width at the
    top, about as tall as wide (at most a quarter of the box)."""
    x, y, width, height = person
    head_width = max(1, int(width * 0.5))
    head_height = max(1, min(int(height * 0.25), int(head_width * 1.3)))
    return x + (width - head_width) // 2, y, head_width, head_height


def _contains_center(
    outer: tuple[int, int, int, int], inner: tuple[int, int, int, int]
) -> bool:
    x, y, width, height = outer
    center_x = inner[0] + inner[2] / 2
    center_y = inner[1] + inner[3] / 2
    return x <= center_x <= x + width and y <= center_y <= y + height


def _intersection_over_union(
    left: tuple[int, int, int, int], right: tuple[int, int, int, int]
) -> float:
    lx, ly, lw, lh = left
    rx, ry, rw, rh = right
    intersection_width = max(0, min(lx + lw, rx + rw) - max(lx, rx))
    intersection_height = max(0, min(ly + lh, ry + rh) - max(ly, ry))
    intersection = intersection_width * intersection_height
    union = lw * lh + rw * rh - intersection
    return intersection / union if union > 0 else 0.0


def _deduplicate_boxes(
    boxes: list[tuple[int, int, int, int]],
) -> list[tuple[int, int, int, int]]:
    result: list[tuple[int, int, int, int]] = []
    for box in sorted(boxes, key=lambda item: item[2] * item[3], reverse=True):
        if box[2] <= 0 or box[3] <= 0:
            continue
        if any(_intersection_over_union(box, existing) >= 0.45 for existing in result):
            continue
        result.append(box)
    return result


def _anonymize_region(image: np.ndarray, box: tuple[int, int, int, int]) -> None:
    x, y, width, height = box
    if width < 2 or height < 2:
        return
    region = image[y : y + height, x : x + width]
    if region.size == 0:
        return
    pixel_width = max(1, min(16, width // 10))
    pixel_height = max(1, min(16, height // 10))
    reduced = cv2.resize(region, (pixel_width, pixel_height), interpolation=cv2.INTER_AREA)
    pixelated = cv2.resize(reduced, (width, height), interpolation=cv2.INTER_NEAREST)
    kernel = max(9, min(51, (min(width, height) // 3) | 1))
    image[y : y + height, x : x + width] = cv2.GaussianBlur(
        pixelated, (kernel, kernel), 0
    )
