import asyncio
import logging
import os
from contextlib import asynccontextmanager

import cv2
import numpy as np
from fastapi import Depends, FastAPI, File, HTTPException, UploadFile
from fastapi.responses import JSONResponse
from starlette.concurrency import run_in_threadpool

from perception_engine import ModelUnavailableError, PerceptionEngine
from privacy_processor import PrivacyProcessor
from privacy_routes import configure_privacy_processor
from security import require_service_token

_log = logging.getLogger(__name__)
_detection_slots = asyncio.Semaphore(1)


def ai_role() -> str:
    """Which lane this container serves (README.md, Architecture):
    'vision' (detection, depth, live face boxes), 'speech' (Whisper),
    'reading' (OCR, object search, embeddings, photo redaction) or 'all'
    (everything, the default for a single-container setup). The role only
    decides which models load at start-up and what /health checks; every
    route stays available."""
    role = os.getenv("MMDB_AI_ROLE", "all").strip().lower()
    return role if role in {"vision", "speech", "reading", "all"} else "all"
_perception_engine = PerceptionEngine()
configure_privacy_processor(PrivacyProcessor(_perception_engine.modules["general"]))


def load_detection_model():
    """Compatibility wrapper for startup validation and focused tests."""
    return _perception_engine.modules["general"].load()


def detection_status() -> dict:
    return _perception_engine.modules["general"].status()


@asynccontextmanager
async def lifespan(_app: FastAPI):
    from embedding_service import warm_embedding_provider
    from ocr_processor import warm_ocr_provider

    role = ai_role()
    _log.warning("AI service role: %s", role)

    if role in {"reading", "all"}:
        try:
            await run_in_threadpool(warm_ocr_provider)
        except Exception:
            _log.exception("Configured OCR provider failed during startup")

    if role in {"vision", "all"}:
        try:
            await run_in_threadpool(load_detection_model)
        except ModelUnavailableError:
            # Keep the API alive so /health and OCR provide useful diagnostics.
            pass
        try:
            from open_vocabulary_search import open_vocabulary_search

            await run_in_threadpool(open_vocabulary_search.warm)
        except Exception:
            _log.exception("Object search warm-up failed; it loads on first use")

    if role in {"reading", "all"}:
        try:
            await run_in_threadpool(warm_embedding_provider)
        except Exception:
            # The API remains available for local perception and lexical memory.
            # Embedding requests will fail closed with their bounded 503 response.
            _log.exception("Configured local embedding provider failed during startup")
    yield


app = FastAPI(lifespan=lifespan)


@app.get("/health")
def health():
    from embedding_service import embedding_runtime_status
    from ocr_processor import ocr_runtime_status
    from open_vocabulary_search import open_vocabulary_search
    from question_analyzer import question_runtime_status
    from speech_routes import whisper_runtime_status

    detection = detection_status()
    role = ai_role()
    if role == "speech":
        healthy = whisper_runtime_status().get("status") == "ready"
    elif role == "reading":
        # OCR and embeddings load lazily and fail closed per request.
        healthy = True
    else:
        healthy = detection["status"] == "ready"
    body = {
        "status": "ok" if healthy else "unavailable",
        "role": role,
        "service": "Python AI Service",
        "components": {
            "detection": detection,
            "perception": _perception_engine.status(),
            "ocr": ocr_runtime_status(),
            "questionAnswering": question_runtime_status(),
            "embeddings": embedding_runtime_status(),
            "speechRecognition": whisper_runtime_status(),
            "objectSearch": open_vocabulary_search.status(),
        },
    }
    return JSONResponse(
        status_code=200 if healthy else 503,
        content=body,
    )


@app.get("/metrics/perception", dependencies=[Depends(require_service_token)])
def perception_metrics():
    """Return bounded in-process timing counters without image or user data."""
    return _perception_engine.metrics()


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
        load_detection_model()
    except ModelUnavailableError as exc:
        raise HTTPException(
            status_code=503,
            detail=f"Object detection model unavailable: {str(exc)[:300]}",
        ) from exc

    try:
        async with _detection_slots:
            result = await run_in_threadpool(_perception_engine.infer, image)
    except Exception as exc:
        height, width = image.shape[:2]
        _log.exception("YOLO request failed frame=%dx%d", width, height)
        raise HTTPException(
            status_code=503,
            detail="Object detection inference failed; inspect AI service logs",
        ) from exc

    return result


# Register every route on the canonical application. api_app.py remains a
# compatibility entry point, but starting main:app can no longer omit OCR.
from embedding_routes import router as embedding_router  # noqa: E402
from ocr_routes import router as ocr_router  # noqa: E402
from open_vocabulary_routes import router as open_vocabulary_router  # noqa: E402
from privacy_routes import router as privacy_router  # noqa: E402
from question_routes import router as question_router  # noqa: E402
from scene_routes import router as scene_router  # noqa: E402
from speech_routes import router as speech_router  # noqa: E402

app.include_router(ocr_router)
app.include_router(open_vocabulary_router)
app.include_router(scene_router)
app.include_router(question_router)
app.include_router(embedding_router)
app.include_router(privacy_router)
app.include_router(speech_router)
