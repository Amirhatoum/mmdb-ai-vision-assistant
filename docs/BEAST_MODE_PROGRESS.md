# MMDB Vision completion progress

Last updated: 2026-11-18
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
- [x] Acquire the official Apache-2.0 Depth Anything V2 Small Transformers
  checkpoint, pin all four local artifacts by SHA-256, install its local
  runtime, and enable the verified directory in Compose while retaining
  graceful degradation.
- [x] Run actual Depth Anything inference on `ai-service/test.jpg`: output
  922x564 relative-depth map, 924.8 ms median over five measured CPU runs
  (907.7-955.3 ms), 734.4 MiB process RSS peak. No metric-distance claim is
  emitted.
- [x] Acquire and checksum official YOLO11n/YOLO26n checkpoints, COCO8,
  COCO128 and OpenCV's pedestrian video; extend the benchmark to labeled
  precision/recall/mAP plus sparse video-frame timing.
- [x] Validate both general detectors on 128 labeled images and a 795-frame
  video. YOLO26n is integrated/selectable but remains behind YOLO11n because
  the local gate found lower recall (0.5547 vs 0.5982), mAP50-95 (0.4870 vs
  0.5076), and higher image-loop RSS/latency despite slightly better video
  latency.
- [x] Install PaddlePaddle 3.3.1/PaddleOCR 3.7.0, acquire the official
  PP-OCRv5 mobile detector plus Arabic and English recognizers, implement
  Arabic/mixed routing with English-only refinement, and retain EasyOCR as an
  automatic failure fallback.
- [x] Validate real Paddle inference with fallback disabled on an English sign,
  English document, public Arabic-script sample, rendered Arabic sign and mixed
  Arabic/English content. The isolated authenticated FastAPI route returned the
  correct mixed result with HTTP 200 in 1,104 ms.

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
- No local sherpa-onnx keyword model or whisper.cpp model/native build is
  present.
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

1. Acquire and validate sherpa-onnx and whisper.cpp assets and integrate their
   proven paths while retaining current fallbacks.
2. Qualify only specialized hazard/sign/segmentation checkpoints whose exact
   classes, training provenance and use license are sufficient; do not turn a
   generic detector into an unsupported safety claim.
3. Re-run the clean AI image build when the PyTorch CDN is stable.
4. Keep physical-device acceptance paused until the user resumes it.

## Acquired model ledger

### General YOLO detectors and qualification corpus

- Sources: official Ultralytics release assets for YOLO11n/YOLO26n and
  COCO8/COCO128; official OpenCV 4.x sample repository for `vtest.avi`.
- License: Ultralytics code/weights are supplied under AGPL-3.0 with a
  separate enterprise option. This project must preserve the applicable AGPL
  obligations unless a different Ultralytics license is obtained. COCO sample
  annotations/images retain COCO terms. The OpenCV repository is Apache-2.0.
- `yolo11n.pt`: 5,613,764 bytes,
  `0EBBC80D4A7680D14987A577CD21342B65ECFD94632BD9A8DA63AE6417644EE1`.
- `yolo26n.pt`: 5,544,453 bytes,
  `9B09CC8BF347F0FC8A5F7657480587F25DB09B34BF33B0652110FB03A8AD4FEF`.
- `coco8.zip`:
  `54C67FE9EF88313E021EC0E92B73C200167BB0A86633E8DF8658D832CCA828C9`.
- `coco128.zip`:
  `61E5E3028863D8FFC3B81D6A514603954889F0EDD5E4B44C4CE60B2DA99AEB8E`.
- `vtest.avi`:
  `45CDDC9490BE69345CBDAB64CA583BE65987E864CA408038E648DB99E10516CF`.
- Local gate: YOLO11n remains default. YOLO26n is a real, compatible rollback
  option but did not outperform the default under the documented host gate.

### Depth Anything V2 Small

- Source: official `depth-anything/Depth-Anything-V2-Small-hf` repository on
  Hugging Face; local snapshot downloaded 2026-11-18.
- License: Apache-2.0 for the Small checkpoint, as declared by the repository
  model card.
- Local directory: `ai-service/models/depth-anything-v2-small` (Git ignored).
- `model.safetensors`: 99,173,660 bytes,
  `3152477CE0D8D6978D76B995120DE97CB5B928701FD0F817769F59E249A16B70`.
- `config.json`:
  `C56698D3643DDE1F83EA2212759E6B31A22B8F827246A36DD007EE8A22B3FF75`.
- `preprocessor_config.json`:
  `D41175C0D889477CA8FC67191E540FAEF14BAF6275157B3FDECF78469E6BBF84`.
- `README.md`:
  `319566441DAAAC0C5ED83E75A8FD19BAE0863F3275E23F147C06FE0906EDF6FB`.
- Runtime: local-only Transformers adapter on CPU. The service schedules it
  every third selected frame in balanced mode and degrades without invented
  output if loading or inference fails.

### PaddleOCR PP-OCRv5 mobile

- Source: official PaddleOCR model-ecology inference archives linked from the
  PaddleOCR 3.x documentation. PaddleOCR/PaddlePaddle are Apache-2.0 projects.
- Runtime: `paddlepaddle==3.3.1`, `paddleocr==3.7.0`, CPU with MKL-DNN disabled
  on Windows after a reproduced oneDNN executor incompatibility.
- `PP-OCRv5_mobile_det_infer.tar`: 4,935,680 bytes,
  `50446E5D01AC2A73D5319C89513281F6578414C888C602F9AF13F93FEEFFFC58`.
- `arabic_PP-OCRv5_mobile_rec_infer.tar`: 8,151,040 bytes,
  `A25C1F96CD0CDA485B942851B5AFB4A95BC4041A56C295BB4439190D53EE0A14`.
- `en_PP-OCRv5_mobile_rec_infer.tar`: 8,007,680 bytes,
  `E595B4CF2FFAD19FBB5A61BA345D63939577A3AB8717B6E5995642590C9101B4`.
- Local results: exact English sign/document text; exact rendered mixed
  Arabic/English line; real Arabic-script recognition; rendered multi-word
  Arabic sign mostly correct but fragmented with one extra character. Warm
  median latency was 924 ms Arabic, 960-1,151 ms mixed and 2,203 ms English;
  peak process RSS was 580.3 MiB.
- Deployment: PaddleOCR is the Compose/example default. EasyOCR remains
  installed, locally provisioned and enabled as the failure rollback.
