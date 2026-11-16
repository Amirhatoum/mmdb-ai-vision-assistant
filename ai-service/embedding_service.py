"""Consent-gated multilingual metadata embeddings through Gemini."""

import json
import math
import os
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen

EMBEDDING_DIMENSIONS = 768
MAX_EMBEDDING_TEXT_CHARS = 4000


class EmbeddingError(RuntimeError):
    """Safe embedding failure that does not expose credentials or private text."""


def embedding_runtime_status() -> dict:
    enabled = os.getenv("MMDB_EMBEDDINGS_ENABLED", "").strip().lower() == "true"
    configured = bool(os.getenv("GEMINI_API_KEY", "").strip())
    model = os.getenv("GEMINI_EMBEDDING_MODEL", "gemini-embedding-2").strip()
    return {
        "status": "available" if enabled and configured else "disabled",
        "enabled": enabled,
        "configured": configured,
        "model": model[:100],
        "dimensions": EMBEDDING_DIMENSIONS,
    }


def embed_text(text: str, purpose: str, *, opener=urlopen) -> dict:
    status = embedding_runtime_status()
    if not status["enabled"]:
        raise EmbeddingError("Cloud memory embeddings are disabled")
    api_key = os.getenv("GEMINI_API_KEY", "").strip()
    if not api_key:
        raise EmbeddingError("Cloud memory embeddings are not configured")

    if not isinstance(text, str):
        raise EmbeddingError("Embedding text is invalid")
    text = " ".join(text.split())[:MAX_EMBEDDING_TEXT_CHARS]
    if len(text) < 2:
        raise EmbeddingError("Embedding text is required")
    purpose = "query" if purpose == "query" else "document"
    instruction = (
        "Represent this multilingual accessibility memory search query: "
        if purpose == "query"
        else "Represent this multilingual visual observation for later retrieval: "
    )

    model = status["model"]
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
        headers={
            "Content-Type": "application/json",
            "x-goog-api-key": api_key,
        },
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
