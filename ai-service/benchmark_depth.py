"""Repeatable local benchmark for the configured relative-depth checkpoint."""

from __future__ import annotations

import argparse
import json
import statistics
import time
from pathlib import Path

import cv2
import numpy as np
import psutil

from depth_estimator import DepthEstimator


def benchmark(model_path: Path, image_path: Path, warmups: int, runs: int) -> dict:
    if not model_path.is_dir():
        raise FileNotFoundError(f"Model directory does not exist: {model_path}")
    image = cv2.imread(str(image_path))
    if image is None:
        raise FileNotFoundError(f"Image could not be decoded: {image_path}")

    estimator = DepthEstimator(model_path, "cpu")
    for _ in range(warmups):
        estimator.infer(image)

    process = psutil.Process()
    peak_rss = process.memory_info().rss
    latencies: list[float] = []
    output: np.ndarray | None = None
    cpu_started = time.process_time()
    for _ in range(runs):
        started = time.perf_counter()
        output = estimator.infer(image)
        latencies.append((time.perf_counter() - started) * 1000)
        peak_rss = max(peak_rss, process.memory_info().rss)

    assert output is not None
    finite = output[np.isfinite(output)]
    return {
        "model": model_path.name,
        "image": image_path.name,
        "inputShape": list(image.shape),
        "outputShape": list(output.shape),
        "samples": len(latencies),
        "latencyMs": {
            "median": round(statistics.median(latencies), 1),
            "mean": round(statistics.mean(latencies), 1),
            "minimum": round(min(latencies), 1),
            "maximum": round(max(latencies), 1),
        },
        "processCpuSeconds": round(time.process_time() - cpu_started, 3),
        "processRssMiBPeak": round(peak_rss / 1024 / 1024, 1),
        "relativeDepth": {
            "minimum": round(float(finite.min()), 4),
            "median": round(float(np.median(finite)), 4),
            "maximum": round(float(finite.max()), 4),
        },
        "distanceUnit": "relative-only",
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--image", type=Path, required=True)
    parser.add_argument("--warmups", type=int, default=1)
    parser.add_argument("--runs", type=int, default=5)
    args = parser.parse_args()
    if args.warmups < 0 or not 1 <= args.runs <= 100:
        parser.error("warmups must be non-negative and runs must be 1..100")
    print(
        json.dumps(
            benchmark(args.model.resolve(), args.image.resolve(), args.warmups, args.runs),
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
