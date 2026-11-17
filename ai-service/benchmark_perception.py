"""Repeatable local latency/RSS comparison for existing YOLO checkpoints."""

from __future__ import annotations

import argparse
import json
import statistics
import tempfile
import time
from pathlib import Path

import cv2
import psutil
import yaml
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


def validate(model_path: Path, dataset_root: Path) -> dict:
    """Run a labeled smoke-test validation without triggering downloads."""
    split = "val"
    images = dataset_root / "images" / split
    labels = dataset_root / "labels" / split
    if not images.is_dir() and (dataset_root / "images" / "train2017").is_dir():
        split = "train2017"
        images = dataset_root / "images" / split
        labels = dataset_root / "labels" / split
    if not images.is_dir() or not labels.is_dir():
        raise FileNotFoundError(
            f"Expected a val or train2017 image/label split below {dataset_root}"
        )
    image_count = len(list(images.glob("*")))
    label_count = len(list(labels.glob("*.txt")))
    if image_count == 0 or label_count == 0:
        raise ValueError("Labeled validation dataset is empty")

    model = YOLO(str(model_path), task="detect")
    with tempfile.TemporaryDirectory(prefix="mmdb-yolo-validation-") as temporary:
        temporary_path = Path(temporary)
        data_file = temporary_path / "dataset.yaml"
        data_file.write_text(
            yaml.safe_dump(
                {
                    "path": dataset_root.as_posix(),
                    "train": f"images/{split}",
                    "val": f"images/{split}",
                    "names": model.names,
                },
                sort_keys=False,
            ),
            encoding="utf-8",
        )
        metrics = model.val(
            data=str(data_file),
            split="val",
            imgsz=640,
            batch=1,
            workers=0,
            device="cpu",
            plots=False,
            save=False,
            verbose=False,
            project=str(temporary_path),
            name=model_path.stem,
        )
    return {
        "dataset": dataset_root.name,
        "validationImages": image_count,
        "validationLabels": label_count,
        "precision": round(float(metrics.box.mp), 4),
        "recall": round(float(metrics.box.mr), 4),
        "map50": round(float(metrics.box.map50), 4),
        "map50To95": round(float(metrics.box.map), 4),
        "scope": "small labeled smoke test; not a production accuracy estimate",
    }


def benchmark_video(model_path: Path, video_path: Path, maximum_frames: int) -> dict:
    """Measure sparse frame inference through the same OpenCV/YOLO path as live video."""
    capture = cv2.VideoCapture(str(video_path))
    try:
        if not capture.isOpened():
            raise ValueError(f"Video could not be opened: {video_path}")
        total_frames = int(capture.get(cv2.CAP_PROP_FRAME_COUNT))
        fps = float(capture.get(cv2.CAP_PROP_FPS))
        width = int(capture.get(cv2.CAP_PROP_FRAME_WIDTH))
        height = int(capture.get(cv2.CAP_PROP_FRAME_HEIGHT))
        if total_frames <= 0:
            raise ValueError(f"Video reports no frames: {video_path}")
        sample_count = min(maximum_frames, total_frames)
        if sample_count == 1:
            indices = [0]
        else:
            indices = [
                round(index * (total_frames - 1) / (sample_count - 1))
                for index in range(sample_count)
            ]
        frames = []
        for index in indices:
            capture.set(cv2.CAP_PROP_POS_FRAMES, index)
            decoded, frame = capture.read()
            if not decoded or frame is None:
                raise ValueError(f"Video frame {index} could not be decoded")
            frames.append(frame)
    finally:
        capture.release()

    model = YOLO(str(model_path), task="detect")
    model.predict(frames[0], imgsz=640, device="cpu", verbose=False)
    process = psutil.Process()
    peak_rss = process.memory_info().rss
    latencies = []
    detection_counts = []
    classes: set[str] = set()
    for frame in frames:
        started = time.perf_counter()
        result = model.predict(frame, imgsz=640, device="cpu", verbose=False)[0]
        latencies.append((time.perf_counter() - started) * 1000)
        peak_rss = max(peak_rss, process.memory_info().rss)
        detection_counts.append(len(result.boxes))
        classes.update(result.names[int(box.cls[0])] for box in result.boxes)
    return {
        "video": video_path.name,
        "sourceFrames": total_frames,
        "sourceFps": round(fps, 3),
        "sourceResolution": [width, height],
        "sampledFrames": len(frames),
        "latencyMs": {
            "median": round(statistics.median(latencies), 1),
            "mean": round(statistics.mean(latencies), 1),
            "minimum": round(min(latencies), 1),
            "maximum": round(max(latencies), 1),
        },
        "processRssMiBPeak": round(peak_rss / 1024 / 1024, 1),
        "detectionsPerFrameMean": round(statistics.mean(detection_counts), 2),
        "classesObserved": sorted(classes),
        "accuracyMeasured": False,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--models", nargs="+", type=Path, required=True)
    parser.add_argument("--images", nargs="+", type=Path, required=True)
    parser.add_argument(
        "--labeled-dataset",
        type=Path,
        help="Optional local dataset root containing images/val and labels/val",
    )
    parser.add_argument("--video", type=Path)
    parser.add_argument("--video-frames", type=int, default=16)
    parser.add_argument("--warmups", type=int, default=1)
    parser.add_argument("--runs", type=int, default=8)
    args = parser.parse_args()
    if args.warmups < 0 or not 1 <= args.runs <= 100 or not 1 <= args.video_frames <= 100:
        parser.error("warmups must be non-negative; runs/video-frames must be 1..100")
    model_paths = [path.resolve() for path in args.models]
    report = {
        "device": "cpu",
        "models": [benchmark(path, args.images, args.warmups, args.runs) for path in model_paths],
    }
    if args.labeled_dataset:
        dataset_root = args.labeled_dataset.resolve()
        for model_report, model_path in zip(report["models"], model_paths, strict=True):
            model_report["labeledValidation"] = validate(model_path, dataset_root)
            model_report["accuracyMeasured"] = True
    if args.video:
        video_path = args.video.resolve()
        for model_report, model_path in zip(report["models"], model_paths, strict=True):
            model_report["videoBenchmark"] = benchmark_video(
                model_path, video_path, args.video_frames
            )
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
