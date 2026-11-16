"""Repeatable local latency/RSS comparison for existing YOLO checkpoints."""

from __future__ import annotations

import argparse
import json
import statistics
import time
from pathlib import Path

import psutil
from ultralytics import YOLO


def benchmark(model_path: Path, images: list[Path], warmups: int, runs: int) -> dict:
    if not model_path.is_file():
        raise FileNotFoundError(f"Checkpoint does not exist: {model_path}")
    for image in images:
        if not image.is_file():
            raise FileNotFoundError(f"Image does not exist: {image}")

    model = YOLO(str(model_path), task="detect")
    for _ in range(warmups):
        for image in images:
            model.predict(str(image), imgsz=640, device="cpu", verbose=False)

    process = psutil.Process()
    latencies = []
    detections = {}
    peak_rss = process.memory_info().rss
    cpu_started = time.process_time()
    for _ in range(runs):
        for image in images:
            started = time.perf_counter()
            result = model.predict(str(image), imgsz=640, device="cpu", verbose=False)[0]
            latencies.append((time.perf_counter() - started) * 1000)
            peak_rss = max(peak_rss, process.memory_info().rss)
            detections[image.name] = [
                {
                    "name": result.names[int(box.cls[0])],
                    "confidence": round(float(box.conf[0]), 3),
                }
                for box in result.boxes
            ]
    cpu_seconds = time.process_time() - cpu_started
    return {
        "model": model_path.name,
        "weightsBytes": model_path.stat().st_size,
        "images": len(images),
        "samples": len(latencies),
        "latencyMs": {
            "median": round(statistics.median(latencies), 1),
            "mean": round(statistics.mean(latencies), 1),
            "minimum": round(min(latencies), 1),
            "maximum": round(max(latencies), 1),
        },
        "processCpuSeconds": round(cpu_seconds, 3),
        "processRssMiBPeak": round(peak_rss / 1024 / 1024, 1),
        "detectionsLastRun": detections,
        "accuracyMeasured": False,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--models", nargs="+", type=Path, required=True)
    parser.add_argument("--images", nargs="+", type=Path, required=True)
    parser.add_argument("--warmups", type=int, default=1)
    parser.add_argument("--runs", type=int, default=8)
    args = parser.parse_args()
    if args.warmups < 0 or not 1 <= args.runs <= 100:
        parser.error("warmups must be non-negative and runs must be 1..100")
    report = {
        "device": "cpu",
        "models": [
            benchmark(path.resolve(), args.images, args.warmups, args.runs) for path in args.models
        ],
    }
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
