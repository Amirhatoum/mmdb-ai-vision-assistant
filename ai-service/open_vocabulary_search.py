"""Local, bounded YOLOE-26 text-prompt object search.

This module is deliberately separate from the continuous safety detector. It
only runs for an explicit user request and never turns a missed match into a
claim that the scene is clear or safe.
"""

from __future__ import annotations

import os
import re
from hashlib import sha256
from pathlib import Path
from threading import Lock
from time import perf_counter

import numpy as np

from perception_config import configured_device
from perception_engine import serialize_result

_TERM = re.compile(r"^[a-z0-9][a-z0-9 '\-]{0,59}$")
_BANNED_SEARCH_WORDS = {
    "anything",
    "clear",
    "danger",
    "dangerous",
    "hazard",
    "hazards",
    "obstacle",
    "obstacles",
    "safe",
    "safety",
    "something",
}
_ASSETS = {
    "yoloe-26n-seg.pt": (
        11_710_443,
        "1741c1f8da3cea47e2c01829c334a50dc0b9bbd05e685b90a3ce84fae32c8c1b",
    ),
    "mobileclip2_b.ts": (
        253_794_476,
        "35d7f213e4d75f38514e4656ad3cb91158bd33e3805d8ac349f23b186f66982f",
    ),
}


# Everyday things the 80-class COCO detector does not know, looked for
# continuously (every other analysed frame) next to it. Indoor and walking
# objects a blind user asks about or may bump into.
EXTENDED_VOCABULARY = (
    "dumbbell",
    "door",
    "stairs",
    "shelf",
    "cabinet",
    "window",
    "trash can",
    "cardboard box",
    "lamp",
    "fan",
    "mirror",
    "desk",
    "wardrobe",
    "washing machine",
    "stove",
    "pillar",
    "traffic cone",
    "shoe",
    "keys",
    "wallet",
    "glasses",
    "pillow",
)


class OpenVocabularyUnavailableError(RuntimeError):
    """Raised when the configured local YOLOE runtime cannot be used."""


class OpenVocabularyValidationError(ValueError):
    """Raised when a prompt is too broad or unsafe to pass to the model."""


def _configured_path(name: str, default: str) -> Path:
    value = os.getenv(name, default).strip()
    path = Path(value).expanduser()
    if not path.is_absolute():
        path = Path(__file__).resolve().parent / path
    return path.resolve()


def normalize_search_terms(values: list[str]) -> list[str]:
    """Return at most four short English category labels."""
    if not isinstance(values, list) or not values or len(values) > 4:
        raise OpenVocabularyValidationError("Provide between one and four object categories")
    normalized: list[str] = []
    for value in values:
        if not isinstance(value, str):
            raise OpenVocabularyValidationError("Every object category must be text")
        term = " ".join(value.strip().lower().split())
        if not _TERM.fullmatch(term):
            raise OpenVocabularyValidationError(
                "Object categories must be 1-60 English letters, digits, spaces, "
                "apostrophes or hyphens"
            )
        if len(term.split()) > 6:
            raise OpenVocabularyValidationError("Object categories may contain at most six words")
        if any(word in _BANNED_SEARCH_WORDS for word in term.split()):
            raise OpenVocabularyValidationError(
                "Object search cannot answer abstract safety or clearance questions"
            )
        if term not in normalized:
            normalized.append(term)
    if not normalized:
        raise OpenVocabularyValidationError("At least one unique object category is required")
    return normalized


class OpenVocabularySearch:
    """Lazy, serialized YOLOE-26 runtime with a reusable local text encoder."""

    def __init__(
        self,
        checkpoint: Path | None = None,
        text_encoder: Path | None = None,
        device: str | None = None,
    ) -> None:
        self.checkpoint = checkpoint or _configured_path(
            "MMDB_YOLOE_MODEL_PATH", "models/yoloe-26/yoloe-26n-seg.pt"
        )
        self.text_encoder = text_encoder or _configured_path(
            "MMDB_YOLOE_TEXT_ENCODER_PATH", "models/yoloe-26/mobileclip2_b.ts"
        )
        self.device = device or configured_device()
        self.model = None
        self.error = ""
        self.attempted = False
        self._prompt: tuple[str, ...] = ()
        self._embeddings: dict[tuple[str, ...], object] = {}
        self._lock = Lock()

    @staticmethod
    def _asset_size_valid(path: Path) -> bool:
        expected = _ASSETS.get(path.name)
        return bool(path.is_file() and expected and path.stat().st_size == expected[0])

    @staticmethod
    def _verify_asset(path: Path) -> None:
        expected = _ASSETS.get(path.name)
        if expected is None or not path.is_file() or path.stat().st_size != expected[0]:
            raise FileNotFoundError(f"Pinned model asset is missing or has the wrong size: {path}")
        digest = sha256()
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
        if digest.hexdigest() != expected[1]:
            raise ValueError(f"Pinned model asset checksum mismatch: {path}")

    def status(self) -> dict:
        if self.model is not None:
            state = "ready"
        elif self.attempted:
            state = "unavailable"
        elif self._asset_size_valid(self.checkpoint) and self._asset_size_valid(
            self.text_encoder
        ):
            state = "configured"
        else:
            state = "disabled"
        result = {
            "status": state,
            "provider": "ultralytics-yoloe",
            "model": self.checkpoint.name,
            "modelPresent": self._asset_size_valid(self.checkpoint),
            "textEncoder": self.text_encoder.name,
            "textEncoderPresent": self._asset_size_valid(self.text_encoder),
            "mode": "explicit-on-demand-only",
        }
        if self.error:
            result["error"] = self.error[:500]
        return result

    def _load_locked(self):
        if self.model is not None:
            return self.model
        if self.attempted:
            raise OpenVocabularyUnavailableError(self.error or "YOLOE-26 is unavailable")
        self.attempted = True
        try:
            self._verify_asset(self.checkpoint)
            self._verify_asset(self.text_encoder)

            import torch
            from ultralytics import YOLOE
            from ultralytics.nn.text_model import MobileCLIPTS

            candidate = YOLOE(str(self.checkpoint))
            candidate.to(self.device)
            runtime_device = next(candidate.model.parameters()).device
            candidate.model.clip_model = MobileCLIPTS(
                device=torch.device(runtime_device),
                weight=str(self.text_encoder),
            )
            self.model = candidate
            self.error = ""
            return candidate
        except Exception as exc:
            self.error = f"{type(exc).__name__}: {exc}"
            raise OpenVocabularyUnavailableError(self.error) from exc

    def search(self, image: np.ndarray, terms: list[str]) -> dict:
        terms = normalize_search_terms(terms)
        if not isinstance(image, np.ndarray) or image.ndim != 3 or image.size == 0:
            raise OpenVocabularyValidationError("A decoded color image is required")
        started = perf_counter()
        with self._lock:
            model = self._load_locked()
            self._set_prompt_locked(model, tuple(terms))
            results = model.predict(
                source=image,
                imgsz=640,
                conf=0.20,
                max_det=20,
                device=self.device,
                verbose=False,
            )
        if not results:
            raise OpenVocabularyUnavailableError("YOLOE-26 returned no result object")
        height, width = image.shape[:2]
        matches = serialize_result(
            results[0], width, height, kind="object-search", source=self.checkpoint.stem
        )
        return {
            "query": terms,
            "matches": matches[:20],
            "processingMs": round((perf_counter() - started) * 1000),
            "provider": "ultralytics-yoloe",
            "model": self.checkpoint.stem,
            "limitations": (
                "A missed or incorrect visual match does not mean the scene is clear or safe."
            ),
        }


    def _set_prompt_locked(self, model, prompt: tuple[str, ...]) -> None:
        """Switch the model's classes; text embeddings are computed once per
        prompt and reused, so alternating with the continuous vocabulary
        costs no text encoding."""
        if prompt == self._prompt:
            return
        embeddings = self._embeddings.get(prompt)
        if embeddings is None:
            embeddings = model.model.get_text_pe(list(prompt), cache_clip_model=True)
            if len(self._embeddings) >= 32:
                self._embeddings.clear()
            self._embeddings[prompt] = embeddings
        model.set_classes(list(prompt), embeddings=embeddings)
        self._prompt = prompt

    def warm(self, terms: tuple[str, ...] = ("door", "wall", "stairs")) -> None:
        """Load the model and the text embeddings for [terms] ahead of the
        first question."""
        with self._lock:
            model = self._load_locked()
            self._set_prompt_locked(model, terms)
            model.predict(
                source=np.zeros((480, 270, 3), dtype=np.uint8),
                imgsz=640,
                conf=0.2,
                max_det=1,
                device=self.device,
                verbose=False,
            )

    def detect_vocabulary(
        self,
        image: np.ndarray,
        terms: tuple[str, ...] = EXTENDED_VOCABULARY,
        confidence: float = 0.30,
    ) -> list[dict]:
        """Continuous detection of [terms] (objects COCO lacks)."""
        with self._lock:
            model = self._load_locked()
            self._set_prompt_locked(model, terms)
            results = model.predict(
                source=image,
                imgsz=480,
                conf=confidence,
                max_det=15,
                device=self.device,
                verbose=False,
            )
        if not results:
            return []
        height, width = image.shape[:2]
        return serialize_result(
            results[0], width, height, kind="object", source=self.checkpoint.stem
        )


open_vocabulary_search = OpenVocabularySearch()
