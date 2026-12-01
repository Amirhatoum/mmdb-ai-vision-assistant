import asyncio

import cv2
import numpy as np
from fastapi import APIRouter, Depends, File, HTTPException, Response, UploadFile
from starlette.concurrency import run_in_threadpool

from privacy_processor import PrivacyProcessingError, PrivacyProcessor
from security import require_service_token

router = APIRouter(prefix="/privacy", tags=["privacy"])
_privacy_slots = asyncio.Semaphore(1)
_processor: PrivacyProcessor | None = None


def configure_privacy_processor(processor: PrivacyProcessor) -> None:
    global _processor
    _processor = processor


@router.post("/faces", dependencies=[Depends(require_service_token)])
async def face_boxes(file: UploadFile = File(...)):
    """Face boxes only (YuNet, no person model): fast enough to blur every
    live frame a caregiver sees."""
    if file.content_type != "image/jpeg":
        raise HTTPException(status_code=415, detail="Only JPEG images are supported")
    data = await file.read(5 * 1024 * 1024 + 1)
    if not data or len(data) > 5 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="Image must be between 1 byte and 5 MiB")
    image = cv2.imdecode(np.frombuffer(data, dtype=np.uint8), cv2.IMREAD_COLOR)
    if image is None:
        raise HTTPException(status_code=400, detail="Invalid image")
    if _processor is None:
        raise HTTPException(status_code=503, detail="Privacy processor is unavailable")
    try:
        faces = await run_in_threadpool(_processor.face_boxes_normalized, image)
    except PrivacyProcessingError as exc:
        raise HTTPException(status_code=503, detail="Face detection failed") from exc
    return {"faces": faces}


@router.post("/redact", dependencies=[Depends(require_service_token)])
async def redact_image(file: UploadFile = File(...)):
    if file.content_type != "image/jpeg":
        raise HTTPException(status_code=415, detail="Only JPEG images are supported")
    data = await file.read(5 * 1024 * 1024 + 1)
    if not data or len(data) > 5 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="Image must be between 1 byte and 5 MiB")
    image = cv2.imdecode(np.frombuffer(data, dtype=np.uint8), cv2.IMREAD_COLOR)
    if image is None:
        raise HTTPException(status_code=400, detail="Invalid image")
    if _processor is None:
        raise HTTPException(status_code=503, detail="Privacy processor is unavailable")
    try:
        async with _privacy_slots:
            result = await run_in_threadpool(_processor.process, image)
    except PrivacyProcessingError as exc:
        raise HTTPException(
            status_code=503,
            detail="Privacy processing failed; image was not persisted",
        ) from exc
    return Response(
        content=result.jpeg,
        media_type="image/jpeg",
        headers={
            "X-MMDB-Privacy-Version": result.version,
            "X-MMDB-Faces-Redacted": str(result.face_count),
            "X-MMDB-Persons-Anonymized": str(result.person_count),
            "Cache-Control": "no-store",
        },
    )
