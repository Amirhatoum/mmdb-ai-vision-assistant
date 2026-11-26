"""English/Arabic OCR for live frames; images remain in memory."""

import logging
import os
import unicodedata
from io import BytesIO
from pathlib import Path
from threading import Lock
from time import perf_counter

import cv2
import numpy as np
from PIL import Image, ImageOps, UnidentifiedImageError

MAX_IMAGE_BYTES = 6 * 1024 * 1024
MAX_IMAGE_PIXELS = 16_000_000
MAX_OCR_SIDE = 1600
MIN_OCR_SHORT_SIDE = 600
OCR_BINARY_FALLBACK_BUDGET_SECONDS = 7.0

_reader = None
_paddle_reader = None
_paddle_english_reader = None
_reader_lock = Lock()
_paddle_reader_lock = Lock()
_log = logging.getLogger(__name__)
_open_image = Image.open


def ocr_runtime_status() -> dict:
    """Report honest lazy-loading state without triggering a model download."""
    provider = configured_ocr_provider()
    model_directory = Path(os.getenv("EASYOCR_MODEL_DIR", "~/.EasyOCR/model")).expanduser()
    assets = [model_directory / "craft_mlt_25k.pth", model_directory / "arabic.pth"]
    assets_present = all(path.is_file() for path in assets)
    paddle_detection = _configured_paddle_directory("PADDLEOCR_DETECTION_MODEL_DIR")
    paddle_recognition = _configured_paddle_directory("PADDLEOCR_RECOGNITION_MODEL_DIR")
    paddle_english = _configured_paddle_directory("PADDLEOCR_ENGLISH_RECOGNITION_MODEL_DIR")
    paddle_assets = bool(
        paddle_detection
        and paddle_recognition
        and paddle_detection.is_dir()
        and paddle_recognition.is_dir()
    )
    easy_status = (
        "ready" if _reader is not None else "available" if assets_present else "unavailable"
    )
    paddle_status = (
        "ready" if _paddle_reader is not None else "available" if paddle_assets else "unavailable"
    )
    paddle_english_assets = bool(paddle_english and paddle_english.is_dir())
    selected_status = paddle_status if provider == "paddleocr" else easy_status
    return {
        "status": (selected_status),
        "provider": provider,
        "fallbackProvider": "easyocr" if provider == "paddleocr" else "",
        "languages": ["ar", "en"],
        "device": "cpu",
        "assetsPresent": paddle_assets if provider == "paddleocr" else assets_present,
        "downloadEnabled": False,
        "providers": {
            "easyocr": {"status": easy_status, "assetsPresent": assets_present},
            "paddleocr": {
                "status": paddle_status,
                "assetsPresent": paddle_assets,
                "models": [
                    "PP-OCRv5_mobile_det",
                    "arabic_PP-OCRv5_mobile_rec",
                    *(["en_PP-OCRv5_mobile_rec"] if paddle_english_assets else []),
                ],
                "englishOptimizedAssetsPresent": paddle_english_assets,
            },
        },
    }


def configured_ocr_provider() -> str:
    provider = os.getenv("MMDB_OCR_PROVIDER", "easyocr").strip().lower()
    return provider if provider in {"easyocr", "paddleocr"} else "easyocr"


def _configured_paddle_directory(name: str) -> Path | None:
    value = os.getenv(name, "").strip()
    if not value:
        return None
    path = Path(value).expanduser()
    if not path.is_absolute():
        path = Path(__file__).resolve().parent / path
    return path.resolve()


def get_reader():
    """Load the English/Arabic CPU OCR model only once."""
    global _reader

    if _reader is None:
        with _reader_lock:
            if _reader is None:
                import easyocr

                model_directory = Path(
                    os.getenv("EASYOCR_MODEL_DIR", "~/.EasyOCR/model")
                ).expanduser()
                _reader = easyocr.Reader(
                    ["ar", "en"],
                    gpu=False,
                    model_storage_directory=str(model_directory),
                    download_enabled=False,
                )

    return _reader


def get_paddle_reader():
    """Load PP-OCRv5 Arabic+English only from explicit local directories."""
    global _paddle_reader

    if _paddle_reader is None:
        with _paddle_reader_lock:
            if _paddle_reader is None:
                detection = _configured_paddle_directory("PADDLEOCR_DETECTION_MODEL_DIR")
                recognition = _configured_paddle_directory("PADDLEOCR_RECOGNITION_MODEL_DIR")
                if not detection or not detection.is_dir():
                    raise RuntimeError("PaddleOCR detection model directory is missing")
                if not recognition or not recognition.is_dir():
                    raise RuntimeError("PaddleOCR Arabic recognition model directory is missing")
                # Paddle and Torch both ship OpenMP/native runtimes. On Windows,
                # loading Paddle first can prevent Torch's shm.dll from loading.
                # The service already depends on Torch for YOLO; establish the
                # safe import order before PaddleOCR imports Paddle internally.
                import torch  # noqa: F401
                from paddleocr import PaddleOCR

                _paddle_reader = PaddleOCR(
                    text_detection_model_name="PP-OCRv5_mobile_det",
                    text_detection_model_dir=str(detection),
                    text_recognition_model_name="arabic_PP-OCRv5_mobile_rec",
                    text_recognition_model_dir=str(recognition),
                    use_doc_orientation_classify=False,
                    use_doc_unwarping=False,
                    use_textline_orientation=False,
                    device=os.getenv("PADDLEOCR_DEVICE", "cpu").strip() or "cpu",
                    cpu_threads=2,
                    enable_mkldnn=False,
                )
    return _paddle_reader


def get_paddle_english_reader():
    """Load the optional English-optimized recognizer with the shared detector."""
    global _paddle_english_reader

    if _paddle_english_reader is None:
        with _paddle_reader_lock:
            if _paddle_english_reader is None:
                detection = _configured_paddle_directory("PADDLEOCR_DETECTION_MODEL_DIR")
                recognition = _configured_paddle_directory(
                    "PADDLEOCR_ENGLISH_RECOGNITION_MODEL_DIR"
                )
                if not detection or not detection.is_dir():
                    raise RuntimeError("PaddleOCR detection model directory is missing")
                if not recognition or not recognition.is_dir():
                    raise RuntimeError("PaddleOCR English recognition model directory is missing")
                import torch  # noqa: F401
                from paddleocr import PaddleOCR

                _paddle_english_reader = PaddleOCR(
                    text_detection_model_name="PP-OCRv5_mobile_det",
                    text_detection_model_dir=str(detection),
                    text_recognition_model_name="en_PP-OCRv5_mobile_rec",
                    text_recognition_model_dir=str(recognition),
                    use_doc_orientation_classify=False,
                    use_doc_unwarping=False,
                    use_textline_orientation=False,
                    device=os.getenv("PADDLEOCR_DEVICE", "cpu").strip() or "cpu",
                    cpu_threads=2,
                    enable_mkldnn=False,
                )
    return _paddle_english_reader


def warm_ocr_provider():
    if configured_ocr_provider() == "paddleocr":
        return get_paddle_reader()
    return get_reader()


def prepare_image(data: bytes) -> tuple[np.ndarray, bool]:
    """Decode images and improve lighting when necessary."""
    if not data or len(data) > MAX_IMAGE_BYTES:
        raise ValueError("Image must be between 1 byte and 6 MiB")

    try:
        # Ultralytics may patch Image.open to auto-install optional HEIF
        # support. OCR accepts only already-supported formats and must fail
        # closed instead of attempting package installation during a request.
        with _open_image(BytesIO(data)) as source:
            if source.width * source.height > MAX_IMAGE_PIXELS:
                raise ValueError("Image exceeds 16 megapixels")

            image = ImageOps.exif_transpose(source).convert("RGB")
            image.thumbnail((MAX_OCR_SIDE, MAX_OCR_SIDE))
            rgb = np.asarray(image)
    except (UnidentifiedImageError, OSError) as exc:
        raise ValueError("Invalid or unsupported image") from exc

    bgr = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
    gray = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)

    mean, stddev = cv2.meanStdDev(gray)
    low_light = float(mean[0, 0]) < 85
    low_contrast = float(stddev[0, 0]) < 42

    if not (low_light or low_contrast):
        return bgr, False

    lab = cv2.cvtColor(bgr, cv2.COLOR_BGR2LAB)
    luminance, a, b = cv2.split(lab)

    clahe = cv2.createCLAHE(
        clipLimit=2.0,
        tileGridSize=(8, 8),
    )

    enhanced = cv2.merge((clahe.apply(luminance), a, b))
    return cv2.cvtColor(enhanced, cv2.COLOR_LAB2BGR), True


def _enlarge_for_ocr(image: np.ndarray) -> np.ndarray:
    """Enlarge only genuinely small WebRTC frames within the processing cap."""
    height, width = image.shape[:2]
    shortest = min(height, width)

    if shortest >= MIN_OCR_SHORT_SIDE:
        return image

    scale = min(
        MIN_OCR_SHORT_SIDE / shortest,
        MAX_OCR_SIDE / max(height, width),
    )
    if scale <= 1.0:
        return image

    return cv2.resize(
        image,
        (int(round(width * scale)), int(round(height * scale))),
        interpolation=cv2.INTER_CUBIC,
    )


def _extract_lines(reader, image: np.ndarray) -> list[dict]:
    """Find text using thresholds suited to lower-resolution phone video."""
    predictions = reader.readtext(
        image,
        detail=1,
        paragraph=False,
        batch_size=1,
        workers=0,
        min_size=10,
        text_threshold=0.55,
        low_text=0.3,
        link_threshold=0.3,
        mag_ratio=1.0,
    )

    lines = []
    for box, text, confidence in predictions[:60]:
        text = str(text).strip()[:300]
        score = float(confidence)
        if not text or not np.isfinite(score) or score < 0.20:
            continue

        lines.append(
            {
                "text": text,
                "confidence": round(max(0.0, min(score, 1.0)), 3),
                "box": [[int(point[0]), int(point[1])] for point in box],
            }
        )

    return lines


def _extract_paddle_lines(reader, image: np.ndarray) -> list[dict]:
    """Normalize PaddleOCR v3 Result objects to the existing API contract."""
    predictions = reader.predict(image)
    lines = []
    for prediction in predictions:
        payload = prediction.json
        if callable(payload):
            payload = payload()
        if not isinstance(payload, dict):
            continue
        result = payload.get("res", payload)
        texts = result.get("rec_texts", [])
        scores = result.get("rec_scores", [])
        polygons = result.get("rec_polys", [])
        for text, confidence, polygon in zip(texts, scores, polygons, strict=False):
            text = str(text).strip()[:300]
            score = float(confidence)
            points = np.asarray(polygon).reshape(-1, 2)
            if not text or not np.isfinite(score) or score < 0.20 or len(points) < 4:
                continue
            lines.append(
                {
                    "text": text,
                    "confidence": round(max(0.0, min(score, 1.0)), 3),
                    "box": [[int(point[0]), int(point[1])] for point in points[:4]],
                }
            )
            if len(lines) >= 60:
                return lines
    return lines


def _contains_arabic(lines: list[dict]) -> bool:
    return any(
        "ARABIC" in unicodedata.name(character, "") for line in lines for character in line["text"]
    )


def _line_quality(lines: list[dict]) -> float:
    return sum(len(line["text"]) * line["confidence"] for line in lines)


def _extract_paddle_provider_lines(image: np.ndarray) -> list[dict]:
    """Use Arabic+English recognition, refining Latin-only text when available."""
    primary = _extract_paddle_lines(get_paddle_reader(), image)
    english_directory = _configured_paddle_directory("PADDLEOCR_ENGLISH_RECOGNITION_MODEL_DIR")
    if not english_directory or not english_directory.is_dir() or _contains_arabic(primary):
        return primary
    english = _extract_paddle_lines(get_paddle_english_reader(), image)
    return english if _line_quality(english) >= _line_quality(primary) else primary


def _provider_lines(image: np.ndarray) -> tuple[list[dict], str]:
    provider = configured_ocr_provider()
    if provider == "paddleocr":
        try:
            return _extract_paddle_provider_lines(image), provider
        except Exception:
            if os.getenv("MMDB_OCR_FALLBACK_ENABLED", "true").strip().lower() not in {
                "1",
                "true",
                "yes",
                "on",
            }:
                raise
            _log.exception("PaddleOCR failed; using the configured EasyOCR rollback")
            return _extract_lines(get_reader(), image), "easyocr-fallback"
    return _extract_lines(get_reader(), image), provider


def _order_lines_for_reading(lines: list[dict]) -> list[dict]:
    """Order OCR fragments by visual row and the row's writing direction."""
    if len(lines) < 2:
        return lines

    fragments = []
    for line in lines:
        xs = [point[0] for point in line["box"]]
        ys = [point[1] for point in line["box"]]
        top, bottom = min(ys), max(ys)
        fragments.append(
            {
                "line": line,
                "left": min(xs),
                "right": max(xs),
                "top": top,
                "bottom": bottom,
                "center_y": (top + bottom) / 2,
                "height": max(1, bottom - top),
            }
        )

    rows = []
    for fragment in sorted(fragments, key=lambda item: item["center_y"]):
        matching_row = None
        for row in rows:
            overlap = min(fragment["bottom"], row["bottom"]) - max(
                fragment["top"],
                row["top"],
            )
            if overlap > 0 and overlap / min(fragment["height"], row["height"]) >= 0.4:
                matching_row = row
                break

        if matching_row is None:
            rows.append(
                {
                    "fragments": [fragment],
                    "top": fragment["top"],
                    "bottom": fragment["bottom"],
                    "height": fragment["height"],
                }
            )
            continue

        matching_row["fragments"].append(fragment)
        matching_row["top"] = min(matching_row["top"], fragment["top"])
        matching_row["bottom"] = max(matching_row["bottom"], fragment["bottom"])
        matching_row["height"] = max(1, matching_row["bottom"] - matching_row["top"])

    ordered = []
    for row in rows:
        text = " ".join(item["line"]["text"] for item in row["fragments"])
        rtl_letters = sum(unicodedata.bidirectional(character) in {"R", "AL"} for character in text)
        ltr_letters = sum(unicodedata.bidirectional(character) == "L" for character in text)
        right_to_left = rtl_letters > ltr_letters
        row["fragments"].sort(
            key=lambda item: item["right"] if right_to_left else item["left"],
            reverse=right_to_left,
        )
        ordered.extend(item["line"] for item in row["fragments"])

    return ordered


def recognize_text(data: bytes) -> dict:
    """Recognize live text with a fallback for screen and sign lettering."""
    started = perf_counter()
    image, enhanced = prepare_image(data)
    original_height, original_width = image.shape[:2]
    enlarged = _enlarge_for_ocr(image)

    lines, provider = _provider_lines(enlarged)
    used_binary_fallback = False
    skipped_binary_fallback = False

    if not lines:
        # White-on-black signs, glare, and phone screens can benefit from
        # a black/white pass. Keep it optional: a slow first pass must return
        # a normal empty result before the caller's fixed request deadline.
        first_pass_seconds = perf_counter() - started
        if first_pass_seconds < OCR_BINARY_FALLBACK_BUDGET_SECONDS:
            gray = cv2.cvtColor(enlarged, cv2.COLOR_BGR2GRAY)
            _, binary = cv2.threshold(
                gray,
                0,
                255,
                cv2.THRESH_BINARY | cv2.THRESH_OTSU,
            )
            if provider == "paddleocr":
                # PaddleOCR's detector requires three channels; a one-channel
                # image raised ValueError and turned every unreadable first
                # pass into a failed OCR request.
                lines = _extract_paddle_provider_lines(
                    cv2.cvtColor(binary, cv2.COLOR_GRAY2BGR)
                )
            else:
                lines = _extract_lines(get_reader(), binary)
            used_binary_fallback = True
        else:
            skipped_binary_fallback = True

    lines = _order_lines_for_reading(lines)

    # Keep boxes in the original input image's coordinate system.
    factor_x = original_width / enlarged.shape[1]
    factor_y = original_height / enlarged.shape[0]
    for line in lines:
        line["box"] = [[round(x * factor_x), round(y * factor_y)] for x, y in line["box"]]

    elapsed_ms = round((perf_counter() - started) * 1000)
    _log.info(
        "OCR frame=%dx%d, recognized_lines=%d, binary_fallback=%s, "
        "fallback_skipped_budget=%s, processing_ms=%d",
        original_width,
        original_height,
        len(lines),
        used_binary_fallback,
        skipped_binary_fallback,
        elapsed_ms,
    )

    return {
        "languageHints": ["ar", "en"],
        "text": " ".join(line["text"] for line in lines),
        "lines": lines,
        "enhanced": enhanced or used_binary_fallback,
        "processingMs": elapsed_ms,
        "provider": provider,
    }
