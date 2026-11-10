
"""On-demand OCR endpoint for FastAPI."""

import asyncio
import logging

from fastapi import APIRouter, Depends, HTTPException, Request
from starlette.concurrency import run_in_threadpool

from ocr_processor import MAX_IMAGE_BYTES, recognize_text
from security import require_service_token

router = APIRouter(
    prefix="/vision",
    tags=["vision"],
    dependencies=[Depends(require_service_token)],
)

_ocr_semaphore = asyncio.Semaphore(1)
_log = logging.getLogger(__name__)


@router.post("/ocr")
async def read_scene_text(request: Request):
    """Accept image bytes and return OCR results."""

    mime_type = (
        request.headers.get("content-type", "")
        .split(";")[0]
        .strip()
    )

    allowed_types = {
        "image/jpeg",
        "image/png",
        "image/webp",
    }

    if mime_type not in allowed_types:
        raise HTTPException(
            status_code=415,
            detail="Expected JPEG, PNG or WebP",
        )

    payload = bytearray()

    async for chunk in request.stream():
        payload.extend(chunk)

        if len(payload) > MAX_IMAGE_BYTES:
            raise HTTPException(
                status_code=413,
                detail="Image exceeds 6 MiB",
            )

    async with _ocr_semaphore:
        try:
            return await run_in_threadpool(
                recognize_text,
                bytes(payload),
            )

        except ValueError as exc:
            raise HTTPException(
                status_code=400,
                detail=str(exc),
            ) from exc

        except Exception as exc:
            _log.exception("OCR request failed")

            raise HTTPException(
                status_code=503,
                detail="OCR unavailable",
            ) from exc
