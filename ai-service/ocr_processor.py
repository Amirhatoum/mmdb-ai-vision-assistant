"""English/Arabic OCR for live frames; images remain in memory."""

from io import BytesIO
import logging
from threading import Lock
from time import perf_counter

import cv2
import numpy as np
from PIL import Image, ImageOps, UnidentifiedImageError

MAX_IMAGE_BYTES = 6 * 1024 * 1024
MAX_IMAGE_PIXELS = 16_000_000
MAX_OCR_SIDE = 1600

_reader = None
_reader_lock = Lock()
_log = logging.getLogger(__name__)


def get_reader():
    """Load the English/Arabic CPU OCR model only once."""
    global _reader

    if _reader is None:
        with _reader_lock:
            if _reader is None:
                import easyocr
                _reader = easyocr.Reader(["ar", "en"], gpu=False)

    return _reader


def prepare_image(data: bytes) -> tuple[np.ndarray, bool]:
    """Decode images and improve lighting when necessary."""
    if not data or len(data) > MAX_IMAGE_BYTES:
        raise ValueError("Image must be between 1 byte and 6 MiB")

    try:
        with Image.open(BytesIO(data)) as source:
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
    """Enlarge low-resolution WebRTC frames within the processing cap."""
    height, width = image.shape[:2]
    shortest = min(height, width)

    if shortest >= 700:
        return image

    scale = min(700 / shortest, MAX_OCR_SIDE / max(height, width))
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

        lines.append({
            "text": text,
            "confidence": round(max(0.0, min(score, 1.0)), 3),
            "box": [[int(point[0]), int(point[1])] for point in box],
        })

    return lines


def recognize_text(data: bytes) -> dict:
    """Recognize live text with a fallback for screen and sign lettering."""
    started = perf_counter()
    image, enhanced = prepare_image(data)
    original_height, original_width = image.shape[:2]
    enlarged = _enlarge_for_ocr(image)

    reader = get_reader()
    lines = _extract_lines(reader, enlarged)
    used_binary_fallback = False

    if not lines:
        # White-on-black signs, glare, and phone screens can benefit from
        # a black/white pass. Do it only when the first pass finds no text.
        gray = cv2.cvtColor(enlarged, cv2.COLOR_BGR2GRAY)
        _, binary = cv2.threshold(
            gray, 0, 255, cv2.THRESH_BINARY | cv2.THRESH_OTSU,
        )
        lines = _extract_lines(reader, binary)
        used_binary_fallback = True

    # Keep boxes in the original input image's coordinate system.
    factor_x = original_width / enlarged.shape[1]
    factor_y = original_height / enlarged.shape[0]
    for line in lines:
        line["box"] = [
            [round(x * factor_x), round(y * factor_y)]
            for x, y in line["box"]
        ]

    elapsed_ms = round((perf_counter() - started) * 1000)
    _log.info(
        "OCR frame=%dx%d, recognized_lines=%d, binary_fallback=%s, processing_ms=%d",
        original_width,
        original_height,
        len(lines),
        used_binary_fallback,
        elapsed_ms,
    )

    return {
        "languageHints": ["ar", "en"],
        "text": "\n".join(line["text"] for line in lines),
        "lines": lines,
        "enhanced": enhanced or used_binary_fallback,
        "processingMs": elapsed_ms,
    }
