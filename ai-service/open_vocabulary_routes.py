"""Authenticated endpoint for explicit, transient object-search requests."""

import asyncio
import json
import logging

import cv2
import numpy as np
from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile
from starlette.concurrency import run_in_threadpool

from open_vocabulary_search import (
    OpenVocabularyUnavailableError,
    OpenVocabularyValidationError,
    normalize_search_terms,
    open_vocabulary_search,
)
from security import require_service_token

router = APIRouter(
    prefix="/vision",
    tags=["vision"],
    dependencies=[Depends(require_service_token)],
)
_search_slot = asyncio.Semaphore(1)
_log = logging.getLogger(__name__)


def decode_query(value: str) -> list[str]:
    if len(value.encode("utf-8")) > 512:
        raise OpenVocabularyValidationError("Object search query is too large")
    try:
        decoded = json.loads(value)
    except json.JSONDecodeError:
        decoded = value
    if isinstance(decoded, str):
        decoded = [decoded]
    return normalize_search_terms(decoded)


@router.post("/search")
async def search_current_frame(
    image: UploadFile = File(...),
    query: str = Form(...),
):
    if image.content_type != "image/jpeg":
        raise HTTPException(status_code=415, detail="Only JPEG images are supported")
    payload = await image.read(5 * 1024 * 1024 + 1)
    if not payload or len(payload) > 5 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="Image must be between 1 byte and 5 MiB")
    try:
        terms = decode_query(query)
    except OpenVocabularyValidationError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    frame = cv2.imdecode(np.frombuffer(payload, dtype=np.uint8), cv2.IMREAD_COLOR)
    if frame is None:
        raise HTTPException(status_code=400, detail="Invalid JPEG image")

    async with _search_slot:
        try:
            return await run_in_threadpool(open_vocabulary_search.search, frame, terms)
        except OpenVocabularyValidationError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        except OpenVocabularyUnavailableError as exc:
            _log.warning("YOLOE object search unavailable: %s", exc)
            raise HTTPException(
                status_code=503, detail="Local object search is unavailable"
            ) from exc
        except Exception as exc:
            _log.exception("Unexpected YOLOE object-search failure")
            raise HTTPException(status_code=503, detail="Local object search failed") from exc
