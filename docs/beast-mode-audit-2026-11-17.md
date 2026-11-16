# MMDB Vision repository audit — 2026-11-17

## Scope and evidence

This audit describes the repository at the `pre-beast-mode-upgrade` checkpoint
and the validated first upgrade milestone on `beast-mode-upgrade`. It is based
on source inspection, Git history, local test execution, Compose validation and
a small local CPU model benchmark. It does not claim current physical-device,
iOS, GPU, cloud-provider or production-deployment validation.

Baseline before changes:

- Git tree clean; `HEAD`, `pre-beast-mode-upgrade`, `codex-added` and
  `origin/beast-mode-upgrade` all pointed to `7f243da`.
- Python: Ruff passed and 27 unit tests passed.
- Flutter 3.47.7 / Dart 3.13.5: analysis passed and 37 tests passed.
- Go 1.27.3: vet, tests and build passed. The Windows environment has CGO
  disabled, so `go test -race` could not execute locally; CI retains the Linux
  race run.
- `docker compose --env-file .env.example config --quiet` passed. Images and
  services were not started because the existing project documentation warns
  that this laptop's Docker store/free-space problem needs repair first.

## Implemented architecture and data flow

```text
Flutter camera (VP8) + push-to-talk STT
                 |
                 v
Authenticated WebRTC offer and data channel
                 |
                 v
Go / Pion -> bounded RTP assembly -> FFmpeg (2 fps BGR frames)
                 |
       +---------+----------+-------------------+
       |                    |                   |
 frame selector       explicit OCR       optional scene/VLM
 bounded latest       request slot        bounded latest queue
 frame queue               |                   |
       |                    v                   v
       +----------> Python FastAPI <------------+
                    local perception
                    EasyOCR/Paddle adapter
                    selective Gemini calls
                             |
                             v
              validated versioned JSON evidence
                             |
                             v
        Flutter warnings, answers and phone TTS
```

Each authenticated Go `VisionSession` owns its latest frame, detection, scene,
OCR and memory preferences. Expensive work uses one-element queues or slots,
old pending frames are dropped, OCR temporarily wins over routine detection,
and cloud image reasoning is consent-gated and request-driven.

## Working and tested in this environment

- Flutter camera-first shell, accessible Start/Stop, Ask, Read and detailed
  controls; app lifecycle cleanup remains connected to the existing service.
- `SpeechOutputProvider` abstraction with immediate phone TTS implementation;
  cloud output can be added without exposing a provider key to Flutter.
- Pion WebRTC signaling and VP8 handling code; FFmpeg discovery and bounded
  decoder capacity.
- Frame quality/change selection, latest-frame replacement and inference
  backpressure.
- Authenticated Python service; local YOLO11n checkpoint loading with no
  implicit model download.
- Modular general/hazard/traffic-sign configuration, performance profiles,
  safe optional-model failure and authenticated timing counters.
- Spatial metadata and visual-priority heuristic. Physical distance is never
  emitted. Optional depth produces only `near`, `mid`, `far` or `unknown`.
- Temporally confirmed obstacle/hazard warnings with stale-data rejection,
  confidence thresholds, cooldowns, explicit-response deferral and uncertain
  hazard language.
- EasyOCR English/Arabic processing, image bounds, low-light enhancement,
  reading-order handling and Unicode output.
- PaddleOCR v3 output adapter for the documented PP-OCRv5 Arabic+English
  recognition model, local-only model paths and EasyOCR rollback.
- Grounded local visual answers and optional consent-gated Gemini image,
  structured scene and embedding calls.
- PostgreSQL/pgvector schema, forced row-level security, authenticated
  transaction context, local metadata-only fallback, expiry, deduplication and
  per-user deletion.
- Docker Compose dependency/health configuration and GitHub Actions for Go,
  Python, Flutter, Android, iOS, database RLS, containers and security scans.

"Tested" above means automated tests or direct local inference, not a current
phone session. Earlier documentation records a physical TECNO KF8 session on
2026-11-11, but that evidence must not be represented as validation of this
new milestone.

## Partially implemented or configured but unvalidated

| Capability | Current state | What remains |
| --- | --- | --- |
| YOLO26n | Official checkpoint is present locally; supported by installed Ultralytics and benchmark harness | Representative labeled obstacle scenes, false-negative review and device/end-to-end benchmark before default switch |
| Hazard detector | Real module and training/validation entry point | Approved licensed dataset or evaluated checkpoint for each promised class |
| Traffic signs | Real specialized-model slot | Proven checkpoint, class list, license and pedestrian-relevant evaluation |
| Ground segmentation | Separate model slot | City/region-appropriate weights and useful road/sidewalk contract; no safety inference from a mask |
| Depth Anything V2 | Local-only Transformers adapter and box association | Apache-2.0 Small weights, optional dependencies, latency test and camera-scene validation |
| PaddleOCR | Provider, result normalization and rollback implemented | Paddle inference engine, local detection/Arabic recognition assets and labeled Arabic/English benchmark images |
| Gemini | Complete guarded request paths | Valid credential, provider availability, billing/privacy approval and real calls |
| PostgreSQL mode | Schema and code paths implemented | Running database integration test on this machine; Compose CI covers RLS |
| iOS | Project, permissions and CI build workflow present | macOS/physical device camera, speech and lifecycle validation |

## Missing or blocked capabilities

- **Wake word:** sherpa-onnx supports customizable English keyword spotting,
  but no approved on-device model, tokenized English phrases, Arabic keyword
  model, Flutter/native bridge or false-trigger corpus exists here. The app
  truthfully remains push-to-talk and never performs hidden listening.
- **whisper.cpp:** no model asset, native mobile integration, audio-session
  bridge or target-device latency/battery evidence is available. The installed
  phone speech service remains the tested fallback.
- **ElevenLabs:** the mobile output interface and phone fallback now exist, but
  no credential, quota approval, voice IDs, backend streaming proxy or paid-use
  authorization exists. API keys are not accepted in Flutter; phone TTS remains
  the immediate offline warning path.
- **YOLOE-26:** no validated open-vocabulary checkpoint or user-requested-object
  contract. It is deferred and must never run continuously by default.
- **Persistent conversation history:** current bounded conversation context is
  held in the app; visual observations, not full conversations, are persisted.
- **Dashboard:** there is no Angular dashboard in the current tree. Git history
  shows the obsolete Angular *mobile prototype* was deliberately removed in
  `5b8d582`; recreating a dashboard without product requirements would violate
  the preserve-not-rebuild rule.
- **Cloud TTS and full offline STT:** blocked by credentials/models and device
  validation, respectively.
- **Physical distance and crossing safety:** intentionally not implemented.
  Monocular relative depth cannot prove meters or that a road is safe.

## Broken or misleading items found

- The standalone `ai-service/detector.py` executed inference at import/run time,
  bypassed authentication and the application pipeline, and had no repository
  references. It was removed after baseline tests; `main.py` is the real API.
- Model checkpoints are intentionally Git-ignored. Previously Docker happened
  to copy local weights when present while a clean CI checkout contained none.
  The image now excludes weights predictably and Compose mounts a configured
  read-only model directory.
- The prior server waited indefinitely for ICE gathering. The response path now
  has a 15-second timeout and honors request cancellation.
- Some historical Arabic source strings display as mojibake in parts of the
  repository. Existing tests encode that legacy state. A full Unicode repair
  needs native Arabic speech/UI regression testing and was not performed as an
  unrelated blind rewrite.
- The local FastAPI test environment emits a Starlette warning that its current
  `httpx` test client path is deprecated. Tests pass; dependency migration
  should be done as a focused compatibility change.
- `govulncheck` found GO-2026-6859 reachable through Go 1.27.3's `net/http`.
  The declared and container toolchain were raised to the fixed Go 1.27.4;
  package-level findings were not reachable from this application.
- `pip-audit` found 42 published vulnerabilities against the prior Pillow
  12.3.0 resolver result, all reporting 13.0.0 as the fix. Image input is an
  exposed trust boundary, so core, OCR and test requirements now select
  Pillow 13.x and are revalidated together.

## Duplication and cleanup assessment

- `api_app.py` and `main.py` are not duplicate applications: `api_app.py` is a
  documented Windows trust-store compatibility entry point and re-exports the
  canonical app.
- Local-file and PostgreSQL memory stores intentionally implement the same
  interface to preserve a database-free development fallback.
- EasyOCR is intentionally preserved as the verified rollback while PaddleOCR
  is evaluated.
- No database migration, model artifact, Flutter asset, legacy fallback or CI
  workflow was deleted.

## Security and privacy findings

Positive controls include JWT issuer/audience/expiry validation, UUID subjects,
separate backend-to-AI bearer authentication, request/response size bounds,
rate limiting, optional HTTPS enforcement, secret environment variables,
metadata-only default memory, forced RLS, no raw-frame retention in the active
path, and consent gates for external image/embedding calls.

Remaining production requirements:

- production identity issuance and platform-backed mobile token storage;
- TLS reverse proxy and managed TURN credentials;
- privacy review and retention terms for every cloud provider;
- structured privacy-safe telemetry and alert latency measurement;
- release signing, backups and operational monitoring;
- dependency scan review, not merely automated scan execution;
- physical-device permission, background restriction and resource-cleanup
  verification on supported Android and iOS versions.

Person blurring is required before any future image persistence. The currently
implemented observation path does not store raw images, so inventing a
"blurred" flag would provide false assurance.

## Performance observations

The only comparable local dataset is one 564×922 repository image. Eight warm
CPU runs at 640 pixels on the Windows laptop produced:

| Model | Median | Mean | Range | Peak process RSS | Last detection |
| --- | ---: | ---: | ---: | ---: | --- |
| YOLO11n | 40.4 ms | 43.6 ms | 33.5–76.2 ms | 360.8 MiB | chair, 0.896 |
| YOLO26n | 46.8 ms | 49.4 ms | 36.5–73.8 ms | 379.2 MiB | chair, 0.742 |

Cold YOLO11n construction plus first request measured 3,952 ms. The benchmark
does not measure accuracy, GPU, battery, network or end-to-end warning latency.
It is insufficient to select YOLO26n as the default. Re-run the checked-in
benchmark against a labeled multi-scene corpus on target hardware.

Likely bottlenecks are model cold start, OCR on CPU, allocating each full raw
frame after FFmpeg decode, JPEG re-encoding, optional network providers and
multiple optional models if enabled together. Current countermeasures include
2 fps decode, quality/novelty sampling, one-frame queues, inference
serialization, explicit OCR priority and three resource profiles.

## Technology decisions

- **Retain Pion/WebRTC.** The present 1:1 stream is integrated, bounded and
  tested. LiveKit is an SFU and higher-level room/agent platform built on Pion;
  it would require new token issuance, signaling, room lifecycle, Flutter SDK,
  Python participant, ports/TURN and deployment operations. Its scaling and
  reconnection benefits are real, but there is no demonstrated benefit for the
  current single-user academic topology that offsets a full migration.
- **Retain FFmpeg.** It already decodes the actual VP8 stream on Windows and in
  the backend image. GStreamer could help with complex hardware pipelines, but
  adding its runtime/plugins and a second WebRTC/media graph has no measured
  benefit here.
- **Retain YOLO11n default; evaluate YOLO26n.** Official support and local
  integration are proven; accuracy and end-to-end suitability are not.
- **Retain EasyOCR default; add PaddleOCR candidate and rollback.** The official
  Arabic PP-OCRv5 recognition model also covers English, but local assets and a
  representative benchmark are still missing.
- **Retain Flutter phone TTS and installed STT.** They are the only implemented
  immediate/fallback voice paths. Cloud voice and native offline STT remain
  optional future work.
- **Retain PostgreSQL/pgvector, Angular decision, Docker Compose and Actions.**
  PostgreSQL is active architecture; no Angular dashboard currently exists;
  Compose/Actions remain appropriate.

References used for capability decisions: [Ultralytics YOLO26](https://docs.ultralytics.com/models/yolo26),
[PaddleOCR PP-OCRv5 languages](https://www.paddleocr.ai/main/en/version3.x/algorithm/PP-OCRv5/PP-OCRv5_multi_languages.html),
[Depth Anything V2](https://github.com/DepthAnything/Depth-Anything-V2),
[sherpa-onnx keyword spotting](https://k2-fsa.github.io/sherpa/onnx/kws/index.html),
[LiveKit architecture](https://docs.livekit.io/intro/about/), and
[whisper.cpp](https://github.com/ggml-org/whisper.cpp).

## Recommended implementation order

1. Build a consented, licensed, labeled benchmark set with English/Arabic text
   and representative indoor/outdoor obstacle scenes.
2. Validate YOLO26n and PaddleOCR using repeatable accuracy and latency metrics;
   change defaults only if both reliability and runtime criteria pass.
3. Acquire/evaluate specialized hazard and traffic-sign data. Train with the
   checked-in entry point and publish class/license/evaluation manifests.
4. Validate Depth Anything V2 Small at a reduced cadence on target hardware.
5. Run the complete camera-to-spoken-warning pipeline on physical Android,
   measuring frame drops, warning latency, battery and rapid Stop/Start cleanup.
6. Integrate one offline speech technology at a time, beginning with a proven
   English wake phrase; do not claim Arabic until a tested model exists.
7. Add cloud TTS only behind backend authentication, explicit selection,
   provider privacy review and automatic phone-TTS fallback.
8. Reconsider LiveKit/GStreamer only when measured scale, reconnection or
   hardware-decode requirements exceed the retained stack.
