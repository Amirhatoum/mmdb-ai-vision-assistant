"""Benchmark whisper.cpp latency, peak RSS and labeled word error rate."""

from __future__ import annotations

import argparse
import json
import os
import statistics
import subprocess
import tempfile
import time
import unicodedata
import wave
from pathlib import Path

import psutil


def normalized_words(text: str) -> list[str]:
    text = unicodedata.normalize("NFKC", text).lower()
    text = "".join(
        character
        for character in text
        if not ("\u0610" <= character <= "\u061a")
        and not ("\u064b" <= character <= "\u065f")
        and character != "\u0670"
    )
    text = text.translate(str.maketrans("أإآٱى", "ااااي"))
    text = "".join(
        " " if unicodedata.category(character).startswith(("P", "S")) else character
        for character in text
    )
    return text.split()


def word_error_rate(reference: str, hypothesis: str) -> float:
    expected = normalized_words(reference)
    actual = normalized_words(hypothesis)
    previous = list(range(len(actual) + 1))
    for row, expected_word in enumerate(expected, start=1):
        current = [row]
        for column, actual_word in enumerate(actual, start=1):
            current.append(
                min(
                    current[-1] + 1,
                    previous[column] + 1,
                    previous[column - 1] + (expected_word != actual_word),
                )
            )
        previous = current
    return previous[-1] / max(1, len(expected))


def wav_duration(path: Path) -> float:
    with wave.open(str(path), "rb") as source:
        return source.getnframes() / source.getframerate()


def run_once(
    binary: Path,
    model: Path,
    audio: Path,
    language: str,
    threads: int,
) -> dict:
    with tempfile.TemporaryDirectory(prefix="mmdb-whisper-benchmark-") as temporary:
        output = Path(temporary) / "transcript"
        command = [
            str(binary),
            "-m",
            str(model),
            "-f",
            str(audio),
            "-l",
            language,
            "-t",
            str(threads),
            "-ng",
            "-np",
            "-nt",
            "-oj",
            "-of",
            str(output),
        ]
        environment = os.environ.copy()
        if os.name != "nt":
            environment["LD_LIBRARY_PATH"] = str(binary.parent)
        options: dict = {
            "cwd": str(binary.parent),
            "stdout": subprocess.DEVNULL,
            "stderr": subprocess.DEVNULL,
            "env": environment,
        }
        if os.name == "nt":
            options["creationflags"] = subprocess.CREATE_NO_WINDOW
        process = psutil.Popen(command, **options)
        started = time.perf_counter()
        peak_rss = 0
        last_cpu_seconds = 0.0
        while process.poll() is None:
            try:
                peak_rss = max(peak_rss, process.memory_info().rss)
                cpu = process.cpu_times()
                last_cpu_seconds = cpu.user + cpu.system
            except psutil.Error:
                pass
            time.sleep(0.02)
        elapsed = time.perf_counter() - started
        if process.returncode != 0:
            raise RuntimeError(f"whisper.cpp exited with {process.returncode}")
        payload = json.loads(output.with_suffix(".json").read_text(encoding="utf-8"))
        transcript = " ".join(
            str(segment.get("text", "")).strip()
            for segment in payload.get("transcription", [])
            if isinstance(segment, dict)
        ).strip()
        return {
            "text": transcript,
            "elapsedMs": round(elapsed * 1000, 2),
            "peakRssMiB": round(peak_rss / 1024 / 1024, 2),
            "averageCpuCores": round(last_cpu_seconds / max(elapsed, 0.001), 2),
        }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--binary", required=True, type=Path)
    parser.add_argument("--model", required=True, type=Path)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--threads", type=int, default=4)
    parser.add_argument(
        "--sample",
        action="append",
        required=True,
        help="WAV::language::reference-text-file",
    )
    args = parser.parse_args()

    rows = []
    for raw_sample in args.sample:
        audio_name, language, reference_name = raw_sample.split("::", 2)
        audio = Path(audio_name).resolve()
        reference = Path(reference_name).read_text(encoding="utf-8").strip()
        runs = [
            run_once(
                args.binary.resolve(),
                args.model.resolve(),
                audio,
                language,
                args.threads,
            )
            for _ in range(args.runs)
        ]
        transcript = runs[-1]["text"]
        duration = wav_duration(audio)
        elapsed_values = [run["elapsedMs"] for run in runs]
        rows.append(
            {
                "audio": str(audio),
                "language": language,
                "durationSeconds": round(duration, 3),
                "reference": reference,
                "transcript": transcript,
                "wordErrorRate": round(word_error_rate(reference, transcript), 4),
                "medianMs": round(statistics.median(elapsed_values), 2),
                "medianRtf": round(
                    statistics.median(elapsed_values) / 1000 / duration,
                    4,
                ),
                "peakRssMiB": max(run["peakRssMiB"] for run in runs),
                "peakAverageCpuCores": max(run["averageCpuCores"] for run in runs),
                "gpu": "disabled (-ng)",
            }
        )
    print(
        json.dumps(
            {
                "runtime": "whisper.cpp",
                "model": str(args.model),
                "threads": args.threads,
                "results": rows,
            },
            ensure_ascii=False,
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
