"""Real-image qualification for the fail-closed privacy processor.

The source images stay in the ignored COCO128 validation directory. This tool
prints bounded aggregate evidence only and never writes input or output images.
"""

from __future__ import annotations

import hashlib
import json
import os
import time
from dataclasses import dataclass
from pathlib import Path

import cv2
import numpy as np

from perception_engine import PerceptionEngine
from privacy_processor import (
    PrivacyProcessingError,
    PrivacyProcessor,
    _expanded_box,
)


@dataclass(frozen=True)
class ValidationCase:
    name: str
    relative_path: str
    sha256: str
    minimum_faces: int
    minimum_people: int
    maximum_faces: int | None = None
    maximum_people: int | None = None


CASES = (
    ValidationCase(
        "visible-face",
        "datasets/coco128/images/train2017/000000000036.jpg",
        "2bb515b26d250fcdf16effa3a7280babe32ae9b6f7608563e53cd01f5cd66ad4",
        1,
        1,
    ),
    ValidationCase(
        "multiple-angled-faces",
        "datasets/coco128/images/train2017/000000000308.jpg",
        "07c410e96a812351bf385add8645b8dc2ed064902ff2ef01072be6351b428393",
        4,
        4,
    ),
    ValidationCase(
        "partly-obscured-edge-face",
        "datasets/coco128/images/train2017/000000000151.jpg",
        "b92d7d249e574fbd4ad8ba2fbc2c1879ca281b779f1276ac3daa0304b80039e4",
        1,
        0,
    ),
    ValidationCase(
        "people-without-detectable-faces",
        "datasets/coco128/images/train2017/000000000049.jpg",
        "bc1482d2cba6e4db671c8eedbc7c8d86e0a31c927587a24297647f530349fe7b",
        0,
        2,
        maximum_faces=0,
    ),
    ValidationCase(
        "no-person-no-face",
        "ai-service/test.jpg",
        "91825963d5e533ee5aa2f676bd906c9e1592dc2ad445013c06a8a36797b61d39",
        0,
        0,
        maximum_faces=0,
        maximum_people=0,
    ),
)


class _FailingGeneralModule:
    def load(self):
        raise RuntimeError("intentional person-model failure")


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _jpeg(image: np.ndarray) -> bytes:
    encoded, data = cv2.imencode(".jpg", image, [cv2.IMWRITE_JPEG_QUALITY, 85])
    if not encoded:
        raise AssertionError("baseline JPEG encoding failed")
    return data.tobytes()


def _mean_region_delta(
    baseline: np.ndarray,
    protected: np.ndarray,
    box: tuple[int, int, int, int],
) -> float:
    x, y, width, height = box
    before = baseline[y : y + height, x : x + width].astype(np.int16)
    after = protected[y : y + height, x : x + width].astype(np.int16)
    if before.size == 0 or before.shape != after.shape:
        raise AssertionError("privacy validation region is invalid")
    return float(np.mean(np.abs(before - after)))


def main() -> None:
    repository = Path(__file__).resolve().parent.parent
    required = [repository / case.relative_path for case in CASES]
    missing = [str(path) for path in required if not path.is_file()]
    if missing:
        raise SystemExit(
            "Privacy validation assets are missing. Run "
            ".\\tools\\download_yolo_benchmark_assets.ps1 first."
        )

    os.environ["MMDB_FACE_MODEL_PATH"] = str(
        repository / "ai-service" / "face_detection_yunet_2026may.onnx"
    )
    os.environ["YOLO_MODEL_PATH"] = str(repository / "ai-service" / "yolo11n.pt")
    processor = PrivacyProcessor(PerceptionEngine().modules["general"])
    evidence: list[dict[str, object]] = []

    for case, path in zip(CASES, required, strict=True):
        if _sha256(path) != case.sha256:
            raise AssertionError(f"unexpected validation image hash: {case.name}")
        image = cv2.imread(str(path), cv2.IMREAD_COLOR)
        if image is None:
            raise AssertionError(f"could not decode validation image: {case.name}")

        faces = processor._face_boxes(image)
        people = processor._person_boxes(image)
        if len(faces) < case.minimum_faces or len(people) < case.minimum_people:
            raise AssertionError(
                f"{case.name} detector coverage regressed: "
                f"faces={len(faces)} people={len(people)}"
            )
        if case.maximum_faces is not None and len(faces) > case.maximum_faces:
            raise AssertionError(f"{case.name} unexpectedly detected a face")
        if case.maximum_people is not None and len(people) > case.maximum_people:
            raise AssertionError(f"{case.name} unexpectedly detected a person")

        started = time.perf_counter()
        result = processor.process(image)
        elapsed_ms = round((time.perf_counter() - started) * 1000, 1)
        if result.face_count != len(faces) or result.person_count != len(people):
            raise AssertionError(f"{case.name} result counts changed between passes")
        protected = cv2.imdecode(
            np.frombuffer(result.jpeg, dtype=np.uint8), cv2.IMREAD_COLOR
        )
        baseline_bytes = _jpeg(image)
        baseline = cv2.imdecode(
            np.frombuffer(baseline_bytes, dtype=np.uint8), cv2.IMREAD_COLOR
        )
        if protected is None or baseline is None or protected.shape != image.shape:
            raise AssertionError(f"{case.name} returned an invalid protected JPEG")

        regions = [
            _expanded_box(box, image.shape[1], image.shape[0], 0.04)
            for box in people
        ] + [
            _expanded_box(box, image.shape[1], image.shape[0], 0.22)
            for box in faces
        ]
        deltas = [_mean_region_delta(baseline, protected, box) for box in regions]
        if regions:
            if result.jpeg == baseline_bytes or min(deltas) < 2.0:
                raise AssertionError(f"{case.name} did not materially anonymize every region")
        elif result.jpeg != baseline_bytes:
            raise AssertionError("no-person image changed without a detected privacy region")

        evidence.append(
            {
                "case": case.name,
                "faces": result.face_count,
                "people": result.person_count,
                "minimumRegionDelta": round(min(deltas), 2) if deltas else 0.0,
                "outputBytes": len(result.jpeg),
                "processingMs": elapsed_ms,
            }
        )

    failing = PrivacyProcessor(_FailingGeneralModule())
    failing._face_detector = processor._face_detector
    failure_image = cv2.imread(str(required[0]), cv2.IMREAD_COLOR)
    try:
        failing.process(failure_image)
    except PrivacyProcessingError:
        failure_closed = True
    else:
        failure_closed = False
    if not failure_closed:
        raise AssertionError("privacy processor failure did not fail closed")

    print(
        json.dumps(
            {
                "status": "passed",
                "version": "opencv-yunet-yolo-person-v1",
                "cases": evidence,
                "processorFailureClosed": failure_closed,
                "outputsWritten": False,
            },
            separators=(",", ":"),
            sort_keys=True,
        )
    )


if __name__ == "__main__":
    main()
