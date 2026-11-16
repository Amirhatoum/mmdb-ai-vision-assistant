import asyncio
import logging
import os
from contextlib import asynccontextmanager
from pathlib import Path
from threading import Lock

import cv2
import numpy as np
from fastapi import Depends, FastAPI, File, HTTPException, UploadFile
from fastapi.responses import JSONResponse
from starlette.concurrency import run_in_threadpool

from security import require_service_token

_log = logging.getLogger(__name__)
_model = None
_model_error = None
_model_attempted = False
_model_lock = Lock()
_detection_slots = asyncio.Semaphore(1)


class ModelUnavailableError(RuntimeError):
    """Raised when the configured local detection model cannot be used."""


def configured_model_path() -> Path:
    """Resolve weights predictably without allowing an implicit download."""
    configured = os.getenv("YOLO_MODEL_PATH", "yolo11n.pt").strip()
    if not configured:
        configured = "yolo11n.pt"

    path = Path(configured).expanduser()
    if not path.is_absolute():
        path = Path(__file__).resolve().parent / path
    return path.resolve()


def configured_device() -> str:
    return os.getenv("YOLO_DEVICE", "cpu").strip() or "cpu"


def load_detection_model():
    """Load and warm the model once so health reflects real inference support."""
    global _model, _model_attempted, _model_error

    if _model is not None:
        return _model

    with _model_lock:
        if _model is not None:
            return _model
        if _model_attempted:
            raise ModelUnavailableError(_model_error or "Detection model unavailable")

        _model_attempted = True
        path = configured_model_path()
        device = configured_device()

        try:
            if not path.is_file():
                raise FileNotFoundError(f"YOLO weights do not exist at {path}")
            if path.stat().st_size < 1024:
                raise ValueError(f"YOLO weights are not a valid model file: {path}")

            # Import lazily after OCR has captured Pillow's unmodified image
            # opener. Ultralytics patches Pillow for optional HEIF support.
            from ultralytics import YOLO

            candidate = YOLO(str(path), task="detect")
            # Loading a checkpoint alone does not prove that installed PyTorch
            # operators can execute. A tiny warm-up catches that at startup.
            candidate.predict(
                source=np.zeros((64, 64, 3), dtype=np.uint8),
                imgsz=64,
                device=device,
                verbose=False,
            )
            _model = candidate
            _model_error = None
            _log.info(
                "YOLO ready model=%s bytes=%d device=%s",
                path.name,
                path.stat().st_size,
                device,
            )
            return _model
        except Exception as exc:
            _model_error = f"{type(exc).__name__}: {exc}"
            _log.exception(
                "YOLO initialization failed model=%s device=%s",
                path.name,
                device,
            )
            raise ModelUnavailableError(_model_error) from exc


def detection_status() -> dict:
    path = configured_model_path()
    if _model is not None:
        status = "ready"
    elif _model_attempted:
        status = "unavailable"
    else:
        status = "initializing"

    result = {
        "status": status,
        "model": path.name,
        "device": configured_device(),
        "weightsPresent": path.is_file(),
    }
    if path.is_file():
        result["weightsBytes"] = path.stat().st_size
    if _model_error:
        result["error"] = _model_error[:500]
    return result


@asynccontextmanager
async def lifespan(_app: FastAPI):
    from ocr_processor import get_reader

    try:
        await run_in_threadpool(get_reader)
    except Exception:
        _log.exception("EasyOCR initialization failed during startup")

    try:
        await run_in_threadpool(load_detection_model)
    except ModelUnavailableError:
        # Keep the API alive so /health and OCR provide useful diagnostics.
        pass
    yield


app = FastAPI(lifespan=lifespan)


def serialize_detections(result, image_width: int, image_height: int) -> list[dict]:
    """Return bounded, normalized YOLO observations without inferring distance."""
    if image_width <= 0 or image_height <= 0:
        raise ValueError("Invalid image dimensions")

    detections = []
    for box in result.boxes[:100]:
        class_id = int(box.cls[0])
        confidence = float(box.conf[0])
        object_name = str(result.names[class_id])[:100]
        left, top, right, bottom = [
            float(value) for value in box.xyxy[0].tolist()
        ]

        detections.append({
            "name": object_name,
            "confidence": round(max(0.0, min(confidence, 1.0)), 3),
            "source": configured_model_path().stem,
            "box": {
                "left": round(max(0.0, min(left / image_width, 1.0)), 4),
                "top": round(max(0.0, min(top / image_height, 1.0)), 4),
                "right": round(max(0.0, min(right / image_width, 1.0)), 4),
                "bottom": round(max(0.0, min(bottom / image_height, 1.0)), 4),
            },
        })

    return detections


@app.get("/health")
def health():
    from embedding_service import embedding_runtime_status
    from ocr_processor import ocr_runtime_status
    from question_analyzer import question_runtime_status

    detection = detection_status()
    body = {
        "status": "ok" if detection["status"] == "ready" else "unavailable",
        "service": "Python AI Service",
        "components": {
            "detection": detection,
            "ocr": ocr_runtime_status(),
            "questionAnswering": question_runtime_status(),
            "embeddings": embedding_runtime_status(),
        },
    }
    return JSONResponse(
        status_code=200 if detection["status"] == "ready" else 503,
        content=body,
    )


@app.post("/detect", dependencies=[Depends(require_service_token)])
async def detect(file: UploadFile = File(...)):
    if file.content_type != "image/jpeg":
        raise HTTPException(status_code=415, detail="Only JPEG images are supported")

    image_bytes = await file.read(5 * 1024 * 1024 + 1)
    if not image_bytes or len(image_bytes) > 5 * 1024 * 1024:
        raise HTTPException(
            status_code=400,
            detail="Image must be between 1 byte and 5 MiB",
        )

    image_array = np.frombuffer(image_bytes, dtype=np.uint8)
    image = cv2.imdecode(image_array, cv2.IMREAD_COLOR)
    if image is None:
        raise HTTPException(status_code=400, detail="Invalid image")

    try:
        detector = load_detection_model()
    except ModelUnavailableError as exc:
        raise HTTPException(
            status_code=503,
            detail=f"Object detection model unavailable: {str(exc)[:300]}",
        ) from exc

    try:
        async with _detection_slots:
            results = await run_in_threadpool(
                detector.predict,
                source=image,
                device=configured_device(),
                verbose=False,
            )
        if not results:
            raise RuntimeError("YOLO returned no result object")
        result = results[0]
    except Exception as exc:
        height, width = image.shape[:2]
        _log.exception("YOLO request failed frame=%dx%d", width, height)
        raise HTTPException(
            status_code=503,
            detail="Object detection inference failed; inspect AI service logs",
        ) from exc

    height, width = image.shape[:2]
    return {"objects": serialize_detections(result, width, height)}


# Register every route on the canonical application. api_app.py remains a
# compatibility entry point, but starting main:app can no longer omit OCR.
from embedding_routes import router as embedding_router  # noqa: E402
from ocr_routes import router as ocr_router  # noqa: E402
from question_routes import router as question_router  # noqa: E402
from scene_routes import router as scene_router  # noqa: E402

app.include_router(ocr_router)
app.include_router(scene_router)
app.include_router(question_router)
app.include_router(embedding_router)
