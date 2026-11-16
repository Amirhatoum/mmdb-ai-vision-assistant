# Beast-mode milestone change report — 2026-11-17

This report is intentionally strict: a capability is not called working when
its required checkpoint, credential, dataset, operating system or device was
unavailable.

## Added files

| File | Purpose |
| --- | --- |
| `ai-service/perception_config.py` | Validated low-resource, balanced and high-performance profiles plus local model roles. |
| `ai-service/perception_engine.py` | Lazy modular Ultralytics orchestration, safe optional modules, spatial metadata, priority ordering and timing counters. |
| `ai-service/depth_estimator.py` | Local-only Depth Anything V2 Transformers adapter. |
| `ai-service/relative_depth.py` | Coarse within-frame box ranking with no meter output. |
| `ai-service/benchmark_perception.py` | Reproducible warm CPU latency/RSS comparison for existing checkpoints. |
| `ai-service/train_specialized_detector.py` | Bounded YOLO26 fine-tuning and validation entry point for an approved local dataset. |
| `ai-service/requirements-depth.txt` | Optional Depth Anything dependency group. |
| `ai-service/requirements-paddleocr.txt` | Optional PaddleOCR package group. |
| `ai-service/test_perception_engine.py` | Detection-contract and relative-depth abstention tests. |
| `ai-service/test_paddle_ocr_provider.py` | Arabic/English PaddleOCR v3 result-normalization test without downloads. |
| `backend/ai_pipeline_test.go` | AI response validation, enum, distance-unit and compatibility tests. |
| `mobile/lib/services/speech_output_provider.dart` | Provider contract and immediate Flutter TTS fallback implementation. |
| `mobile/test/speech_output_provider_test.dart` | Output-provider delegation test. |
| `docs/beast-mode-audit-2026-11-17.md` | Evidence-backed repository, architecture, security and technology audit. |
| `docs/perception-model-operations.md` | Model provisioning, profiling, benchmarking and training operations. |
| `docs/beast-mode-change-report-2026-11-17.md` | This exact milestone report. |

## Modified files

Core configuration and documentation:

- `.env.example` — documented model mounts, profiles, optional checkpoints and
  OCR selection without embedding secrets.
- `compose.yml` — read-only model mount and explicit perception/OCR variables.
- `README.md` — accurate modular stack, audit link and model startup guidance.
- `docs/api-contracts.md` — corrected signaling route and documented validated
  relative-only detection fields and protected metrics.
- `ai-service/.dockerignore` — model artifacts no longer leak into images by
  accident.
- `tools/test_core_fallback.ps1` — supports validated isolated alternate ports,
  allowing tests without disrupting the running Docker stack.

Python service:

- `ai-service/main.py` — canonical API delegates to the perception engine,
  exposes protected aggregate metrics and reports module readiness.
- `ai-service/ocr_processor.py` — provider selection, PaddleOCR v3 adapter,
  explicit local assets, EasyOCR rollback and provider reporting.
- `ai-service/requirements.txt`, `requirements-ocr.txt`, and
  `requirements-test.txt` — Pillow 13 security fix and complete test/audit
  dependencies.
- `ai-service/test_api.py` — new engine readiness and protected route coverage.
- `ai-service/ocr_routes.py`, `question_analyzer.py`, `scene_analyzer.py`,
  `security.py`, `test_embedding_service.py`, `test_ocr.py`,
  `test_question_analyzer.py`, and `test_scene_analyzer.py` — Ruff formatting
  normalization only; behavior was preserved and the full suite was rerun.

Go backend:

- `backend/ai_pipeline.go` — validates all AI observations, rejects unsupported
  distance claims, retains performance metadata and logs perception failures.
- `backend/webrtc.go` — propagates safe observation metadata, reports send
  errors, and bounds ICE gathering to 15 seconds with request cancellation.
- `backend/go.mod` and `backend/Dockerfile` — Go 1.27.4 security fix for
  GO-2026-6859.

Flutter:

- `mobile/lib/screens/camera_screen.dart` — full-screen camera-first experience,
  high-contrast primary controls, live accessible statuses and full control
  sheet preserving OCR, questions, memory and location.
- `mobile/lib/services/webrtc_service.dart` — strict perception metadata parser
  with backward-compatible conservative defaults.
- `mobile/lib/services/alert_coordinator.dart` — confirmed prioritized obstacle
  and hazard alerts, far/low suppression, cooldowns, uncertainty language and
  urgent hazard interruption of conversational speech.
- `mobile/lib/services/speech_service.dart` — speech recognition retained while
  output now delegates through the provider interface.
- `mobile/test/alert_coordinator_test.dart` — obstacle, hazard, suppression and
  interruption regression coverage.

Go files may appear locally as line-ending/format refreshes after `gofmt`, but
no semantic diff exists outside the Go files explicitly listed above.

## Removed files

- `ai-service/detector.py` — removed after confirming it was an unreferenced
  standalone experiment that loaded `yolo11n.pt` and printed one result outside
  authentication, queues, health, API contracts and tests. Repository search
  found no imports or runtime/build references. Baseline and final Python,
  backend, integration and Android checks passed. The real detector remains in
  the canonical FastAPI application, so no fallback capability was lost.

## Technology decisions

| Technology | Decision | Evidence |
| --- | --- | --- |
| YOLO11n | Retained default | Existing end-to-end path; current one-image benchmark cannot establish a safer replacement. |
| YOLO26n | Integrated candidate, not default | Official support, local checkpoint and benchmark work; labeled accuracy absent and warm median was not better in the reproducible run. |
| Hazard/sign/segmentation | Configured and trainable, disabled by default | No checkpoint with verified provenance, classes, license and held-out results was available. |
| Depth Anything V2 | Local optional adapter, disabled | Small-model license and relative-depth contract are suitable; weights and target-hardware validation absent. |
| EasyOCR | Preserved default/rollback | Actual local provider still loads and executes. |
| PaddleOCR | Adapter implemented, activation deferred | Official PP-OCRv5 Arabic recognizer covers Arabic+English; engine/assets and benchmark corpus absent. |
| Pion/WebRTC | Retained | Integrated 1:1 pipeline; LiveKit adds SFU, token, room, agent and deployment migration with no measured current benefit. |
| FFmpeg | Retained | Actual VP8 decode path works; no GStreamer performance proof. |
| Phone STT/TTS | Retained; TTS abstracted | Only locally tested voice path and immediate warning fallback. |
| sherpa-onnx / whisper.cpp | Deferred | No approved models, native bridge, false-trigger/transcription corpus or device measurements. |
| ElevenLabs | Interface-ready but blocked | No credential, voice selection, quota/paid authorization, backend proxy or privacy approval. |
| Gemini | Retained and selective | Existing grounded, consent-gated request paths; no credential was used in this milestone. |
| PostgreSQL/pgvector | Retained | Existing RLS/memory design; no destructive migration. |
| Angular dashboard | Not recreated | No dashboard exists in the current tree; history shows an obsolete Angular mobile prototype was deliberately removed. |

## Feature status

| Feature | Status |
| --- | --- |
| General YOLO11 detection and new perception metadata | Implemented and tested |
| YOLO26 candidate loading and benchmark harness | Implemented and tested on one image; accuracy not tested |
| Unified queue/backpressure/profile path | Implemented and tested across existing Go/Python tests and local startup |
| Prioritized obstacle/hazard warning policy | Implemented and tested |
| Full-screen accessible Flutter camera UI | Implemented and automated-test/build validated; no current physical-device validation |
| Phone TTS provider abstraction and fallback | Implemented and tested at contract/build level |
| PaddleOCR provider | Implemented but runtime blocked by missing engine/model assets/benchmark corpus |
| Depth Anything V2 | Implemented but runtime blocked by missing local model and target-hardware validation |
| Specialized hazard and traffic-sign inference | Partially implemented; blocked by validated weights/datasets |
| Ground segmentation | Model configuration only; output integration not implemented |
| YOLOE-26 object search | Not implemented |
| sherpa-onnx wake word | Not implemented; blocked by model/native/device validation |
| whisper.cpp STT | Not implemented; blocked by model/native/device validation |
| ElevenLabs cloud voice | Not implemented beyond provider-ready mobile architecture; blocked by paid/cloud authorization and backend playback work |
| LiveKit migration | Evaluated and rejected for this milestone |
| GStreamer migration | Evaluated and rejected for this milestone |
| Angular dashboard | Not implemented because no current product/dashboard exists to preserve |

## Test results

Environment: Windows, Flutter 3.47.7, Dart 3.13.5, Python 3.12.10,
Go toolchain automatically updated to 1.27.4, CPU inference.

| Command/check | Result |
| --- | --- |
| `python -m ruff check .` | PASS |
| `python -m compileall -q .` | PASS |
| `python -m unittest discover -p "test_*.py"` | PASS, 31 tests |
| Direct EasyOCR execution on `test.jpg` | PASS; provider `easyocr`, zero text, 13,936 ms. This verifies execution, not OCR accuracy. |
| Perception engine direct inference on `test.jpg` | PASS; real chair detection and relative-only metadata |
| `benchmark_perception.py` | PASS; YOLO11n 40.4 ms median/360.8 MiB peak RSS, YOLO26n 46.8 ms/379.2 MiB, eight warm runs each; accuracy not measured |
| `pip-audit -r requirements.txt` | PASS after Pillow 13 update; no known vulnerabilities |
| `pip-audit -r requirements-ocr.txt` | PASS; no known vulnerabilities |
| `go vet ./...` | PASS |
| `go test ./...` | PASS |
| `go build ./...` | PASS |
| `govulncheck ./...` | PASS after Go 1.27.4 update; zero called vulnerabilities; 11 module findings not reached |
| `flutter analyze` | PASS |
| `flutter test` | PASS, 43 tests |
| `flutter build apk --debug` | PASS; `mobile/build/app/outputs/flutter-apk/app-debug.apk` |
| `docker compose --env-file .env.example config --quiet` | PASS |
| `test_core_fallback.ps1 -AIPort 18000 -BackendPort 18080` | PASS with real YOLO readiness, cloud disabled, database disabled, local memory and no generated credentials in logs |

Benchmark artifact identities: `yolo11n.pt` SHA-256
`0EBBC80D4A7680D14987A577CD21342B65ECFD94632BD9A8DA63AE6417644EE1` and
`yolo26n.pt` SHA-256
`9B09CC8BF347F0FC8A5F7657480587F25DB09B34BF33B0652110FB03A8AD4FEF`.
Neither checkpoint is tracked by Git.

Limitations of testing:

- Local `go test -race` could not run under the original CGO-disabled Windows
  toolchain; Linux CI still runs it.
- Docker images were not rebuilt and existing containers were not restarted or
  deleted. The user's healthy stack on 8000/8080 was deliberately untouched.
- Database RLS, iOS build, physical camera/microphone, network reconnection,
  battery, GPU, PaddleOCR, depth, cloud providers and paid services were not
  exercised in this milestone.
- The Android build warns that current `flutter_tts` and `flutter_webrtc`
  plugins still apply the Kotlin Gradle Plugin and need a future built-in-Kotlin
  compatible release. No unvalidated dependency upgrade was forced.

## Cleanup report

### Safely removed

- `ai-service/detector.py`, with the reference/test evidence stated above.

### Refactored

- Detection into a modular local perception engine.
- OCR behind selectable providers with rollback.
- Mobile speech output behind a provider interface.
- Camera UI into a camera-first accessible layout.
- Alert policy into confirmed, prioritized and interruptible warnings.
- Model/container configuration into explicit read-only artifact mounts.

### Preserved

- Pion, FFmpeg, Flutter phone STT/TTS, EasyOCR, Gemini request paths,
  PostgreSQL/pgvector, local memory fallback, Docker Compose, GitHub Actions,
  iOS/Android projects, existing tests and all private data/model artifacts.

### Requires developer decision

- Licensed datasets/checkpoints and acceptance criteria for hazard/sign models.
- Whether the single-image YOLO26 candidate should proceed to a labeled pilot.
- PaddleOCR inference engine/assets and an Arabic/English benchmark corpus.
- Depth Anything V2 Small model provisioning and device performance budget.
- Wake-word phrases/model and Arabic support expectations.
- whisper.cpp model size and on-device versus backend placement.
- ElevenLabs paid-use/privacy approval, API credential, voice IDs and language
  acceptance criteria.
- Product requirements for any caregiver/admin dashboard.
- LiveKit only if multi-party rooms, scale or reconnection evidence justifies a
  migration proof of concept.

## Manual requirements

The developer must still provide or authorize: physical Android/iOS testing,
licensed datasets and model files, cloud credentials via a secret manager,
paid API usage, provider privacy terms, production TLS/TURN/identity/signing,
deployment, and any destructive database or infrastructure migration. Do not
place any of these credentials or private datasets in Git.
