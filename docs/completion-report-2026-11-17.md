# MMDB Vision completion report — 2026-11-17

This report covers the continuation after commits `d1d902c` and `e1fafeb` on
`beast-mode-upgrade`. Status is evidence-based: configuration boundaries are
not called operational when their credential, model, dataset, or hardware was
unavailable.

## Added files

| File | Purpose |
| --- | --- |
| `ai-service/privacy_processor.py` | In-memory YuNet face and YOLO person anonymization with checksum-pinned face model and fail-closed JPEG output. |
| `ai-service/privacy_routes.py` | Authenticated bounded `/privacy/redact` service route. |
| `ai-service/test_privacy_processor.py` | Privacy-region, deduplication and invalid-input tests. |
| `backend/conversation_store.go` | Atomic local and RLS PostgreSQL conversation persistence. |
| `backend/conversation_store_test.go` | Conversation validation, persistence and owner-isolation tests. |
| `backend/dashboard_api.go` | Authenticated real-data dashboard API for system, live sessions, memories, conversations, export and settings. |
| `backend/dashboard_api_test.go` | Dashboard owner isolation and explicit live-consent tests. |
| `backend/elevenlabs.go` | Disabled-by-default ElevenLabs proxy with server-only key, voice selection, persistent daily budget and bounded audio. |
| `backend/elevenlabs_test.go` | Disabled-state and authenticated upstream audio-proxy tests. |
| `backend/postgres_integration_test.go` | Opt-in real PostgreSQL/pgvector memory, protected-media, conversation and RLS round trip. |
| `backend/privacy_client.go` | In-memory backend-to-AI privacy client; no raw temporary image. |
| `backend/protected_media.go` | Atomic mode-0600 storage and bounded read/delete for already-protected JPEGs. |
| `backend/session_registry.go` | User-owned active-session registry and consent-gated dashboard snapshots. |
| `compose.isolated.yml` | Alternate-port overlay for non-disruptive acceptance testing. |
| `dashboard/.dockerignore` | Excludes Node/build/Git artifacts from container context. |
| `dashboard/Dockerfile` | Multi-stage Vite build and unprivileged Nginx runtime. |
| `dashboard/README.md` | Dashboard development and security notes. |
| `dashboard/index.html` | Vite application entry document. |
| `dashboard/nginx.conf` | API reverse proxy, no-store and strict browser security headers. |
| `dashboard/package.json` | React/Vite/TypeScript scripts and pinned dependencies. |
| `dashboard/package-lock.json` | Reproducible npm dependency graph. |
| `dashboard/src/App.tsx` | Functional authenticated overview, live vision, memory, conversation, export and settings UI. |
| `dashboard/src/App.test.tsx` | Login/dashboard rendering tests. |
| `dashboard/src/api.ts` | JWT-authenticated backend client and protected binary retrieval. |
| `dashboard/src/api.test.ts` | API authorization and error-contract tests. |
| `dashboard/src/main.tsx` | React bootstrap. |
| `dashboard/src/styles.css` | Responsive high-contrast operations-console design. |
| `dashboard/src/test/setup.ts` | Vitest DOM setup. |
| `dashboard/src/types.ts` | API types, including detections and ground segmentation. |
| `dashboard/src/vite-env.d.ts` | Vite TypeScript environment declarations. |
| `dashboard/tsconfig.app.json` | Strict no-emit application TypeScript configuration. |
| `dashboard/tsconfig.json` | Project references. |
| `dashboard/tsconfig.node.json` | Strict no-emit Vite configuration checking. |
| `dashboard/vite.config.ts` | React and Vitest Vite configuration. |
| `docs/BEAST_MODE_PROGRESS.md` | Session continuity ledger and exact blockers. |
| `docs/completion-report-2026-11-17.md` | This strict continuation report. |
| `mobile/lib/services/natural_speech_output_provider.dart` | Authenticated bounded MP3 retrieval and interruptible `audioplayers` playback. |
| `mobile/test/natural_speech_output_provider_test.dart` | Speech endpoint, authentication and audio playback tests. |

## Modified files

| File | Change |
| --- | --- |
| `.env.example` | Added dashboard, protected-media, YuNet checksum and disabled-by-default ElevenLabs settings. |
| `.github/workflows/quality.yml` | Added dashboard verification/container build and retained database/Android gates. |
| `.github/workflows/release.yml` | Added dashboard release image matrix entry. |
| `.github/workflows/security.yml` | Added dashboard runtime/build dependency audits with critical build-tool findings blocking. |
| `README.md` | Replaced stale Angular/metadata-only claims with the implemented product, privacy, voice and isolated Compose workflow. |
| `ai-service/Dockerfile` | Pinned the validated CPU PyTorch/torchvision pair and added bounded pip retry/timeout settings for more predictable clean builds. |
| `ai-service/main.py` | Registered the authenticated privacy processor/route. |
| `ai-service/perception_config.py` | Added checksum-pinned YuNet path and scheduled segmentation profile setting. |
| `ai-service/perception_engine.py` | Executes configured road/sidewalk segmentation on a bounded schedule and emits non-safety-claiming coverage. |
| `ai-service/test_perception_engine.py` | Added surface-mask contract coverage. |
| `backend/ai_pipeline.go` | Validates and transports bounded ground-segmentation results. |
| `backend/ai_pipeline_test.go` | Added ground-segmentation validation tests. |
| `backend/assistant_query.go` | Persists successful grounded visual/memory answers as conversations. |
| `backend/main.go` | Initializes conversation storage and registers dashboard routes/status. |
| `backend/memory_service.go` | Consent-gated privacy processing and protected-image attachment; failures store metadata only. |
| `backend/memory_store.go` | Added list/get/delete APIs, protected-media metadata, transactional cleanup and PostgreSQL round trips. |
| `backend/memory_store_test.go` | Added protected image validation, deletion and expiry cleanup tests. |
| `backend/webrtc.go` | Added session registry, dashboard live consent, protected-media consent and segmentation transport. |
| `compose.yml` | Added dashboard, privacy model, protected volume and natural-voice settings. |
| `db/init/001_schema.sql` | Additive conversation table, indexes, grants and forced RLS policies. |
| `db/tests/rls_test.sql` | Verifies memory and conversation isolation for the application role. |
| `mobile/lib/screens/camera_screen.dart` | Foreground hands-free loop, live/privacy consent, natural-voice opt-in and segmentation disclosure. |
| `mobile/lib/services/speech_service.dart` | Separates immediate warning output from optional natural answers and fallback. |
| `mobile/lib/services/voice_command_processor.dart` | Adds English/Arabic Start Assistant command routing. |
| `mobile/lib/services/webrtc_service.dart` | Adds live/media consent commands and strict segmentation parsing. |
| `mobile/pubspec.yaml`, `mobile/pubspec.lock` | Adds pinned `audioplayers` integration. |
| `mobile/test/assistant_answer_test.dart` | Adds consent/memory and segmentation parsing coverage. |
| `mobile/test/speech_output_provider_test.dart` | Verifies warning-local versus answer-natural routing. |
| `mobile/test/voice_command_processor_test.dart` | Verifies English/Arabic start commands. |

## Removed files

No tracked product file was removed in this continuation. Four untracked,
reproducible TypeScript outputs (`vite.config.js`, `vite.config.d.ts`, and two
`*.tsbuildinfo` files) were removed after reference search; compiler state is
now redirected under ignored `node_modules` and config emission is disabled.

## Technology decisions

| Area | Decision and evidence |
| --- | --- |
| General detection | Retain YOLO11n as the proven default and YOLO26n as an integrated selectable candidate. The recorded one-image CPU benchmark favored YOLO11n (40.4 ms median versus 46.8 ms) and provides no labeled accuracy evidence for a safety-sensitive switch. |
| Hazard/sign models | Real scheduled inference roles and YOLO26 training/validation tooling exist; activation remains blocked by licensed class-mapped weights and a held-out corpus. No unsupported class is advertised. |
| Ground segmentation | The configured Ultralytics segment model now actually executes every 2–3 frames by profile and reaches Flutter/dashboard. Optional-model inference failures degrade to general detection instead of aborting the request. No validated road/sidewalk checkpoint is present, so runtime activation remains blocked. |
| Depth Anything V2 | Relative-only adapter is integrated and scheduled; local model directory and target-device benchmark remain missing. No meters or crossing-safety conclusion is produced. |
| YOLOE-26n | Researched but not activated: the text-prompt path adds a large CLIP asset and no validated product search flow/model asset is present. |
| OCR | Preserve working EasyOCR rollback. PaddleOCR adapter is complete at the contract boundary; runtime/model directories and bilingual benchmark corpus are missing. |
| Wake/STT | Foreground phone recognition supplies touch-free Start/Stop and question turns in validated installed locales. sherpa Arabic keyword weights and whisper.cpp native/model assets are absent; no background claim is made. |
| Speech output | ElevenLabs proxy and mobile playback are implemented but paid calls remain disabled. Phone TTS is immediate for hazards and automatic for every cloud failure. |
| Media transport | Retain Pion and FFmpeg. No measured 1:1 reliability/latency benefit justifies LiveKit or GStreamer migration. |
| Dashboard | React 19 + Vite + TypeScript, guided by the Sites skill, with real authenticated APIs and no simulated data. |
| Database | PostgreSQL/pgvector plus forced RLS retained and exercised with the application role. Local atomic stores remain the degraded fallback. |

## Feature status

| Feature | Status |
| --- | --- |
| Camera-first Flutter application | Implemented and automated-test/build validated; latest changes still need a physical-device run. |
| Foreground spoken Start/Stop and questions | Implemented and tested with phone recognizer fallback; sherpa/whisper native runtimes blocked by absent assets/device work. |
| Silent default and priority hazard warnings | Implemented and tested. |
| General object detection and relative spatial metadata | Implemented and tested. |
| YOLO26 general candidate | Integrated and benchmarked on one image; not accuracy-qualified as default. |
| Specialized hazards/traffic signs | Pipeline implemented; operational classes blocked by approved weights/datasets. |
| Ground segmentation | End-to-end contract implemented and tested; real inference blocked by a validated checkpoint. |
| Relative depth | Adapter implemented and unit tested; real inference blocked by model directory/hardware benchmark. |
| English/Arabic OCR | EasyOCR path implemented; controlled bilingual accuracy test and Paddle runtime assets remain. |
| Visual/semantic memory and conversations | Implemented and tested against real PostgreSQL/pgvector with RLS. |
| Face/person protection before persistence | Implemented, real YuNet execution tested, and fail-closed. Multiple representative consented images remain a manual validation requirement. |
| React dashboard | Implemented and exercised through its Nginx proxy against the isolated real Go/PostgreSQL/AI services; no fake records or feeds are used. |
| ElevenLabs natural voice | Backend/mobile integration tested without a paid call; credential, voice IDs, privacy review and spending approval blocked. |
| Production deployment | Not implemented; blocked by identity, HTTPS/TURN, signing, secrets and deployment authorization. |

## Test results

Environment: Windows, Go 1.27.4, Python 3.12, Flutter 3.47.7 / Dart
3.13.5, Node 24.8.0, Docker Desktop, CPU inference.

| Check | Actual result |
| --- | --- |
| `go test ./...`, `go vet ./...`, `go build ./...` | PASS. |
| Opt-in `TestPostgresMemoryAndConversationRoundTripIntegration` in a Go 1.27.4 container on the isolated network | PASS in 0.08 s: protected JPEG, nullable metadata-only record, vector retrieval, RLS, conversation and cleanup. |
| `db/tests/rls_test.sql` against isolated pgvector PostgreSQL | PASS, including memory and conversation owner isolation. |
| AI Ruff/compile/unittest | PASS, 35 tests. |
| Real YuNet privacy execution on OpenCV Lena sample | PASS: one face/person region, protected JPEG only; this is execution evidence, not perfect-detection evidence. |
| Flutter analyze/test | PASS, 47 tests. |
| Dashboard typecheck/Vitest/build | PASS, 3 tests; production bundle about 239 kB JS / 74 kB gzip. |
| `npm audit --omit=dev --audit-level=high` | PASS, zero production vulnerabilities. |
| Full npm audit | BLOCKED upstream: six high findings derive from the newly published picomatch ReDoS advisory; current 4.0.7 is still affected. No Node packages enter the Nginx runtime image. |
| Compose base + isolated overlay config | PASS; ports 18000, 18080 and 15173. |
| Backend and dashboard container builds | PASS. |
| Isolated full-stack startup | PASS: database, AI, backend and dashboard became healthy without changing the healthy default stack. The current AI source was layered on the previously validated dependency image because the clean rebuild was network-blocked. |
| Authenticated dashboard acceptance | PASS: unauthenticated session returned 401; authorized session/system/live/memories/conversations/export/settings returned 200; system reported database `ready`, memory `postgres-vector`, conversations `postgres`, AI `ok`; paid speech stayed disabled with 503. Dashboard returned CSP and `no-store`. |
| Real isolated AI requests | PASS: the checked-in chair image produced HTTP 200, one YOLO general detection, and a bounded privacy-redacted JPEG with privacy-version header. This image has no face and therefore supplements rather than replaces the earlier real YuNet face execution. |
| Real isolated OCR request | PASS/ABSTAINED: EasyOCR processed the no-text chair image in 11,385 ms and correctly returned empty text/lines rather than inventing text. This is execution and abstention evidence, not a bilingual accuracy benchmark. |
| Isolated service recovery | PASS: AI, backend and dashboard were restarted together and all three real health endpoints returned 200 within the bounded recovery window. |
| AI clean container build | BLOCKED by external network: the isolated retry reached 72.4/209.5 MB of the PyTorch CPU wheel, then `download-r2.pytorch.org` timed out after about 25 minutes. A cache-assisted retry could not import local-image cache metadata. |
| Android debug APK | PASS on retry after the transient Gradle download failures: 219,974,631 bytes, SHA-256 `DF06C4E8893431BFE6DC40BD791D97014E4A6BA4EFD3BCCD951E2ABEC1B652BD`. Flutter reported a forward-compatibility warning for existing `flutter_tts`/`flutter_webrtc` Kotlin plugin usage; it did not fail this build. |
| Physical Android/iOS acceptance | NOT RUN: no device is connected. |

## Cleanup report

### Safely removed

- Only the four untracked TypeScript compiler outputs described above. Search
  found no references, the TypeScript configuration was corrected, and
  typecheck/build passed after removal.
- After acceptance, the five `mmdb-completion-audit` containers and their
  isolated network, PostgreSQL test volume and protected-media test volume were
  removed. They contained test data only. The original `mmdb-vision` AI,
  backend and database containers remained healthy throughout and afterward.

### Refactored

- Memory persistence now removes protected files transactionally on expiry,
  cap eviction and deletion.
- Voice output distinguishes urgent local warnings from optional cloud answers.
- Segmentation configuration now drives real scheduled inference and transport.
- Optional hazard, sign, segmentation and depth inference failures now degrade
  without suppressing successful required general detection.
- Runtime dashboard and user data share one authenticated/RLS boundary.

### Preserved

- Pion, FFmpeg, EasyOCR, Flutter phone STT/TTS, YOLO11 rollback, Gemini opt-in
  paths, local memory fallback, all mobile platform projects, model files,
  database volumes and the healthy default Docker stack.

### Requires developer decision

- Provider credentials/privacy terms and explicit paid ElevenLabs/Gemini use.
- Licensed datasets/checkpoints and acceptance thresholds for hazard, sign and
  road/sidewalk segmentation models.
- sherpa keyword/Arabic model choice and whisper.cpp model/native placement.
- Depth Anything and PaddleOCR asset provisioning/performance budgets.
- Production identity, secret manager, HTTPS/TURN, signing and deployment.

## Manual requirements

1. Run the latest APK on a real Android phone and verify English/Arabic audible
   output, audio focus, foreground start/stop, interruptions and network loss.
2. Supply consented, licensed, representative multi-face privacy images and
   review stored/dashboard/export artifacts—not just detector output.
3. Provide approved model assets/datasets and run labeled false-negative,
   latency, thermal and battery evaluation before enabling safety-related roles.
4. Configure ElevenLabs only after approving spend/privacy and choosing English
   and Arabic voice IDs; keep the server and phone switches off otherwise.
5. Provision production TLS/TURN, identity, signing and secret storage before
   any external deployment.
