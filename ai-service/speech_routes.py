"""Private bounded speech-to-text routes."""

from __future__ import annotations

import asyncio

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from starlette.concurrency import run_in_threadpool

from security import require_service_token
from whisper_transcriber import WhisperCppTranscriber, WhisperUnavailableError

router = APIRouter(prefix="/speech", tags=["speech"])
_transcriber = WhisperCppTranscriber()
_transcription_slot = asyncio.Semaphore(1)
_maximum_audio_bytes = 2 * 1024 * 1024


def whisper_runtime_status() -> dict:
    return _transcriber.status()


@router.post("/transcribe", dependencies=[Depends(require_service_token)])
async def transcribe_speech(
    request: Request,
    language: str = Header(default="auto", alias="X-MMDB-Speech-Language"),
    speech_context: str = Header(default="question", alias="X-MMDB-Speech-Context"),
):
    content_type = request.headers.get("content-type", "").split(";", 1)[0].strip()
    if content_type not in {"audio/wav", "audio/x-wav"}:
        raise HTTPException(status_code=415, detail="Only PCM WAV audio is supported")

    chunks: list[bytes] = []
    total = 0
    async for chunk in request.stream():
        total += len(chunk)
        if total > _maximum_audio_bytes:
            raise HTTPException(status_code=413, detail="Audio must not exceed 2 MiB")
        chunks.append(chunk)
    if total == 0:
        raise HTTPException(status_code=400, detail="Audio is empty")

    try:
        async with _transcription_slot:
            return await run_in_threadpool(
                _transcriber.transcribe,
                b"".join(chunks),
                language,
                speech_context,
            )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except WhisperUnavailableError as exc:
        raise HTTPException(status_code=503, detail=str(exc)[:500]) from exc
