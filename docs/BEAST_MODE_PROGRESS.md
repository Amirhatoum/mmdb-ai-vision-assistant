# MMDB Vision completion progress

Last updated: 2026-11-17
Branch: `beast-mode-upgrade`

This file is the continuity ledger for the full-product implementation. A
feature is recorded as complete only after its real integration path and
appropriate tests pass. External prerequisites are recorded explicitly rather
than represented by mocks or configuration alone.

## Validated starting point

- Commit `d1d902c`: modular local perception, conservative relative proximity,
  prioritized alerts, camera-first Flutter UI, OCR provider boundary and TTS
  provider boundary.
- Commit `e1fafeb`: strict repository audit, operations documentation and
  validation evidence.
- Baseline at this continuation: Python 31 tests, Go vet/test/build, Flutter
  analyze/43 tests/debug APK, Compose configuration and isolated core fallback
  passed.
- The existing Docker stack on ports 8000/8080 is protected and must remain
  available until an isolated replacement is validated.

## Confirmed existing functionality

- Authenticated Pion WebRTC video/data-channel session from Flutter through Go.
- FFmpeg VP8 frame decode, bounded frame selection and authenticated Python AI
  calls.
- Silent-by-default scene observation with question-triggered answers and
  temporally confirmed priority warnings.
- Metadata-first visual memory with local fallback or PostgreSQL/pgvector,
  consent-gated embeddings, retention and RLS schema.
- EasyOCR rollback, optional PaddleOCR adapter, optional depth adapter and
  YOLO11 rollback.

## Validated in this continuation

- [x] Add authenticated REST contracts for dashboard health, detections,
  memories, semantic search, conversations, exports, settings and consented
  live-session state.
- [x] Extend PostgreSQL/RLS persistence for conversations
  history without altering existing records destructively.
- [x] Implement fail-closed YuNet/person privacy processing before any image-backed
  memory can be persisted or exported.
- [x] Build the React + Vite + TypeScript dashboard against the real Go APIs,
  including tests, container build and CI.
- [x] Complete foreground hands-free start/stop orchestration and establish the
  strongest locally verifiable wake/STT integration available without
  unsupported background claims.
- [x] Implement the ElevenLabs backend proxy and mobile audio path without
  making paid calls; preserve immediate Flutter TTS for hazards and fallback.
- [x] Persist only privacy-processed JPEGs, enforce authenticated owner access,
  and remove protected media with deletion, expiry, and retention eviction.
- [x] Validate additive PostgreSQL/pgvector schema and RLS tests against an
  isolated real database.
- [x] Exercise protected JPEG save/read/delete, metadata-only records,
  768-dimensional semantic retrieval and conversation owner isolation through
  the real PostgreSQL/pgvector implementation.
- [x] Start the complete updated service graph on isolated ports and verify
  authenticated dashboard APIs, service health, real general detection and
  in-memory privacy-redaction responses without disturbing the default stack.
- [x] Tear down only the named isolated acceptance containers, network and
  test volumes after validation; confirm the original stack remains healthy.

## Active implementation work

- [ ] Integrate and benchmark available licensed perception assets; keep
  unsupported classes disabled and clearly reported.
- [ ] Complete physical-device voice, camera, OCR, audio-focus, interruption
  and failure-recovery acceptance when Android/iOS hardware is available.

## Current external blockers

- No ElevenLabs credential, voice IDs, privacy approval or authorization to
  spend API credits.
- No approved labeled hazard/traffic-sign/segmentation dataset or validated
  specialized checkpoint is currently present.
- No local Paddle inference engine/model directories, Depth Anything V2 model,
  sherpa-onnx keyword model or whisper.cpp model/native build is present.
- No physical Android/iOS device is connected in the current environment.
- Production TLS/TURN, signing, deployment identity and secret-manager values
  are not available.
- The current Flutter release still builds, but reports that the existing
  `flutter_tts` and `flutter_webrtc` plugins must eventually migrate away from
  applying the Kotlin Gradle Plugin before a future Flutter release enforces
  built-in Kotlin.
- A clean AI container rebuild is currently blocked by the external PyTorch
  CDN timing out after 25 minutes at 72.4/209.5 MB. The current source was
  validated in an isolated image layered on the previously clean, healthy AI
  dependency image; this does not replace the missing clean-rebuild evidence.
- The 2026-11-17 npm registry now reports the high-severity picomatch ReDoS
  advisory in current Vite/Vitest build-only dependencies; picomatch 4.0.7 is
  the latest release and is still in the affected range. Production dashboard
  dependencies audit clean, and the final Nginx image contains no Node tooling.

## Exact next actions

1. Re-run the clean AI image build when the PyTorch CDN is stable.
2. Run physical-device acceptance and licensed-model qualification after the
   listed hardware, assets and credentials are supplied.
