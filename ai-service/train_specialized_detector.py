"""Reproducible YOLO26 fine-tuning entry point for an approved local dataset."""

from __future__ import annotations

import argparse
import json
from pathlib import Path

from ultralytics import YOLO


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--data", type=Path, required=True)
    parser.add_argument("--epochs", type=int, default=100)
    parser.add_argument("--image-size", type=int, default=640)
    parser.add_argument("--device", default="cpu")
    parser.add_argument("--project", type=Path, default=Path("runs/mmdb-specialized"))
    parser.add_argument("--name", required=True)
    args = parser.parse_args()
    if not args.base.is_file() or not args.data.is_file():
        parser.error("--base checkpoint and --data YAML must already exist locally")
    if not 1 <= args.epochs <= 1000 or not 320 <= args.image_size <= 1536:
        parser.error("epochs or image size is outside the supported safety bounds")

    model = YOLO(str(args.base.resolve()), task="detect")
    train_result = model.train(
        data=str(args.data.resolve()),
        epochs=args.epochs,
        imgsz=args.image_size,
        device=args.device,
        project=str(args.project.resolve()),
        name=args.name,
        exist_ok=False,
    )
    validation = model.val(data=str(args.data.resolve()), device=args.device)
    print(
        json.dumps(
            {
                "trainingDirectory": str(train_result.save_dir),
                "map50": float(validation.box.map50),
                "map50to95": float(validation.box.map),
                "classes": model.names,
            },
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
