"""Benchmark the configured OCR provider against local validation images."""

from __future__ import annotations

import argparse
import json
import statistics
import time
import unicodedata
from pathlib import Path

import psutil

from ocr_processor import recognize_text


def benchmark(image_path: Path, runs: int) -> dict:
    if not image_path.is_file():
        raise FileNotFoundError(f"Image does not exist: {image_path}")
    payload = image_path.read_bytes()
    process = psutil.Process()
    peak_rss = process.memory_info().rss
    latencies = []
    result = None
    for _ in range(runs):
        started = time.perf_counter()
        result = recognize_text(payload)
        latencies.append((time.perf_counter() - started) * 1000)
        peak_rss = max(peak_rss, process.memory_info().rss)
    assert result is not None
    text = result["text"]
    return {
        "image": image_path.name,
        "provider": result["provider"],
        "text": text,
        "lines": result["lines"],
        "containsArabic": any("ARABIC" in unicodedata.name(character, "") for character in text),
        "containsLatin": any(
            unicodedata.name(character, "").startswith("LATIN") for character in text
        ),
        "latencyMs": {
            "median": round(statistics.median(latencies), 1),
            "minimum": round(min(latencies), 1),
            "maximum": round(max(latencies), 1),
        },
        "processRssMiBPeak": round(peak_rss / 1024 / 1024, 1),
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--images", nargs="+", type=Path, required=True)
    parser.add_argument("--runs", type=int, default=2)
    args = parser.parse_args()
    if not 1 <= args.runs <= 20:
        parser.error("runs must be 1..20")
    print(
        json.dumps(
            {"images": [benchmark(path.resolve(), args.runs) for path in args.images]},
            ensure_ascii=False,
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
