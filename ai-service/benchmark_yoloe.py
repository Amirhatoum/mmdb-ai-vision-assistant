"""Repeatable CPU benchmark for pinned YOLOE-26 on-demand object search."""

from __future__ import annotations

import argparse
import json
import statistics
import time
from pathlib import Path

import cv2
import psutil

from open_vocabulary_search import OpenVocabularySearch


def benchmark(
    model_path: Path,
    encoder_path: Path,
    image_path: Path,
    terms: list[str],
    warmups: int,
    runs: int,
) -> dict:
    image = cv2.imread(str(image_path))
    if image is None:
        raise FileNotFoundError(f"Image could not be decoded: {image_path}")
    runtime = OpenVocabularySearch(model_path, encoder_path, "cpu")
    process = psutil.Process()

    started = time.perf_counter()
    first = runtime.search(image, terms)
    first_ms = (time.perf_counter() - started) * 1000
    peak_rss = process.memory_info().rss
    for _ in range(warmups):
        runtime.search(image, terms)
        peak_rss = max(peak_rss, process.memory_info().rss)

    latencies: list[float] = []
    latest = first
    for _ in range(runs):
        started = time.perf_counter()
        latest = runtime.search(image, terms)
        latencies.append((time.perf_counter() - started) * 1000)
        peak_rss = max(peak_rss, process.memory_info().rss)

    return {
        "provider": latest["provider"],
        "model": latest["model"],
        "textEncoder": encoder_path.name,
        "image": image_path.name,
        "inputShape": list(image.shape),
        "query": latest["query"],
        "firstRequestMs": round(first_ms, 1),
        "warmSamples": len(latencies),
        "warmLatencyMs": {
            "median": round(statistics.median(latencies), 1),
            "mean": round(statistics.mean(latencies), 1),
            "minimum": round(min(latencies), 1),
            "maximum": round(max(latencies), 1),
        },
        "matchesInLastRun": len(latest["matches"]),
        "processRssMiBPeak": round(peak_rss / 1024 / 1024, 1),
        "scope": "explicit-on-demand-only",
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--encoder", type=Path, required=True)
    parser.add_argument("--image", type=Path, required=True)
    parser.add_argument("--term", action="append", required=True)
    parser.add_argument("--warmups", type=int, default=1)
    parser.add_argument("--runs", type=int, default=5)
    args = parser.parse_args()
    if args.warmups < 0 or not 1 <= args.runs <= 100:
        parser.error("warmups must be non-negative and runs must be 1..100")
    print(
        json.dumps(
            benchmark(
                args.model.resolve(),
                args.encoder.resolve(),
                args.image.resolve(),
                args.term,
                args.warmups,
                args.runs,
            ),
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
