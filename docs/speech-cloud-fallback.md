# Local speech recognition and optional cloud fallback

## Current behavior

MMDB Vision now uses a private, local whisper.cpp Base service first for
foreground questions. The Flutter client records one mono 16-bit PCM utterance
at 16 kHz, performs amplitude-based endpointing locally, sends at most 2 MiB to
the authenticated MMDB backend, and deletes the temporary WAV after every
outcome. The Go service proxies only to the authenticated Python service; no
provider credential or external speech API is involved.

If the local recorder, backend, model, network path or transcription response
is unavailable, the app automatically uses Android's installed speech service.
English partial/final transcripts, guarded best-partial recovery and typed
input remain available through that path. Arabic phone recognition is offered
only when Android reports a compatible Arabic locale.

Foreground `Start Assistant` activation uses the bundled, local sherpa-onnx
English GigaSpeech keyword model. It releases the microphone before assistant
capture or speech output. The model is English-only: when it is unavailable,
or for Arabic activation, the installed phone recognizer is used. Background
activation is not claimed.

The previously observed TECNO KF8 recognizer exposed English but no usable
Arabic locale. That is a device/recognizer limitation. The local whisper.cpp
Base model accepts Arabic, but its labeled FLEURS result (normalized WER
0.5333) is not accurate enough to remove the phone/typed fallback.

## Privacy and resource controls

- audio is accepted only on authenticated endpoints;
- strict PCM format, 0.2-30 second duration and 2 MiB limits apply;
- inference is CPU-only and serialized to one request at a time;
- each request uses a fresh temporary directory with a 45-second CLI timeout;
- the client deletes transient audio after success, failure or cancellation;
- no microphone audio is stored as a memory or exported; and
- assistant speech stops microphone capture to avoid self-triggering.

Physical microphone, Android audio-focus and interruption acceptance remain
paused until the user resumes device testing.

## Optional cloud capability assessment (checked 2026-11-11)

The already-supported optional Gemini provider can technically supply a cloud
fallback. Google's official documentation describes
`gemini-3.5-transcribe` for uploaded audio and
`gemini-3.5-transcribe-live` for incremental transcription:

- <https://ai.google.dev/gemini-api/docs/transcribe>
- <https://ai.google.dev/gemini-api/docs/live-api/live-transcribe>
- <https://ai.google.dev/gemini-api/docs/logs-policy>

Cloud transcription remains disabled. Enabling it requires separate explicit
microphone-upload consent, a cloud-active indicator, backend-only credentials,
provider retention review, cost limits and real device acceptance. MMDB Vision
does not silently upload microphone recordings.
