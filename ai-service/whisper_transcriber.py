"""Bounded local speech transcription through the official whisper.cpp CLI."""

from __future__ import annotations

import io
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import wave
from pathlib import Path


class WhisperUnavailableError(RuntimeError):
    """Raised when the configured local whisper.cpp runtime cannot be used."""


def _default_binary() -> Path:
    root = Path(__file__).resolve().parent / "models" / "whisper.cpp"
    if sys.platform == "win32":
        return root / "runtime" / "Release" / "whisper-cli.exe"
    return Path("/models/models/whisper.cpp/runtime-linux/whisper-cli")


def _default_model() -> Path:
    if sys.platform == "win32":
        root = Path(__file__).resolve().parent / "models" / "whisper.cpp"
    else:
        root = Path("/models/models/whisper.cpp")
    preferred = root / "ggml-small-q8_0.bin"
    if preferred.is_file():
        return preferred
    # Preserve existing installations until the pinned Small Q8_0 asset has
    # been acquired. New validated environments select Small Q8_0.
    return root / "ggml-base.bin"


class WhisperCppTranscriber:
    def __init__(
        self,
        binary: str | Path | None = None,
        model: str | Path | None = None,
    ) -> None:
        self.binary = Path(
            binary or os.getenv("MMDB_WHISPER_CPP_BINARY", "") or _default_binary()
        )
        self.model = Path(
            model or os.getenv("MMDB_WHISPER_MODEL_PATH", "") or _default_model()
        )
        self.threads = min(max(int(os.getenv("MMDB_WHISPER_THREADS", "4")), 1), 8)
        self.timeout_seconds = min(
            max(int(os.getenv("MMDB_WHISPER_TIMEOUT_SECONDS", "45")), 5),
            90,
        )
        # Fast decoding sizes the encoder window to the clip (whisper.cpp
        # otherwise always encodes 30 s) and decodes greedily. On 24 FLEURS
        # Arabic clips (5-8.5 s) in the 8-CPU AI container: median 6000 ->
        # 2853 ms, max 9026 -> 3846 ms, CER 0.117 -> 0.132. Beam search with
        # the reduced window produced a 19 s runaway decode, so the two are
        # only offered together. Set MMDB_WHISPER_FAST_DECODING=false to
        # restore full-window beam decoding.
        self.fast_decoding = os.getenv(
            "MMDB_WHISPER_FAST_DECODING", "true"
        ).strip().lower() not in {"0", "false", "no", "off"}
        # Every request starts a fresh whisper-cli process that re-reads the
        # 264 MB model. Through the Docker Desktop bind mount that took
        # 1.2-1.4 s per request versus 0.17 s from container-local disk, so
        # the pinned model is copied once in the background. Requests use the
        # original path until the verified copy exists.
        default_cache = "" if sys.platform == "win32" else "/tmp/mmdb-whisper-model"
        cache_root = os.getenv("MMDB_WHISPER_MODEL_CACHE_DIR", default_cache).strip()
        self._cached_model: Path | None = None
        self._cache_lock = threading.Lock()
        self._cache_target = Path(cache_root) / self.model.name if cache_root else None
        if self._cache_target is not None and self.model.is_file():
            threading.Thread(
                target=self._prepare_model, name="whisper-model-cache", daemon=True
            ).start()

    def _populate_model_cache(self) -> None:
        target = self._cache_target
        if target is None:
            return
        with self._cache_lock:
            self._copy_model_to_cache(target)

    def _prepare_model(self) -> None:
        self._populate_model_cache()
        self._keep_model_warm()

    def _keep_model_warm(self) -> None:
        # Docker's VM drops cached files when the computer is idle; the first
        # question afterwards waited 5-12 s for the model to load from disk
        # (later ones 1.5-3 s). Reading the copy every 30 s keeps it in
        # memory, which costs a fraction of a second when it is cached.
        interval = float(os.getenv("MMDB_WHISPER_KEEP_WARM_SECONDS", "30") or 0)
        while interval > 0 and self._cached_model is not None:
            time.sleep(interval)
            try:
                with open(self._cached_model, "rb") as model_file:
                    while model_file.read(8 * 1024 * 1024):
                        pass
            except OSError:
                return

    def _copy_model_to_cache(self, target: Path) -> None:
        try:
            expected = self.model.stat().st_size
            if not (target.is_file() and target.stat().st_size == expected):
                target.parent.mkdir(parents=True, exist_ok=True)
                partial = target.with_suffix(target.suffix + ".partial")
                shutil.copyfile(self.model, partial)
                if partial.stat().st_size != expected:
                    partial.unlink(missing_ok=True)
                    return
                os.replace(partial, target)
            self._cached_model = target
        except OSError:
            # The mounted model remains authoritative and fully usable.
            self._cached_model = None

    def model_path_for_inference(self) -> Path:
        cached = self._cached_model
        if cached is not None and cached.is_file():
            return cached
        return self.model

    @staticmethod
    def audio_context(duration_seconds: float) -> int:
        """Encoder frames for a clip: 50 per second plus a 128-frame margin."""
        frames = int(math.ceil(max(duration_seconds, 0.0) * 50)) + 128
        return min(max(frames, 256), 1500)

    def status(self) -> dict:
        binary_ready = self.binary.is_file()
        model_ready = self.model.is_file()
        return {
            "status": "ready" if binary_ready and model_ready else "unavailable",
            "provider": "whisper.cpp",
            "model": self.model.name,
            "multilingual": True,
            "languages": ["en", "ar", "auto"],
            "binaryReady": binary_ready,
            "modelReady": model_ready,
        }

    @staticmethod
    def validate_wave(audio: bytes) -> float:
        try:
            with wave.open(io.BytesIO(audio), "rb") as source:
                channels = source.getnchannels()
                sample_width = source.getsampwidth()
                sample_rate = source.getframerate()
                frame_count = source.getnframes()
                compression = source.getcomptype()
        except (EOFError, wave.Error) as exc:
            raise ValueError("Audio must be a valid PCM WAV file") from exc

        if channels != 1 or sample_width != 2 or sample_rate != 16000:
            raise ValueError("Audio must be mono 16-bit PCM WAV at 16 kHz")
        if compression != "NONE":
            raise ValueError("Compressed WAV audio is not supported")
        duration = frame_count / sample_rate
        if duration < 0.2 or duration > 30.0:
            raise ValueError("Audio duration must be between 0.2 and 30 seconds")
        return duration

    @staticmethod
    def _read_output(path: Path) -> tuple[str, str]:
        try:
            payload = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            raise WhisperUnavailableError("whisper.cpp returned invalid output") from exc
        segments = payload.get("transcription", [])
        text = " ".join(
            str(segment.get("text", "")).strip()
            for segment in segments
            if isinstance(segment, dict) and str(segment.get("text", "")).strip()
        )
        text = " ".join(text.split())
        if len(text) > 1800:
            text = text[:1800].rstrip()
        language = str(payload.get("result", {}).get("language", "")).strip()
        return text, language

    def build_command(
        self,
        input_path: Path,
        output_base: Path,
        language: str,
        speech_context: str,
        duration_seconds: float | None = None,
    ) -> list[str]:
        # Wake and question turns deliberately decode identically. A
        # 2026-11-25 probe with the pinned Small Q8_0 model showed that an
        # initial prompt listing activation phrases makes whisper.cpp emit
        # those phrases for white noise, hum, clicks and tones (for example
        # "شغّل المساعد" from noise), which would start the camera without
        # speech. On Windows the non-ASCII prompt was also mangled to "?".
        # The context is accepted for routing/telemetry only.
        del speech_context
        decoding: list[str] = []
        if self.fast_decoding:
            # -nf: no temperature fallback. On unclear audio whisper.cpp
            # otherwise decodes the clip up to five more times; on the TECNO
            # 1.6 s of mumbled Arabic took 14.6 s and still came out wrong.
            decoding = ["-bs", "1", "-bo", "1", "-nf"]
            if duration_seconds is not None:
                decoding += ["-ac", str(self.audio_context(duration_seconds))]
        return [
            str(self.binary),
            "-m",
            str(self.model_path_for_inference()),
            "-f",
            str(input_path),
            "-l",
            language,
            "-t",
            str(self.threads),
            "-ng",
            "-np",
            "-nt",
            "-oj",
            "-of",
            str(output_base),
            *decoding,
        ]

    def transcribe(
        self,
        audio: bytes,
        language: str = "auto",
        speech_context: str = "question",
    ) -> dict:
        duration = self.validate_wave(audio)
        requested_language = language.lower().strip()
        if requested_language not in {"en", "ar", "auto"}:
            raise ValueError("Language must be en, ar, or auto")
        requested_context = speech_context.lower().strip()
        if requested_context not in {"question", "wake"}:
            raise ValueError("Speech context must be question or wake")
        if not self.binary.is_file() or not self.model.is_file():
            raise WhisperUnavailableError("whisper.cpp runtime or model is unavailable")

        with tempfile.TemporaryDirectory(prefix="mmdb-whisper-") as temporary:
            temporary_path = Path(temporary)
            input_path = temporary_path / "speech.wav"
            output_base = temporary_path / "transcript"
            input_path.write_bytes(audio)
            command = self.build_command(
                input_path,
                output_base,
                requested_language,
                requested_context,
                duration_seconds=duration,
            )
            started = time.perf_counter()
            options: dict = {
                "cwd": str(self.binary.parent),
                "capture_output": True,
                "text": True,
                "encoding": "utf-8",
                "errors": "replace",
                "timeout": self.timeout_seconds,
                "check": False,
            }
            if sys.platform == "win32":
                options["creationflags"] = subprocess.CREATE_NO_WINDOW
            try:
                completed = subprocess.run(command, **options)
            except (OSError, subprocess.TimeoutExpired) as exc:
                raise WhisperUnavailableError("whisper.cpp inference failed") from exc
            processing_ms = round((time.perf_counter() - started) * 1000)
            if completed.returncode != 0:
                detail = (completed.stderr or completed.stdout).strip()[-400:]
                raise WhisperUnavailableError(
                    f"whisper.cpp exited with code {completed.returncode}: {detail}"
                )
            text, detected_language = self._read_output(output_base.with_suffix(".json"))
            return {
                "text": text,
                "language": detected_language or requested_language,
                "processingMs": processing_ms,
                "audioDurationMs": round(duration * 1000),
                "provider": "whisper.cpp",
                "model": self.model.name,
            }
