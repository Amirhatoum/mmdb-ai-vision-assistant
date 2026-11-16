"""Optional, rate-bounded scene-understanding endpoint."""

import asyncio
import logging

from fastapi import APIRouter, Depends, HTTPException, Request
from starlette.concurrency import run_in_threadpool

from scene_analyzer import SceneAnalysisError, analyze_scene
from security import require_service_token

router = APIRouter(
    prefix="/vision",
    tags=["vision"],
    dependencies=[Depends(require_service_token)],
)

_scene_slot = asyncio.Semaphore(1)
_log = logging.getLogger(__name__)


@router.post("/scene")
async def analyze_camera_scene(request: Request):
    """Analyze one already-decoded camera frame without retaining it."""
    if request.headers.get("content-type", "").split(";")[0].strip() != "image/jpeg":
        raise HTTPException(status_code=415, detail="Expected JPEG")

    payload = bytearray()
    async for chunk in request.stream():
        payload.extend(chunk)
        if len(payload) > 5 * 1024 * 1024:
            raise HTTPException(status_code=413, detail="Image exceeds 5 MiB")

    async with _scene_slot:
        try:
            return await run_in_threadpool(analyze_scene, bytes(payload))
        except SceneAnalysisError as exc:
            # Do not log provider response bodies, images, or credentials.
            _log.warning("Scene analysis unavailable: %s", exc)
            raise HTTPException(status_code=503, detail=str(exc)) from exc
        except Exception as exc:
            _log.exception("Unexpected scene analysis failure")
            raise HTTPException(status_code=503, detail="Scene analysis unavailable") from exc
