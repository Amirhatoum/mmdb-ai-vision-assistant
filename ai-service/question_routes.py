"""Authenticated, bounded endpoint for on-demand camera questions."""

import asyncio
import json
import logging

from fastapi import APIRouter, Body, Depends, File, Form, HTTPException, UploadFile
from starlette.concurrency import run_in_threadpool

from question_analyzer import (
    QuestionAnalysisError,
    QuestionRateLimited,
    answer_image_question,
    answer_text_question,
)
from security import require_service_token

router = APIRouter(
    prefix="/vision",
    tags=["vision"],
    dependencies=[Depends(require_service_token)],
)
_question_slot = asyncio.Semaphore(1)
_log = logging.getLogger(__name__)


@router.post("/question")
async def answer_camera_question(
    image: UploadFile = File(...),
    metadata: str = Form(...),
):
    """Answer one question about one transient current camera frame."""
    if image.content_type != "image/jpeg":
        raise HTTPException(status_code=415, detail="Only JPEG images are supported")

    payload = await image.read(5 * 1024 * 1024 + 1)
    if not payload or len(payload) > 5 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="Image exceeds 5 MiB")
    if len(metadata.encode("utf-8")) > 8 * 1024:
        raise HTTPException(status_code=413, detail="Question metadata is too large")
    try:
        decoded_metadata = json.loads(metadata)
    except json.JSONDecodeError as exc:
        raise HTTPException(status_code=400, detail="Question metadata is invalid") from exc

    async with _question_slot:
        try:
            return await run_in_threadpool(
                answer_image_question,
                payload,
                decoded_metadata,
            )
        except QuestionRateLimited as exc:
            _log.warning("Camera question rate limited: %s", exc)
            raise HTTPException(status_code=429, detail=str(exc)) from exc
        except QuestionAnalysisError as exc:
            _log.warning("Camera question unavailable: %s", exc)
            raise HTTPException(status_code=503, detail=str(exc)) from exc
        except Exception as exc:
            _log.exception("Unexpected camera question failure")
            raise HTTPException(status_code=503, detail="Camera question unavailable") from exc


@router.post("/general-question")
async def answer_general_question(metadata: dict = Body(...)):
    """Answer one text-only general question (no image)."""
    if len(json.dumps(metadata, ensure_ascii=False).encode("utf-8")) > 8 * 1024:
        raise HTTPException(status_code=413, detail="Question metadata is too large")
    async with _question_slot:
        try:
            return await run_in_threadpool(answer_text_question, metadata)
        except QuestionAnalysisError as exc:
            _log.warning("General question unavailable: %s", exc)
            raise HTTPException(status_code=503, detail=str(exc)) from exc
        except Exception as exc:
            _log.exception("Unexpected general question failure")
            raise HTTPException(status_code=503, detail="General question unavailable") from exc
