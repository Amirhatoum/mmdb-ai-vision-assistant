"""Optional local Depth Anything V2 adapter.

The adapter never downloads a model. Configure MMDB_DEPTH_MODEL_PATH with a
local Transformers-compatible Depth Anything V2 directory and install the
optional depth requirements before enabling it.
"""

from __future__ import annotations

import os
from pathlib import Path
from threading import Lock

import cv2
import numpy as np


class DepthUnavailableError(RuntimeError):
    pass


_DEFAULT_INPUT_SIZE = 392
_MINIMUM_INPUT_SIZE = 224
_MAXIMUM_INPUT_SIZE = 518  # The checkpoint's native processor size.
_PATCH_SIZE = 14


def configured_input_size(value: str | None = None) -> int:
    """Return the bounded square input size for Depth Anything V2.

    Live phone frames arrive at 270x480, so the checkpoint's native 518 short
    side upsamples every frame. On 40 COCO128 images resized to a 270-pixel
    short side, 392 kept 149/153 (97.4%) near/mid/far ranks identical to 518
    while cutting median depth time from 1016 ms to 587 ms (max 2271 ms to
    806 ms) under the Compose 4-CPU limit.
    """
    raw = os.getenv("MMDB_DEPTH_INPUT_SIZE", "") if value is None else value
    try:
        size = int(raw) if raw.strip() else _DEFAULT_INPUT_SIZE
    except ValueError:
        size = _DEFAULT_INPUT_SIZE
    size = min(max(size, _MINIMUM_INPUT_SIZE), _MAXIMUM_INPUT_SIZE)
    return size - size % _PATCH_SIZE


class DepthEstimator:
    def __init__(self, model_path: Path | None, device: str) -> None:
        self.model_path = model_path
        self.device = device
        self.input_size = configured_input_size()
        self._processor = None
        self._model = None
        self._attempted = False
        self._error = ""
        self._lock = Lock()

    def status(self) -> dict:
        if self._model is not None:
            state = "ready"
        elif self.model_path is None:
            state = "disabled"
        elif self._attempted:
            state = "unavailable"
        else:
            state = "configured"
        result = {
            "status": state,
            "model": self.model_path.name if self.model_path else "",
            "distanceUnit": "relative-only",
            "inputSize": self.input_size,
        }
        if self._error:
            result["error"] = self._error[:500]
        return result

    def _load(self) -> None:
        if self._model is not None:
            return
        with self._lock:
            if self._model is not None:
                return
            if self.model_path is None:
                raise DepthUnavailableError("Relative depth is not configured")
            if self._attempted:
                raise DepthUnavailableError(self._error or "Relative depth is unavailable")
            self._attempted = True
            try:
                if not self.model_path.is_dir():
                    raise FileNotFoundError(
                        f"Depth model directory does not exist: {self.model_path}"
                    )
                import torch
                from transformers import AutoImageProcessor, AutoModelForDepthEstimation

                self._processor = AutoImageProcessor.from_pretrained(
                    str(self.model_path), local_files_only=True
                )
                self._model = (
                    AutoModelForDepthEstimation.from_pretrained(
                        str(self.model_path), local_files_only=True
                    )
                    .to(self.device)
                    .eval()
                )
                self._torch = torch
            except Exception as exc:
                self._error = f"{type(exc).__name__}: {exc}"
                raise DepthUnavailableError(self._error) from exc

    def infer(self, bgr_image: np.ndarray) -> np.ndarray:
        self._load()
        rgb = cv2.cvtColor(bgr_image, cv2.COLOR_BGR2RGB)
        inputs = self._processor(
            images=rgb,
            return_tensors="pt",
            size={"height": self.input_size, "width": self.input_size},
        )
        inputs = {name: value.to(self.device) for name, value in inputs.items()}
        with self._torch.inference_mode():
            output = self._model(**inputs).predicted_depth
            resized = self._torch.nn.functional.interpolate(
                output.unsqueeze(1),
                size=bgr_image.shape[:2],
                mode="bicubic",
                align_corners=False,
            ).squeeze()
        return resized.detach().float().cpu().numpy()
