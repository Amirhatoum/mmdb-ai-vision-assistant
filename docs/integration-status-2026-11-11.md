# MMDB Vision integration status — 2026-11-11

This is a live engineering status report. `PASS` means the stated behavior was
actually observed at that scope. A unit test is never presented as a physical
device pass.

## Current architecture

1. Flutter owns camera, microphone, consent controls, accessibility state and
   TTS. It sends one VP8 video track and a bidirectional data channel.
2. Go authenticates the JWT subject, owns that user's WebRTC session, decodes
   VP8 through FFmpeg, retains only the latest transient raw frame, coordinates
   bounded requests and rejects stale evidence.
3. Python loads YOLO once, lazily uses EasyOCR, and exposes authenticated
   bounded routes for OCR, structured scene analysis, optional image questions
   and optional text embeddings.
4. Visual questions use local YOLO evidence by default. One transient JPEG is
   sent to Gemini only when `MMDB_VLM_ENABLED=true`, a backend key is configured
   and the phone's on-demand image consent is enabled.
5. Meaningful YOLO/OCR metadata can be saved without images. Development uses a
   private LocalAppData JSON store; deployed mode uses PostgreSQL/pgvector and
   transaction-local RLS identity. Both share the same Go storage interface.
6. Semantic memory requires explicit phone consent plus
   `MMDB_EMBEDDINGS_ENABLED=true`. Otherwise retrieval is truthfully labelled
   text/object-label matching.

No raw camera video is recorded. The implemented memory path stores summaries,
object labels, OCR text, timestamps, source, expiry and optional embeddings.

## Physical TECNO KF8 results

| Requirement | Status | Evidence |
| --- | --- | --- |
| One-command launch | PASS | `tools/start_mmdb_dev.ps1` auto-selected the TECNO, started healthy Python/Go services, preserved app permissions, privately provisioned auth and attached Flutter. |
| Credential cleanup | PASS | App process stopped; mode-600 private config was removed; ADB reverse, ports 8000/8080 and launcher temp directory were gone. |
| Live WebRTC camera | PASS | Go received VP8, FFmpeg decoded 270x480 frames and Flutter displayed `Live stream connected`. |
| Real YOLO execution | PASS (transport/inference) | Local `yolo11n.pt` ran repeatedly on decoded frames, generally around 50–61 ms after warm-up; the dark scene produced zero objects. |
| Multiple staged object classes | NOT TESTED | No controlled objects were placed in front of the phone. |
| Unified local visual question | PASS | Typed “What can you see” traversed the new session data channel and returned one current-frame local answer labelled `local camera object analysis`. |
| Gemini open-ended visual answer | BLOCKED | No approved configured Gemini key; no real provider request was made. |
| OCR transport | PASS | A live frame reached `/vision/ocr`, returned HTTP 200 and one uncontrolled character. |
| English/Arabic OCR accuracy | NOT TESTED | The frame contained no known clearly printed test text. |
| English STT partial/final fallback | PASS (uncontrolled phrase) | The phone displayed the partial transcript `hello`, finalized it once and generated one answer. The required spoken phrase was not staged. |
| Arabic STT | BLOCKED | Android exposes no compatible Arabic recognition locale; the app displayed Arabic install/typed-fallback guidance. |
| Audible English/Arabic TTS | BLOCKED | Speaking state/callbacks were observed, but no person beside the phone confirmed audible output. |
| Stop/restart resource cleanup | PASS | Data channel closed, video track ended, inference worker and FFmpeg stopped; Start Assistant then reconnected without reinstall. |
| OCR/memory/cloud consent controls | PASS (UI/code) | Controls are off by default for cloud transfers and state exactly what is uploaded. |
| Physical memory persistence/retrieval | NOT TESTED | The camera produced no meaningful observation before wireless debugging disconnected. |

The device later disappeared from ADB and its previous wireless endpoint
actively refused reconnection. Tests after that point are marked non-physical.

## Automated evidence

- Flutter: 33 tests pass; `flutter analyze --no-pub` reports no issues; the
  post-memory-integration Android debug APK builds successfully.
- Go: `go vet ./...` and all tests pass, including local persistence after
  reopening through the backend service initialization path, deduplication,
  two-user isolation, strict semantic-only vector ranking and deletion.
- Python: 19 tests pass; Ruff and compileall pass. Provider calls use injected
  fake responses only and are therefore mocked, not real-provider evidence.
- Compose YAML parses successfully without reading the private `.env`.
- `tools/test_core_fallback.ps1` starts the real Python and Go processes with
  Gemini and PostgreSQL absent: YOLO is ready, database is disabled, local text
  memory is available, generated credentials are absent from logs, and cleanup
  leaves ports 8000/8080 free. This is a local-process pass, not an Android pass.
- A repository credential-shape scan found no live key/JWT patterns, and the
  supported Flutter build commands contain no token, signing secret, AI token,
  or Gemini key. The Android debug credential remains app-private and transient.
- Go race instrumentation is NOT RUN on this host because CGO is disabled and
  no C compiler is installed; ordinary Go tests and `go vet` pass.

## Memory modes

| Mode | Persistence | Retrieval | Current validation |
| --- | --- | --- | --- |
| Local development | `%LOCALAPPDATA%\MMDBVision\visual-observations.json`, mode 0600 where supported | Text/object labels; vectors too when a consented provider embedding exists | Save, service reinitialization, retrieval and isolation tested in Go; physical observation not yet created |
| PostgreSQL | `visual_memories`, forced RLS, transaction-local user UUID, expiry | pgvector cosine ranking for matching 768-dimension model; text fallback | SQL/code present; runtime BLOCKED because PostgreSQL/Docker was not started |

Both modes enforce 30-day default retention during startup/search/save, suppress
near-duplicates for ten minutes, cap per-user/local growth and support explicit
per-user clearing. Image references remain nullable and no image-saving flow is
enabled.

## Provider configuration and limitations

Current official Gemini documentation lists `gemini-3.5-flash-lite` as a
current general model, `gemini-embedding-2` as a stable multilingual embedding
model with recommended 768-dimensional output, and
`gemini-3.5-transcribe-live` for live transcription. Relevant references:

- <https://ai.google.dev/gemini-api/docs/models>
- <https://ai.google.dev/gemini-api/docs/embeddings>
- <https://ai.google.dev/gemini-api/docs/live-api/live-transcribe>
- <https://ai.google.dev/gemini-api/docs/logs-policy>

Cloud audio fallback is not implemented: it still needs explicit microphone
upload consent, bounded recording/deletion, project retention review, cost
limits and real bilingual tests. Camera and microphone data are never silently
uploaded.

## Highest-impact remaining work

1. Reconnect the TECNO and stage known objects plus printed English/Arabic text.
2. Have a person confirm English and Arabic audibility and speak the required
   acceptance phrases.
3. With approved credentials and consent, execute one real Gemini image answer
   and multilingual embedding retrieval; record latency and provider model.
4. Create a real observation, restart all services, retrieve it by paraphrase,
   then repeat with Arabic and a second user-isolation account.
5. Validate the PostgreSQL migration/RLS/vector path and full Compose stack on a
   host with sufficient disk without deleting `postgres_data`.
6. Test Wi-Fi interruption recovery, then implement the still-missing dashboard
   and production identity/TLS/TURN deployment.
