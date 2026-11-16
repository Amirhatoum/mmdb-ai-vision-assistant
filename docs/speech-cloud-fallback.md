# Speech recognition and optional cloud fallback

## Current behavior

MMDB Vision uses Android's installed speech-recognition service first. English
recognition, immediate partial transcripts, guarded best-partial fallback,
silence/timeout handling and typed input work without sending microphone audio
through the MMDB backend. Arabic recognition is offered only when Android
reports a compatible Arabic locale; the app does not pretend that an absent
locale is available.

The TECNO KF8 test device currently exposes English recognition but no usable
Arabic recognition locale. This is a device/recognizer limitation, not evidence
that Arabic speech recognition works.

## Gemini capability assessment (checked 2026-11-11)

The already-supported optional provider can technically supply a cloud
fallback. Google's current official documentation describes:

- `gemini-3.5-transcribe` for uploaded audio transcription with automatic
  language identification; and
- `gemini-3.5-transcribe-live` over the Gemini Live API for incremental,
  low-latency transcription.

Official references:

- <https://ai.google.dev/gemini-api/docs/transcribe>
- <https://ai.google.dev/gemini-api/docs/live-api/live-transcribe>
- <https://ai.google.dev/gemini-api/docs/logs-policy>

The repository's existing `gemini-2.5-flash-lite` image-analysis default is
still listed as a served stable model, although Google recommends newer models
for new projects. No model change should be claimed as verified until a real
request succeeds with the developer's configured project.

## Decision

Cloud transcription is deliberately **not enabled yet**. Implementing it safely
requires all of the following product work, not merely an API call:

1. a separate, explicit microphone-upload consent that is off by default;
2. a visible cloud-active indicator and a local/typed fallback;
3. bounded utterance recording, cancellation and deletion of temporary audio;
4. backend-only provider credentials, request timeouts and cost limits;
5. review of the configured project's logging and retention settings; and
6. real English and Arabic device tests with latency and transcript evidence.

Until those controls exist and a `GEMINI_API_KEY` is separately configured,
MMDB Vision keeps audio local to Android recognition. It never silently uploads
microphone recordings and never treats a missing Arabic locale as supported.
