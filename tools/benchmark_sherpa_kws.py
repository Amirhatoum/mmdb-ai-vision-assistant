"""Benchmark the pinned sherpa-onnx wake-word model on PCM WAV files."""

from __future__ import annotations

import argparse
import json
import statistics
import time
import wave
from pathlib import Path

import numpy as np
import psutil
import sherpa_onnx


def build_spotter(model_dir: Path) -> sherpa_onnx.KeywordSpotter:
    return sherpa_onnx.KeywordSpotter(
        tokens=str(model_dir / "tokens.txt"),
        encoder=str(model_dir / "encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx"),
        decoder=str(model_dir / "decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx"),
        joiner=str(model_dir / "joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx"),
        keywords_file=str(model_dir / "keywords-mmdb.txt"),
        num_threads=2,
        keywords_score=1.5,
        keywords_threshold=0.25,
        num_trailing_blanks=2,
    )


def read_pcm(path: Path) -> tuple[int, np.ndarray]:
    with wave.open(str(path), "rb") as source:
        if source.getnchannels() != 1 or source.getsampwidth() != 2:
            raise ValueError(f"{path} must be mono 16-bit PCM")
        sample_rate = source.getframerate()
        pcm = np.frombuffer(source.readframes(source.getnframes()), dtype="<i2")
    return sample_rate, pcm.astype(np.float32) / 32768.0


def detect(
    spotter: sherpa_onnx.KeywordSpotter,
    sample_rate: int,
    samples: np.ndarray,
) -> str:
    stream = spotter.create_stream()
    chunk_size = max(1, sample_rate // 10)
    padded = np.concatenate((samples, np.zeros(int(sample_rate * 0.6), np.float32)))
    keyword = ""
    for start in range(0, len(padded), chunk_size):
        stream.accept_waveform(sample_rate, padded[start : start + chunk_size])
        while spotter.is_ready(stream):
            spotter.decode_stream(stream)
        result = spotter.get_result(stream)
        if result:
            keyword = result
            spotter.reset_stream(stream)
            break
    stream.input_finished()
    while spotter.is_ready(stream):
        spotter.decode_stream(stream)
    return keyword or spotter.get_result(stream)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--model-dir", required=True, type=Path)
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("wav", nargs="+", type=Path)
    args = parser.parse_args()

    started = time.perf_counter()
    spotter = build_spotter(args.model_dir)
    load_ms = (time.perf_counter() - started) * 1000
    process = psutil.Process()
    rows = []
    for path in args.wav:
        sample_rate, samples = read_pcm(path)
        timings = []
        outputs = []
        for _ in range(args.runs):
            started = time.perf_counter()
            outputs.append(detect(spotter, sample_rate, samples))
            timings.append((time.perf_counter() - started) * 1000)
        rows.append(
            {
                "file": str(path),
                "audioSeconds": round(len(samples) / sample_rate, 3),
                "detected": outputs[-1],
                "detections": outputs,
                "medianMs": round(statistics.median(timings), 2),
                "minMs": round(min(timings), 2),
                "maxMs": round(max(timings), 2),
                "medianRtf": round(
                    statistics.median(timings) / 1000 / (len(samples) / sample_rate),
                    4,
                ),
            }
        )
    print(
        json.dumps(
            {
                "runtime": f"sherpa-onnx {sherpa_onnx.__version__}",
                "loadMs": round(load_ms, 2),
                "rssMiB": round(process.memory_info().rss / 1024 / 1024, 2),
                "results": rows,
            },
            ensure_ascii=False,
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
