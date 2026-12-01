"""Grounded, on-demand image questions through the optional Gemini provider."""

import base64
import json
import os
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen

MAX_QUESTION_CHARS = 500
MAX_CONTEXT_TURNS = 4


class QuestionAnalysisError(RuntimeError):
    """Safe provider failure that never includes credentials or image bytes."""


class QuestionRateLimited(QuestionAnalysisError):
    """Google answered 429: too many requests for this key right now."""



def spoken_style(language: str) -> str:
    """Speech-first answer style. Arabic answers are Lebanese and short;
    the reply starts with the answer itself."""
    if language == "ar":
        return (
            "Reply in natural spoken Lebanese Arabic (for example في, "
            "ما في, هيدا, "
            "قدامك), or in clear Modern Standard "
            "Arabic if the question was asked in Modern Standard Arabic. Start "
            "directly with the answer: no greeting, no 'sure' or 'of course', "
            "no repeating the question, no explaining what you are. Use Arabic "
            "words only; keep English only for names, brands or text read from "
            "the image. One short sentence of about 15 words, the most "
            "important thing first; a second short sentence only if it is "
            "really needed."
        )
    return (
        "Start directly with the answer: no greeting, no 'sure', no repeating "
        "the question. One short sentence of about 15 words, the most "
        "important thing first; a second short sentence only if it is really "
        "needed."
    )

def _bounded_text(value: object, maximum: int) -> str:
    if not isinstance(value, str):
        return ""
    return " ".join(value.split())[:maximum]


def question_runtime_status() -> dict:
    enabled = os.getenv("MMDB_VLM_ENABLED", "").strip().lower() == "true"
    configured = bool(os.getenv("GEMINI_API_KEY", "").strip())
    model = (
        os.getenv("GEMINI_QUESTION_MODEL", "").strip()
        or os.getenv("GEMINI_MODEL", "").strip()
        or "gemini-3.5-flash-lite"
    )
    return {
        "status": "available" if enabled and configured else "disabled",
        "enabled": enabled,
        "configured": configured,
        "model": model[:100],
    }


def _validate_metadata(metadata: object) -> tuple[str, str, list[dict], str]:
    if not isinstance(metadata, dict):
        raise QuestionAnalysisError("Question metadata is invalid")

    question = _bounded_text(metadata.get("question"), MAX_QUESTION_CHARS)
    if len(question) < 2:
        raise QuestionAnalysisError("Question is required")

    language = _bounded_text(metadata.get("language"), 8).lower()
    language = "ar" if language.startswith("ar") else "en"

    observations = _bounded_text(metadata.get("observations"), 1600)

    context = []
    raw_context = metadata.get("context")
    if isinstance(raw_context, list):
        for item in raw_context[-MAX_CONTEXT_TURNS:]:
            if not isinstance(item, dict):
                continue
            prior_question = _bounded_text(item.get("question"), 300)
            prior_answer = _bounded_text(item.get("answer"), 600)
            if prior_question and prior_answer:
                context.append(
                    {
                        "question": prior_question,
                        "answer": prior_answer,
                    }
                )

    return question, language, context, observations


def _extract_answer(response: object, model: str, language: str) -> dict:
    try:
        candidates = response["candidates"]
        parts = candidates[0]["content"]["parts"]
        text = next(part["text"] for part in parts if "text" in part)
        parsed = json.loads(text)
    except (KeyError, IndexError, StopIteration, TypeError, json.JSONDecodeError) as exc:
        raise QuestionAnalysisError("Question provider returned malformed output") from exc

    answer = _bounded_text(parsed.get("answer") if isinstance(parsed, dict) else None, 1200)
    if not answer:
        raise QuestionAnalysisError("Question provider returned an empty answer")
    has_arabic = any("\u0600" <= character <= "\u06ff" for character in answer)
    has_latin = any(character.isascii() and character.isalpha() for character in answer)
    if language == "ar" and not has_arabic:
        raise QuestionAnalysisError("Question provider returned the wrong language")
    if language == "en" and not has_latin:
        raise QuestionAnalysisError("Question provider returned the wrong language")
    return {"answer": answer, "source": f"gemini:{model}"}


def answer_image_question(
    jpeg_data: bytes,
    metadata: object,
    *,
    opener=urlopen,
) -> dict:
    """Ask one question about one transient JPEG without retaining the image."""
    status = question_runtime_status()
    if not status["enabled"]:
        raise QuestionAnalysisError("Cloud image questions are disabled")

    api_key = os.getenv("GEMINI_API_KEY", "").strip()
    if not api_key:
        raise QuestionAnalysisError("Cloud image questions are not configured")

    model = status["model"]
    if not model or len(model) > 100:
        raise QuestionAnalysisError("Question model configuration is invalid")
    if not jpeg_data or len(jpeg_data) > 5 * 1024 * 1024:
        raise QuestionAnalysisError("Question image must be between 1 byte and 5 MiB")

    question, language, context, observations = _validate_metadata(metadata)
    requested_language = "Arabic" if language == "ar" else "English"
    prompt = (
        "You are MMDB Vision, an accessibility camera assistant. Answer the "
        f"user in concise {requested_language}. {spoken_style(language)} "
        "Use only visible evidence in "
        "this current image and the explicitly supplied local observations. "
        "Do not infer identities, hidden areas, exact distance, road safety, "
        "or that a path is clear. Never say that anything is safe. When the "
        "image does not clearly show the answer (blurry, dark, too far, cut "
        "off), say so plainly: in English start with \"I'm not sure\", in "
        "Arabic with \"مش متأكد\", then say what you can see. "
        "Conversation history is context, not current visual evidence. "
        "Never claim an earlier observation is still present.\n\n"
        f"Current local observations:\n{observations or 'None available.'}\n\n"
        f"Recent conversation:\n{json.dumps(context, ensure_ascii=False)}\n\n"
        f"Current question:\n{question}"
    )

    endpoint = (
        "https://generativelanguage.googleapis.com/v1beta/models/"
        f"{quote(model, safe='-_.')}:generateContent"
    )
    payload = {
        "contents": [
            {
                "role": "user",
                "parts": [
                    {"text": prompt},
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
            "temperature": 0.1,
            # Two short spoken sentences; fewer tokens to generate is faster.
            "maxOutputTokens": 120,
            # Same answers at a quarter of the image tokens (1136 -> 289) and
            # a little faster (measured 2026-11-29).
            "mediaResolution": "MEDIA_RESOLUTION_LOW",
            "responseMimeType": "application/json",
            "responseSchema": {
                "type": "OBJECT",
                "properties": {"answer": {"type": "STRING"}},
                "required": ["answer"],
            },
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
        # A spoken answer cannot wait long: the backend answers from the
        # local detector when this takes longer.
        with opener(request, timeout=8) as provider_response:
            raw = provider_response.read(256 * 1024 + 1)
    except HTTPError as exc:
        if exc.code == 429:
            raise QuestionRateLimited("Question provider rate limit (429)") from exc
        raise QuestionAnalysisError("Question provider is unavailable") from exc
    except (URLError, TimeoutError, OSError) as exc:
        raise QuestionAnalysisError("Question provider is unavailable") from exc

    if len(raw) > 256 * 1024:
        raise QuestionAnalysisError("Question provider response is too large")
    try:
        response = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise QuestionAnalysisError("Question provider returned invalid JSON") from exc
    return _extract_answer(response, model, language)


def text_question_status() -> dict:
    enabled = os.getenv("MMDB_TEXT_QUESTIONS_ENABLED", "").strip().lower() == "true"
    configured = bool(os.getenv("GEMINI_API_KEY", "").strip())
    return {"enabled": enabled and configured, "model": question_runtime_status()["model"]}


def answer_text_question(metadata: object, *, opener=urlopen) -> dict:
    """Answer a general-knowledge question as text only.

    No image, location or account data is sent: only the question and the
    last few conversation turns. Real-time facts are refused rather than
    guessed, because the model has no live data.
    """
    status = text_question_status()
    if not status["enabled"]:
        raise QuestionAnalysisError("General questions are disabled")
    api_key = os.getenv("GEMINI_API_KEY", "").strip()
    model = status["model"]
    if not model or len(model) > 100:
        raise QuestionAnalysisError("Question model configuration is invalid")
    question, language, context, _ = _validate_metadata(metadata)
    requested_language = (
        "Arabic, in a natural Lebanese register that a Lebanese listener "
        "understands easily" if language == "ar" else "English"
    )
    prompt = (
        "You are MMDB Vision, a spoken assistant for a blind user. Answer in "
        f"{requested_language}, in at most three short sentences suitable "
        f"for speech, with no lists, markdown or emojis. {spoken_style(language)} "
        "You have no live "
        "data: for news, prices, sports results, schedules or anything that "
        "changes over time, say you cannot check live information instead "
        "of guessing. Do not give medical, legal or financial instructions "
        "beyond general safety information. If unsure, say so.\n\n"
        f"Recent conversation:\n{json.dumps(context, ensure_ascii=False)}\n\n"
        f"Question:\n{question}"
    )
    endpoint = (
        "https://generativelanguage.googleapis.com/v1beta/models/"
        f"{quote(model, safe='-_.')}:generateContent"
    )
    payload = {
        "contents": [{"role": "user", "parts": [{"text": prompt}]}],
        "generationConfig": {
            "temperature": 0.3,
            "maxOutputTokens": 320,
            "responseMimeType": "application/json",
            "responseSchema": {
                "type": "OBJECT",
                "properties": {"answer": {"type": "STRING"}},
                "required": ["answer"],
            },
        },
    }
    request = Request(
        endpoint,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json", "x-goog-api-key": api_key},
        method="POST",
    )
    try:
        with opener(request, timeout=15) as provider_response:
            raw = provider_response.read(256 * 1024 + 1)
    except (HTTPError, URLError, TimeoutError, OSError) as exc:
        raise QuestionAnalysisError("Question provider is unavailable") from exc
    if len(raw) > 256 * 1024:
        raise QuestionAnalysisError("Question provider response is too large")
    try:
        response = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise QuestionAnalysisError("Question provider returned invalid JSON") from exc
    return _extract_answer(response, model, language)
