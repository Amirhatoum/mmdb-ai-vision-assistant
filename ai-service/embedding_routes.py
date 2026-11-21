"""Authenticated endpoint for bounded text-only memory embeddings."""

import asyncio
import json
import logging

from fastapi import APIRouter, Depends, HTTPException, Request
from starlette.concurrency import run_in_threadpool

from embedding_service import EmbeddingError, embed_text
from security import require_service_token

router = APIRouter(
    prefix="/embeddings",
    tags=["embeddings"],
    dependencies=[Depends(require_service_token)],
)
# Local transformer inference and the remote provider share one bounded slot.
# This prevents duplicate model work from competing with live perception on
# the small CPU deployment target.
_embedding_slot = asyncio.Semaphore(1)
_log = logging.getLogger(__name__)


@router.post("/text")
async def create_text_embedding(request: Request):
    raw = bytearray()
    async for chunk in request.stream():
        raw.extend(chunk)
        if len(raw) > 8 * 1024:
            raise HTTPException(status_code=413, detail="Embedding request is too large")
    try:
        payload = json.loads(bytes(raw))
    except json.JSONDecodeError as exc:
        raise HTTPException(status_code=400, detail="Embedding request is invalid") from exc
    if not isinstance(payload, dict):
        raise HTTPException(status_code=400, detail="Embedding request is invalid")

    async with _embedding_slot:
        try:
            return await run_in_threadpool(
                embed_text,
                payload.get("text"),
                payload.get("purpose"),
            )
        except EmbeddingError as exc:
            _log.warning("Memory embedding unavailable: %s", exc)
            raise HTTPException(status_code=503, detail=str(exc)) from exc
        except Exception as exc:
            _log.exception("Unexpected memory embedding failure")
            raise HTTPException(status_code=503, detail="Memory embedding unavailable") from exc
