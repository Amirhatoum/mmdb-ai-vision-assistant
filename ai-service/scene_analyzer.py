"""Bounded, structured scene analysis through an optional Gemini provider."""

import base64
import json
import os
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen

DOOR_STATES = {"open", "closed", "partially_open", "unclear", "no_door"}
PATH_STATES = {"blocked", "not_blocked", "unclear"}
DOG_CONTEXTS = {"real_dog", "depiction", "unclear", "no_dog"}

SCENE_SCHEMA = {
    "type": "OBJECT",
    "properties": {
        "doorState": {"type": "STRING", "enum": sorted(DOOR_STATES)},
        "doorEvidence": {"type": "STRING"},
        "pathState": {"type": "STRING", "enum": sorted(PATH_STATES)},
        "pathEvidence": {"type": "STRING"},
        "dogContext": {"type": "STRING", "enum": sorted(DOG_CONTEXTS)},
        "roadClosureSignText": {"type": "STRING"},
    },
    "required": [
        "doorState",
        "doorEvidence",
        "pathState",
        "pathEvidence",
        "dogContext",
        "roadClosureSignText",
    ],
}

SCENE_PROMPT = """
Analyze this single forward-facing phone-camera image for accessibility alerts.
Use only visible evidence in this image and abstain when evidence is insufficient.

Door state:
- Return open, closed, partially_open, unclear, or no_door.
- A partly ajar door is partially_open. Glass, glare, occlusion, or an uncertain
  doorway must be unclear. Never infer that a closed door is locked.

Path state:
- Return blocked only when a visible physical obstacle or barrier appears to
  obstruct the likely walking path ahead across the image, not when it is merely
  beside the path. Return not_blocked only for the narrow visual question; this
  is not a claim that travel is safe. Otherwise return unclear.
- Do not convert a sign into verified real-world road status. Copy short road
  closure text only when clearly legible; otherwise use an empty string.

Dog context:
- real_dog means the image visibly supports a real animal in the scene.
- depiction means the dog is shown only on a poster, photo, book, or screen.
- Use unclear when that distinction cannot be made, and no_dog when absent.

Evidence fields must be short descriptions of visible cues, not probabilities.
""".strip()


class SceneAnalysisError(RuntimeError):
    """Safe provider failure that does not expose credentials or image data."""


def _clean_text(value, maximum: int) -> str:
    if not isinstance(value, str):
        return ""
    return " ".join(value.split())[:maximum]


def validate_scene_result(value: object, model: str) -> dict:
    """Validate provider output and force unsupported values to abstentions."""
    if not isinstance(value, dict):
        raise SceneAnalysisError("Scene provider returned an invalid object")

    door_state = value.get("doorState")
    path_state = value.get("pathState")
    dog_context = value.get("dogContext")

    if door_state not in DOOR_STATES:
        door_state = "unclear"
    if path_state not in PATH_STATES:
        path_state = "unclear"
    if dog_context not in DOG_CONTEXTS:
        dog_context = "unclear"

    return {
        "doorState": door_state,
        "doorEvidence": _clean_text(value.get("doorEvidence"), 240),
        "pathState": path_state,
        "pathEvidence": _clean_text(value.get("pathEvidence"), 240),
        "dogContext": dog_context,
        "roadClosureSignText": _clean_text(value.get("roadClosureSignText"), 120),
        "source": f"gemini:{model}",
    }


def _extract_json(response: object) -> object:
    try:
        candidates = response["candidates"]
        parts = candidates[0]["content"]["parts"]
        text = next(part["text"] for part in parts if "text" in part)
        return json.loads(text)
    except (KeyError, IndexError, StopIteration, TypeError, json.JSONDecodeError) as exc:
        raise SceneAnalysisError("Scene provider returned malformed structured output") from exc


def analyze_scene(jpeg_data: bytes, *, opener=urlopen) -> dict:
    """Send one JPEG to Gemini using backend-only configuration."""
    api_key = os.getenv("GEMINI_API_KEY", "").strip()
    model = os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite").strip()

    if not api_key:
        raise SceneAnalysisError("Scene analysis is not configured")
    if not model or len(model) > 100:
        raise SceneAnalysisError("Scene model configuration is invalid")
    if not jpeg_data or len(jpeg_data) > 5 * 1024 * 1024:
        raise SceneAnalysisError("Scene image must be between 1 byte and 5 MiB")

    endpoint = (
        "https://generativelanguage.googleapis.com/v1beta/models/"
        f"{quote(model, safe='-_.')}:generateContent"
    )
    payload = {
        "contents": [
            {
                "role": "user",
                "parts": [
                    {"text": SCENE_PROMPT},
                    {
                        "inlineData": {
                            "mimeType": "image/jpeg",
                            "data": base64.b64encode(jpeg_data).decode("ascii"),
                        }
                    },
                ],
            }
        ],
        "generationConfig": {
            "temperature": 0,
            "maxOutputTokens": 320,
            "responseMimeType": "application/json",
            "responseSchema": SCENE_SCHEMA,
        },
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
        with opener(request, timeout=15) as provider_response:
            raw = provider_response.read(256 * 1024 + 1)
    except (HTTPError, URLError, TimeoutError, OSError) as exc:
        raise SceneAnalysisError("Scene provider is unavailable") from exc

    if len(raw) > 256 * 1024:
        raise SceneAnalysisError("Scene provider response is too large")

    try:
        response = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise SceneAnalysisError("Scene provider returned invalid JSON") from exc

    return validate_scene_result(_extract_json(response), model)
