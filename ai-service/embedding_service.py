"""Consent-gated multilingual metadata embeddings through local E5 or Gemini."""

import json
import math
import os
from functools import lru_cache
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen

EMBEDDING_DIMENSIONS = 768
LOCAL_EMBEDDING_DIMENSIONS = 384
MAX_EMBEDDING_TEXT_CHARS = 4000
LOCAL_MODEL_REVISION = "fd1525a9fd15316a2d503bf26ab031a61d056e98"
LOCAL_MODEL_ID = f"intfloat/multilingual-e5-small@{LOCAL_MODEL_REVISION[:8]}:pad768"
_LOCAL_REQUIRED_FILES = (
    "config.json",
    "model.safetensors",
    "tokenizer.json",
    "tokenizer_config.json",
)


class EmbeddingError(RuntimeError):
    """Safe embedding failure that does not expose credentials or private text."""


def _enabled() -> bool:
    return os.getenv("MMDB_EMBEDDINGS_ENABLED", "").strip().lower() == "true"


def _provider() -> str:
    provider = os.getenv("MMDB_EMBEDDING_PROVIDER", "local").strip().lower()
    return provider if provider in {"local", "gemini"} else "invalid"


def _local_model_path() -> Path:
    configured = os.getenv("MMDB_LOCAL_EMBEDDING_MODEL_PATH", "").strip()
    if configured:
        return Path(configured)
    return Path(__file__).resolve().parent / "models" / "multilingual-e5-small"


def _local_model_configured(path: Path) -> bool:
    return path.is_dir() and all((path / name).is_file() for name in _LOCAL_REQUIRED_FILES)


def embedding_runtime_status() -> dict:
    enabled = _enabled()
    provider = _provider()
    if provider == "local":
        configured = _local_model_configured(_local_model_path())
        model = LOCAL_MODEL_ID
    elif provider == "gemini":
        configured = bool(os.getenv("GEMINI_API_KEY", "").strip())
        model = os.getenv("GEMINI_EMBEDDING_MODEL", "gemini-embedding-2").strip()
    else:
        configured = False
        model = ""
    return {
        "status": "available" if enabled and configured else "disabled",
        "enabled": enabled,
        "configured": configured,
        "provider": provider,
        "cloud": provider == "gemini",
        "model": model[:100],
        "dimensions": EMBEDDING_DIMENSIONS,
    }


def _clean_request(text: str, purpose: str) -> tuple[str, str]:
    if not isinstance(text, str):
        raise EmbeddingError("Embedding text is invalid")
    text = " ".join(text.split())[:MAX_EMBEDDING_TEXT_CHARS]
    if len(text) < 2:
        raise EmbeddingError("Embedding text is required")
    return text, "query" if purpose == "query" else "document"


@lru_cache(maxsize=2)
def _load_local_runtime(model_path: str):
    try:
        from transformers import AutoModel, AutoTokenizer

        tokenizer = AutoTokenizer.from_pretrained(
            model_path,
            local_files_only=True,
            trust_remote_code=False,
        )
        model = AutoModel.from_pretrained(
            model_path,
            local_files_only=True,
            trust_remote_code=False,
        )
        model.eval()
        return tokenizer, model
    except (ImportError, OSError, RuntimeError, ValueError) as exc:
        raise EmbeddingError("Local embedding model is unavailable") from exc


def _embed_local(text: str, purpose: str) -> dict:
    path = _local_model_path()
    if not _local_model_configured(path):
        raise EmbeddingError("Local embedding model is not configured")
    try:
        import torch
        import torch.nn.functional as functional

        tokenizer, model = _load_local_runtime(str(path.resolve()))
        prefix = "query: " if purpose == "query" else "passage: "
        tokens = tokenizer(
            prefix + text,
            max_length=512,
            padding=True,
            truncation=True,
            return_tensors="pt",
        )
        with torch.inference_mode():
            hidden = model(**tokens).last_hidden_state
            mask = tokens["attention_mask"].unsqueeze(-1).bool()
            pooled = hidden.masked_fill(~mask, 0.0).sum(dim=1)
            pooled = pooled / mask.sum(dim=1).clamp(min=1)
            normalized = functional.normalize(pooled, p=2, dim=1)
        native = [float(value) for value in normalized[0].tolist()]
    except EmbeddingError:
        raise
    except (KeyError, RuntimeError, TypeError, ValueError) as exc:
        raise EmbeddingError("Local embedding inference failed") from exc
    if len(native) != LOCAL_EMBEDDING_DIMENSIONS or any(
        not math.isfinite(value) for value in native
    ):
        raise EmbeddingError("Local embedding model returned invalid values")
    # The retained PostgreSQL column is vector(768). Zero-padding a normalized
    # 384-dimensional E5 vector preserves cosine similarity exactly while
    # keeping existing Gemini records and migrations intact. Model identifiers
    # remain distinct, so vectors from different providers are never mixed.
    values = native + ([0.0] * (EMBEDDING_DIMENSIONS - len(native)))
    return {"values": values, "model": LOCAL_MODEL_ID, "dimensions": len(values)}


def warm_embedding_provider() -> dict:
    """Load and exercise the local model before the API becomes healthy.

    The first PyTorch inference can initialize CPU kernels and take materially
    longer than a normal request. Warming inside FastAPI's lifespan keeps that
    one-time cost out of a user's first memory save or search. Cloud providers
    are never contacted by this readiness step.
    """
    status = embedding_runtime_status()
    if status["status"] != "available" or status["provider"] != "local":
        return status
    _embed_local("semantic memory readiness", "document")
    return embedding_runtime_status()


def _embed_gemini(text: str, purpose: str, *, opener=urlopen) -> dict:
    api_key = os.getenv("GEMINI_API_KEY", "").strip()
    if not api_key:
        raise EmbeddingError("Cloud memory embeddings are not configured")
    instruction = (
        "Represent this multilingual accessibility memory search query: "
        if purpose == "query"
        else "Represent this multilingual visual observation for later retrieval: "
    )
    model = os.getenv("GEMINI_EMBEDDING_MODEL", "gemini-embedding-2").strip()
    if not model or len(model) > 100:
        raise EmbeddingError("Embedding model configuration is invalid")
    endpoint = (
        "https://generativelanguage.googleapis.com/v1beta/models/"
        f"{quote(model, safe='-_.')}:embedContent"
    )
    payload = {
        "content": {"parts": [{"text": instruction + text}]},
        "outputDimensionality": EMBEDDING_DIMENSIONS,
    }
    request = Request(
        endpoint,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json", "x-goog-api-key": api_key},
        method="POST",
    )
    try:
        with opener(request, timeout=15) as response:
            raw = response.read(512 * 1024 + 1)
    except (HTTPError, URLError, TimeoutError, OSError) as exc:
        raise EmbeddingError("Embedding provider is unavailable") from exc
    if len(raw) > 512 * 1024:
        raise EmbeddingError("Embedding response is too large")
    try:
        decoded = json.loads(raw)
        values = decoded["embedding"]["values"]
    except (json.JSONDecodeError, KeyError, TypeError) as exc:
        raise EmbeddingError("Embedding provider returned malformed output") from exc
    if not isinstance(values, list) or len(values) != EMBEDDING_DIMENSIONS:
        raise EmbeddingError("Embedding provider returned the wrong dimensions")
    try:
        vector = [float(value) for value in values]
    except (TypeError, ValueError) as exc:
        raise EmbeddingError("Embedding provider returned invalid values") from exc
    if any(not math.isfinite(value) for value in vector):
        raise EmbeddingError("Embedding provider returned invalid values")
    norm = math.sqrt(sum(value * value for value in vector))
    if norm <= 0:
        raise EmbeddingError("Embedding provider returned an empty vector")
    vector = [value / norm for value in vector]
    return {"values": vector, "model": model, "dimensions": len(vector)}


def embed_text(text: str, purpose: str, *, opener=urlopen) -> dict:
    if not _enabled():
        raise EmbeddingError("Memory embeddings are disabled")
    text, purpose = _clean_request(text, purpose)
    provider = _provider()
    if provider == "local":
        return _embed_local(text, purpose)
    if provider == "gemini":
        return _embed_gemini(text, purpose, opener=opener)
    raise EmbeddingError("Embedding provider configuration is invalid")
