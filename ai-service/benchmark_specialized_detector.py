"""Evaluate a pinned one-class detector on local YOLO-format held-out images."""

from __future__ import annotations

import argparse
import json
import statistics
import time
from pathlib import Path

import cv2
import psutil
from ultralytics import YOLO


def _labels(path: Path) -> list[tuple[float, float, float, float]]:
    boxes: list[tuple[float, float, float, float]] = []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        values = line.split()
        if len(values) != 5 or values[0] != "0":
            raise ValueError(f"Unsupported label at {path}:{number}")
        center_x, center_y, width, height = map(float, values[1:])
        boxes.append(
            (
                center_x - width / 2,
                center_y - height / 2,
                center_x + width / 2,
                center_y + height / 2,
            )
        )
    return boxes


def _iou(left: tuple[float, ...], right: tuple[float, ...]) -> float:
    intersection_width = max(0.0, min(left[2], right[2]) - max(left[0], right[0]))
    intersection_height = max(0.0, min(left[3], right[3]) - max(left[1], right[1]))
    intersection = intersection_width * intersection_height
    left_area = max(0.0, left[2] - left[0]) * max(0.0, left[3] - left[1])
    right_area = max(0.0, right[2] - right[0]) * max(0.0, right[3] - right[1])
    union = left_area + right_area - intersection
    return intersection / union if union else 0.0


def _match(
    expected: list[tuple[float, ...]], predicted: list[tuple[float, ...]], threshold: float
) -> tuple[int, int, int]:
    pairs = sorted(
        (
            (_iou(prediction, truth), prediction_index, truth_index)
            for prediction_index, prediction in enumerate(predicted)
            for truth_index, truth in enumerate(expected)
        ),
        reverse=True,
    )
    used_predictions: set[int] = set()
    used_truth: set[int] = set()
    for overlap, prediction_index, truth_index in pairs:
        if overlap < threshold:
            break
        if prediction_index in used_predictions or truth_index in used_truth:
            continue
        used_predictions.add(prediction_index)
        used_truth.add(truth_index)
    true_positive = len(used_predictions)
    return true_positive, len(predicted) - true_positive, len(expected) - true_positive


def evaluate(
    model_path: Path,
    dataset: Path,
    confidence: float,
    iou_threshold: float,
    image_size: int,
) -> dict:
    images = sorted(dataset.glob("*.jpg")) + sorted(dataset.glob("*.png"))
    if not images:
        raise FileNotFoundError(f"No validation images found in {dataset}")
    model = YOLO(str(model_path), task="detect")
    process = psutil.Process()
    latencies: list[float] = []
    true_positive = false_positive = false_negative = ground_truth = predictions = 0
    peak_rss = process.memory_info().rss

    for image_path in images:
        image = cv2.imread(str(image_path))
        if image is None:
            raise ValueError(f"Could not decode {image_path}")
        label_path = image_path.with_suffix(".txt")
        if not label_path.is_file():
            raise FileNotFoundError(f"Missing label for {image_path.name}")
        started = time.perf_counter()
        result = model.predict(
            image,
            imgsz=image_size,
            conf=confidence,
            device="cpu",
            verbose=False,
            max_det=100,
        )[0]
        latencies.append((time.perf_counter() - started) * 1000)
        peak_rss = max(peak_rss, process.memory_info().rss)
        height, width = image.shape[:2]
        detected = [
            (
                float(box.xyxy[0][0]) / width,
                float(box.xyxy[0][1]) / height,
                float(box.xyxy[0][2]) / width,
                float(box.xyxy[0][3]) / height,
            )
            for box in result.boxes
            if int(box.cls[0]) == 0
        ]
        expected = _labels(label_path)
        matched, extra, missed = _match(expected, detected, iou_threshold)
        true_positive += matched
        false_positive += extra
        false_negative += missed
        ground_truth += len(expected)
        predictions += len(detected)

    precision = true_positive / predictions if predictions else 0.0
    recall = true_positive / ground_truth if ground_truth else 0.0
    f1 = 2 * precision * recall / (precision + recall) if precision + recall else 0.0
    return {
        "model": model_path.name,
        "datasetDirectory": dataset.name,
        "sampleImages": len(images),
        "confidenceThreshold": confidence,
        "iouThreshold": iou_threshold,
        "groundTruthBoxes": ground_truth,
        "predictedBoxes": predictions,
        "truePositive": true_positive,
        "falsePositive": false_positive,
        "falseNegative": false_negative,
        "precision": round(precision, 4),
        "recall": round(recall, 4),
        "f1": round(f1, 4),
        "latencyMs": {
            "median": round(statistics.median(latencies), 1),
            "mean": round(statistics.mean(latencies), 1),
            "minimum": round(min(latencies), 1),
            "maximum": round(max(latencies), 1),
        },
        "processRssMiBPeak": round(peak_rss / 1024 / 1024, 1),
        "scope": "small held-out sample; not a full benchmark or safety certification",
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True, type=Path)
    parser.add_argument("--dataset", required=True, type=Path)
    parser.add_argument("--confidence", type=float, default=0.25)
    parser.add_argument("--iou", type=float, default=0.5)
    parser.add_argument("--image-size", type=int, default=640)
    args = parser.parse_args()
    if not 0 < args.confidence <= 1 or not 0 < args.iou <= 1:
        parser.error("confidence and iou must be in (0, 1]")
    print(
        json.dumps(
            evaluate(
                args.model.resolve(),
                args.dataset.resolve(),
                args.confidence,
                args.iou,
                args.image_size,
            ),
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
