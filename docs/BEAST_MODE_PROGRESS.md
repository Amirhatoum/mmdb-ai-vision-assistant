# MMDB Vision completion progress

Last updated: 2026-11-25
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
- [x] Acquire and pin the official Apache-2.0 sherpa-onnx English GigaSpeech
  keyword model, package only its INT8 runtime files, and integrate real
  foreground `Start Assistant` activation in Flutter with the installed phone
  recognizer retained as the automatic fallback.
- [x] Validate sherpa-onnx against locally rendered labeled speech: 5/5 Start,
  5/5 Stop and 0/5 false triggers for the negative phrase. Median CPU inference
  was 23.37 ms, 21.21 ms and 46.34 ms respectively; model load was 849.7 ms and
  process RSS was 83.39 MiB.
- [x] Acquire the official whisper.cpp v1.9.5 Windows/Linux runtimes and
  multilingual Base model, implement bounded authenticated FastAPI/Go/mobile
  transcription, local endpointing and guaranteed temporary-audio cleanup, and
  retain Android speech recognition as the availability/quality fallback.
- [x] Validate whisper.cpp through its real CLI and authenticated HTTP route.
  Base produced exact JFK English (WER 0.0; median 1,380.2 ms, RTF 0.1255) and
  improved the labeled FLEURS Arabic sample over Tiny (WER 0.5333 vs 0.7333;
  median 1,725.02 ms, RTF 0.2114). The imperfect Arabic result is explicitly
  why the phone-recognizer fallback remains.
- [x] Restrict sherpa's Android native dependency graph to the supported
  official arm64 plugin, install Android SDK Platform 34 and build a real debug
  APK from the final client source. The current 179,108,222-byte artifact has
  SHA-256
  `2E43308FD5577E961C82E42397B3283E6126D79E2C06C9AC0CB0557334391B48`,
  application ID `com.mmdbvision.mobile`, minimum SDK 24 and target SDK 36.
  APK inspection confirms the KWS model assets and sherpa/ONNX Runtime JNI
  libraries are present; physical microphone acceptance remains paused.
- [x] Acquire and checksum YOLOE-26n plus its MobileCLIP2-B encoder, inject the
  explicit local encoder without runtime downloads, and connect strict
  English/controlled-Arabic `find` requests through Go to the authenticated
  Python route. A real request found the test chair at 0.852 confidence;
  first-load request was 6,244 ms and warm median was 47.6 ms.
- [x] Acquire, compare and integrate one-class pothole specialists. The selected
  AGPL-3.0 YOLO11n checkpoint beat the larger candidate on the same ten-image
  cross-dataset sample: 0.7333 precision, 0.4783 recall, 0.5789 F1 and 72.5 ms
  warm median at the production threshold. It remains an advisory signal, not
  a path-safety claim.
- [x] Acquire and integrate the CC-BY-4.0 63-class StreetSignSense YOLO12n
  checkpoint. It correctly detected pinned held-out roadwork and crossing
  scenes, while an out-of-domain roadwork photo exposed a speed-sign
  misclassification that is now documented as a material limitation.
- [x] Acquire and integrate the official YOLO26n Cityscapes semantic checkpoint
  for road/sidewalk coverage. Real CPU inference produced the full 922x564 map
  at 61.6 ms warm median; the API marks semantic confidence unavailable and
  never equates coverage with a clear route.
- [x] Exercise all four continuous perception modules together. On a held-out
  pothole scene, balanced mode returned two pothole observations, road/sidewalk
  semantics and explicit readiness for general, hazard, sign and segmentation
  modules in 543 ms on the scheduled third frame.
- [x] Complete a clean AI-service image build with the full pinned dependency
  graph. Isolated startup exposed and then fixed the missing GL/GLib runtime
  required by PaddleOCR's OpenCV contrib wheel. The final
  `mmdb-vision-ai-service:beast-20261119` image is 4,700,817,499 bytes with ID
  `sha256:70550b8706e994348ba15c9914d57b459886c93d0e0ff5b9f7c6da6561f0de17`;
  `pip check` and direct OpenCV/PaddleOCR/Torch/Ultralytics imports pass.
- [x] Validate the clean image itself on isolated port 18001 with every model
  mounted read-only. Health reported PaddleOCR, whisper.cpp, general detection
  and object search ready/configured; authenticated YOLOE returned the chair at
  0.852; the pothole scene returned 0.865/0.744 hazards; the scheduled third
  frame exercised road/sidewalk semantics and relative depth. Missing auth
  returned 401 and the abstract query `safe path` returned 400.
- [x] Re-run the complete computer-side regression gates after the final image
  fix: Python 46 tests, Ruff, Go tests/vet, Compose rendering, Flutter analysis
  and all 50 Flutter tests pass. The protected Compose containers and named
  PostgreSQL volume were not recreated; their original container identities
  returned healthy after Docker Desktop recovered from host disk exhaustion.
- [x] Add bounded backend database startup recovery after a real cold-start
  race left PostgreSQL healthy but the backend permanently degraded. The
  backend now performs up to eight cancellation-aware, five-second connection
  attempts across a bounded 45-second startup window before selecting its
  local fallback. Focused retry/failure/cancellation tests and the full Go
  test/vet/build gate pass.
- [x] Connect validated traffic-sign detections to conservative mobile speech.
  Roadwork, pedestrian/children crossing, poor-surface, stop and yield signs
  require confidence >=0.85 plus two distinct frames, use a 45-second cooldown
  and explicitly uncertain English/Arabic wording. Low-confidence and
  unsupported signs remain silent; Flutter analysis and all 53 tests pass.
- [x] Make dashboard system health aggregate AI, memory, conversation and
  configured-database availability so the operations console cannot report an
  overall `ok` while a core service is unavailable. Focused table tests and the
  complete Go regression gate pass.
- [x] Add bounded active-session WebRTC recovery in Flutter. A transient
  disconnect now stops alerts and stale camera actions, retries after 1, 2, 4
  and 8 seconds, restores memory/live-view configuration, and releases the
  camera with an explicit failure after exhaustion. Generation checks cancel
  stale ICE/HTTP continuations so Stop Assistant remains authoritative and an
  older attempt cannot close a newer connection. Flutter analysis and all 56
  tests pass.
- [x] Surface privacy-safe perception operations telemetry. The authenticated
  dashboard now shows validated in-process AI request/failure and
  last/average/maximum latency counters, while each owner-scoped live session
  reports AI and capture-to-result timing. No frame, labels, questions or user
  identifiers are added to the metrics path. Focused Go tests, the full Go
  test/vet/build gate, all four dashboard tests and the production Vite build
  pass.
- [x] Fail closed on spoken specialist hazard classes. The validated pothole
  checkpoint can produce confirmed, explicitly uncertain English/Arabic
  warnings, while unsupported upstream labels such as stairs remain silent
  even if misconfigured as `kind: hazard`. An initial signaling failure now
  also rearms foreground Start Assistant listening instead of stranding the
  hands-free state. Flutter analysis, all 58 tests and the arm64 APK build pass.
- [x] Make operational latency telemetry resistant to outliers and empty-state
  lies. The AI service keeps only the latest 128 integer durations and reports
  nearest-rank p95 without frame/user content; Go validates the new counters;
  the dashboard labels owner-scoped observations `fresh`, `stale`,
  `clock-skew` or `waiting`. Unknown session timestamps are now omitted from
  JSON instead of appearing as year 1. Python 47 tests, Go tests/vet/build,
  dashboard 5 tests and the production build pass. Ruff is not installed in
  the currently retained slim AI image or host environment; Python execution
  and the complete unit suite remain green.
- [x] Expose detailed AI capability readiness in the authenticated operations
  console. An allowlisted, length-bounded parser shows the general detector,
  validated specialists, segmentation, relative depth, OCR, speech, object
  search, questions and embeddings without rendering arbitrary health JSON or
  provider error text. Responsive layout, malformed-payload tests and the
  production build pass; the dashboard suite is now 7 tests.
- [x] Harden Android development credential handling and transport defaults.
  App backup and device-to-device restore are disabled in every variant;
  release explicitly rejects cleartext traffic while a scoped debug-manifest
  override retains the ADB-reversed local HTTP workflow. Both merged manifests
  were inspected after successful Gradle processing. Flutter analysis and all
  58 tests pass; that arm64 debug APK was 179,081,542 bytes with SHA-256
  `026FBD1437D7F07910956127E9CD1384B295A29AACE94229231186E2CDDC5195`.
- [x] Restore a coherent native one-command development runtime. The launcher
  now pins and later restores every local AI endpoint, including object search,
  speech, privacy, health and metrics, so inherited shell variables cannot
  split a session across services. Windows `truststore` is declared as the
  direct dependency used by the canonical FastAPI entry point, first-run host
  setup is documented, and fallback-audit failures preserve bounded log tails.
  A clean host environment passes `pip check`, Ruff, all 47 Python tests and
  an isolated AI/Go audit with deliberately poisoned inherited endpoints. The
  supported launcher passes Python, Go, Flutter and FFmpeg preflight and stops
  truthfully at the currently disconnected physical Android device.
- [x] Add an authenticated mobile compatibility preflight before camera access.
  The rate-limited, non-cacheable Go endpoint reports exact signaling and data
  channel protocol versions; Flutter validates a bounded response within five
  seconds and maps unreachable, rejected, stale or incompatible backends to
  actionable errors before constructing WebRTC or opening the camera. Go
  test/vet/build, Flutter analysis, all 63 Flutter tests, the isolated real
  authenticated route audit and the arm64 APK build pass. That artifact was
  179,085,288 bytes with SHA-256
  `E42EE699D1E051D5EB70D9FE6B9831054BF84445616F6EABA977A555E223CF43`.
- [x] Make startup failures usable without relying on vision or raw diagnostics.
  Authentication, backend reachability/version, timeout, camera-permission and
  unknown failures map to bounded English/Arabic display and speech guidance;
  raw HTTP bodies, platform paths and exception text are never announced.
  Speech mute remains authoritative and foreground Start Assistant listening
  rearms only after the local failure announcement completes. Flutter analysis,
  all 69 tests and the arm64 APK build pass. That 179,089,226-byte
  artifact has SHA-256
  `A02F9B5502D7D2C3513A823498D535A02D1BE88E6F474E50630C80AA3B7D5562`.
- [x] Announce the final outcome of bounded live-session recovery. English and
  Arabic users hear one mute-respecting restored message, or a clear exhausted
  message that says the camera is off before Start Assistant listening rearms.
  Status speech is coordinated as an explicit response, so routine perception
  alerts wait and only fresh queued evidence resumes afterward. Flutter
  analysis, all 71 tests and the arm64 APK build pass. That
  179,090,869-byte artifact has SHA-256
  `0412AC9662F10FFD518AF88904BD8D348D1E63249913026A25D016F9BF5263DC`.
- [x] Make Stop Assistant cleanup best-effort and privacy-preserving. Speech
  input/output, data channel, peer connection, every camera track, media stream
  and final peer disposal are all attempted even when an earlier step fails;
  the first error is rethrown only after all attempts. A residual failure
  disables restart and hands-free rearming, hides raw exception details, and
  gives bounded English/Arabic guidance to close the app if a privacy indicator
  remains active. Flutter analysis, all 76 tests and the arm64 APK build pass.
  That 179,093,995-byte artifact has SHA-256
  `C03EBC1ED67304DAB833A3638208E2D62D173F38741FDEE433A358EF113072FC`.
- [x] Fail the Android development runner early on backend/JWT version skew.
  The short-lived token now exercises the real authenticated mobile preflight
  before Flutter builds or ADB installs the large APK; rejected credentials or
  mismatched protocol versions return bounded operator guidance without
  launching the phone app or exposing the token. Best-effort ADB cleanup no
  longer masks the primary error when a device disconnects. PowerShell parsing,
  a negative unreachable-backend/no-device runner test and the isolated real
  AI/Go/JWT/preflight audit pass.
- [x] Add explicit host-only launcher validation for hardware-independent
  readiness. `-ValidateOnly -HostOnly` now verifies the real Python AI imports,
  Go, Flutter, FFmpeg, ADB tooling, disk threshold, local YOLO checkpoint and
  English/Arabic OCR assets without requiring a connected phone. The flag is
  rejected outside validation so it cannot bypass physical-device safeguards.
  PowerShell parsing, the full host validation and the negative real-launch
  guard test pass.
- [x] Bound speech-recognition failures at the mobile trust boundary. Raw
  engine/plugin strings, platform paths and vendor details are neither shown
  nor spoken; English/Arabic guidance distinguishes microphone permission,
  missing language support, transient retryable conditions and unavailable
  input. Permission, locale and unknown failures no longer create hands-free
  listening loops, while transient no-match/timeout/network/busy failures may
  retry. Flutter analysis, all 81 tests and the arm64 APK build pass. That
  179,093,032-byte artifact has SHA-256
  `FC8E3A3FBA112DD56D939CB7BBB62F83489CDE4FE0EF9478DD2C05377A9C1692`.
- [x] Bound every remaining user-facing mobile operation failure. Location,
  visual analysis, memory search/settings/deletion, dashboard live view, OCR
  and speech playback now map raw backend/provider/plugin failures to
  actionable English/Arabic guidance. The WebRTC boundary caps OCR error IDs
  and messages, substitutes a controlled response for oversized messages,
  omits upstream signaling bodies from exceptions and does not echo malformed
  data-channel payloads to logs. Flutter analysis, all 88 tests and the arm64
  APK build pass. That 179,101,424-byte artifact has SHA-256
  `9264ED741C679490EF0B0D8CDC014FD8E6A09EC3746508316CA8501583A1901D`.
- [x] Restore hands-free operation after every Read Text failure path. OCR
  request rejection and timeout now release the explicit-response state and
  rearm enabled foreground listening just like successful and server-error
  outcomes; a turn invalidated during setup cannot strand routine alerts.
  Camera-renderer initialization also uses bounded English/Arabic recovery
  guidance, while TTS inventory, engine, voice-guidance and status logs no
  longer echo raw plugin errors. Flutter analysis, all 89 tests and the arm64
  APK build pass. That 179,101,534-byte artifact has SHA-256
  `171BA111EEA42F9E84B81ECA976ABAF0772EA115C2792B0777D72A9C2DD91BFA`.
- [x] Complete the voice-turn lifecycle audit with generation-scoped explicit
  response leases. A stale completion cannot release alert suppression owned
  by a newer question or session. Completed answers and retryable failures
  return to idle listening; terminal permission/language failures do not loop;
  cancellation, Stop Speaking and interrupted setup recover even when platform
  stop calls fail; disabling hands-free or muting remains stopped. App
  backgrounding invalidates the active turn, stops foreground listeners and
  stops an active assistant so camera/WebRTC cleanup runs. Speech-control
  failure fails closed to muted with bounded English/Arabic guidance. Flutter
  analysis, all 98 tests and the arm64 APK build pass. The current
  179,108,222-byte artifact has SHA-256
  `2E43308FD5577E961C82E42397B3283E6126D79E2C06C9AC0CB0557334391B48`.
- [x] Re-run the complete hardware-independent gate after the voice lifecycle
  audit. Flutter analysis, all 98 mobile tests and the arm64 APK build pass;
  Go test/vet/build pass; Ruff, Python bytecode compilation, dependency checks
  and all 47 Python `unittest` cases pass; all 7 dashboard tests, TypeScript
  checking, the production Vite build and production-dependency audit pass.
  Base and isolated Compose rendering, host-only readiness, the isolated
  AI/Go fallback and authenticated mobile preflight also pass. The Windows Go
  installation has CGO disabled, so `go test -race ./...` remains an explicit
  host-toolchain limitation rather than a claimed pass; Linux CI retains the
  race gate.
- [x] Repair and validate the retained PostgreSQL schema without recreating the
  protected stack. The additive schema migration ran atomically, the complete
  RLS script passed and rolled its test transaction back, and an isolated real
  pgvector integration passed protected media save/read/delete, semantic
  retrieval, owner isolation and conversation persistence. The current Go
  source then served authenticated dashboard session, system and conversation
  APIs on a temporary loopback port against that database: status was `ok`,
  database `ready`, memory `postgres-vector` and conversations `postgres`.
  The temporary process and forwarding container were removed; the three
  original Compose containers remain healthy and were not recreated.
- [x] Complete the computer-side Arabic voice milestone without pretending the
  English sherpa checkpoint supports Arabic. English foreground activation
  keeps the measured local KWS path; Arabic and automatic bilingual activation
  now use bounded authenticated Whisper first and the installed phone
  recognizer as fallback. MSA/Lebanese start, stop, interruption, OCR, location
  and memory phrases are diacritic-tolerant. Automatic mode carries the latest
  question language through Go, optional Gemini, local fallback and TTS; an
  Arabic cloud request whose answer lacks Arabic script is rejected. Phone TTS
  prefers `ar-LB`, then other Arabic locales, and never silently chooses an
  English voice for Arabic text.
- [x] Add generation-safe requested-answer barge-in with concurrent echo-
  canceled capture, sound-tag/no-speech rejection, answer-echo suppression and
  stale-output cancellation. English/Arabic Stop Speaking and Stop Assistant
  plus reliably question-like replacement turns are accepted. Proactive
  hazard warnings remain non-interruptible. Environmental annotations such as
  `[footsteps]`, music, silence and noise no longer reach the question pipeline.
  Physical acoustic echo, audio-focus and interruption latency remain an
  explicit TECNO acceptance item.
- [x] Qualify and pin official multilingual Whisper Small Q8_0 as the new local
  default while retaining Base as rollback. On the same licensed 12.66-second
  Google FLEURS `ar_eg` recording over three CPU runs, Base produced WER 0.7143,
  2,078.45 ms median and 302.25 MiB peak RSS; Small Q8_0 produced WER 0.2143,
  4,450.58 ms median, RTF 0.3515 and 550.5 MiB peak RSS. Small Q8_0 is
  264,464,607 bytes with SHA-256
  `49C8FB02B65E6049D5FA6C04F81F53B867B5EC9540406812C643F177317F779F`.
  This is one real recorded sample, not a dialect-wide accuracy claim.
- [x] Pass the Priority 1 regression gate: Flutter analysis and all 108 tests;
  complete Go test/vet/build; Ruff, all 48 Python tests, bytecode compilation
  and dependency checks; Compose rendering and host-only readiness. The arm64
  debug APK is 179,122,320 bytes with SHA-256
  `9D39A9D1515E52BA0CEAFDB06BBC6A9928AE027EBFDD4525FBEDA10A8C3B9463`.
  The exact pre-existing AI/backend container IDs were restarted after they
  were found already stopped, and joined the unchanged PostgreSQL container as
  healthy; no image, container, network or volume was recreated.
- [x] Complete the first Priority 2 mobile accessibility slice without
  replacing the working full-screen camera. A persistent three-destination
  shell now exposes Assistant, My Memories and Settings while keeping the
  assistant state alive. The camera surface retains the large Start/Stop,
  Ask, Read and concise answer controls; detailed current results remain in a
  modal instead of permanent camera clutter. Settings are grouped as Voice &
  Languages, Memory & Storage, Privacy, Location, Dashboard Sharing,
  Accessibility and Advanced Diagnostics. Screen-reader live regions,
  explicit memory descriptions, ordered focus traversal, large touch targets
  and system text scaling are preserved. Widget tests navigate every group and
  exercise the primary UI at 200% text; Flutter analysis and all 110 mobile
  tests pass.
- [x] Make ordinary local object answers concise. A question such as “What's
  in front of me?” now receives the grounded object/direction summary without
  an unrelated paragraph about color, distance, relationships and path
  safety. Safety-specific questions retain their conservative warning path.
  Focused assertions and the complete Go test/vet/build gate pass.

- [x] Complete the Priority 3 local semantic-memory provider without a paid
  dependency. The MIT-licensed `intfloat/multilingual-e5-small` revision
  `fd1525a9fd15316a2d503bf26ab031a61d056e98` is acquired only by a pinned,
  hash-verifying script and loaded with runtime downloads disabled. Official
  `query:`/`passage:` prefixes and mean pooling are used. Normalized native
  384-dimensional vectors are zero-padded to the retained PostgreSQL
  `vector(768)` column, preserving cosine similarity while keeping local and
  Gemini model identifiers incompatible. FastAPI warms the local model during
  startup so its measured 29.8-second first CPU kernel initialization cannot
  consume the first user's request timeout; warm requests complete normally.
- [x] Add explicit grounded memory creation and safe bilingual deletion.
  "Remember this" / "Save this observation" and Arabic/Lebanese equivalents
  capture fresh detections, OCR and scene evidence, then apply the configured
  embedding and protected-media policies. "Forget this memory" requires a
  second English or Arabic spoken confirmation within one minute; cancel and
  expired-confirmation paths preserve the record. Owner-scoped deletion also
  removes associated protected media through the existing store boundary.
- [x] Prove real multilingual semantics through the complete service path. An
  authenticated FastAPI endpoint generated an English document vector and an
  Arabic query vector from the pinned local model; Go persisted the observation
  in a fresh PostgreSQL 17 + pgvector 0.8.7 schema and pgvector returned it in
  `semantic` mode at cosine score 0.7724. The same integration passed durable
  list/read, protected-image bytes, conversation persistence, deletion and RLS
  owner isolation. The temporary database and API process were removed after
  the run; protected container IDs `70c401efc87d`, `616b3dfa4b50` and
  `44e9cc6e9bd5` were not recreated and remain healthy.
- [x] Pass the Priority 3 full regression gate: Flutter analysis, all 113 tests
  and an arm64 debug APK; Go tests/vet/build; all 51 Python tests, Ruff,
  bytecode compilation and dependency checks; dashboard TypeScript checking,
  all 7 tests, production build and production-dependency audit; Compose
  rendering; and the isolated local fallback/preflight audit. The current APK
  is 179,144,722 bytes with SHA-256
  `60D4134E1CC75E63C5171829151B571F300ACF39B72E14DFA71A99E162ADDB41`.
- [x] Complete the Priority 4 real-image privacy qualification against the
  production YuNet + YOLO processor. Five hash-pinned COCO128/chair cases cover
  one visible face/person, five angled faces with four people, one partly
  obscured edge face, four people with no YuNet-detectable face, and no person
  or face. Every detected region changed materially after anonymization
  (minimum mean absolute region delta 23.83 to 37.19); the no-person image was
  byte-identical to its quality-matched JPEG baseline. Warm end-to-end processor
  times for these cases were 63.8-110.4 ms. An injected person-model failure
  raised a privacy error and produced no output image.
- [x] Inspect the bytes actually persisted, not only processor previews. An
  authenticated FastAPI privacy service processed all five representative
  images; Go saved each returned JPEG through the real PostgreSQL/pgvector and
  protected-file path, read back byte-identical privacy output, decoded it as
  JPEG, then deleted both the owner-scoped record and file. A separate failure
  test proves privacy-service HTTP 503 stores metadata only with no bytes,
  media key, redaction version or timestamp. The fresh isolated database and
  API process were removed; the protected Compose containers were untouched.
- [x] Repair the native protected-snapshot switch cause. The supported launcher
  now checksum-validates and explicitly configures the YuNet path, hash and
  `MMDB_MEMORY_MEDIA_ENABLED=true`; it previously left the backend flag unset,
  so the server correctly rejected every phone opt-in. Mobile now surfaces
  effective server availability, resets a failed opt-in, distinguishes
  metadata-only saves from protected-image saves, and announces when privacy
  processing failed closed. The pinned YuNet acquisition script refuses
  unexpected existing bytes and performs no implicit runtime download.
- [x] Pass the Priority 4 regression gate: Flutter analysis, all 113 tests and
  an arm64 APK; Go tests/vet/build; all 51 Python tests, Ruff, bytecode
  compilation, dependency checks and the five-case real privacy qualification;
  dashboard TypeScript checking, all 7 tests and production build; Compose
  rendering; and host-only launcher validation including the exact YuNet hash.
  The current APK is 179,146,341 bytes with SHA-256
  `A460C88E4294F6835CECF6C7D89D187DAF7EEC479404F0918D3C7F93C171A127`.
- [x] Complete Priority 5 one-shot location-tagged memories without background
  tracking. “Save location with memories” is off by default and verifies the
  native permission/service when enabled. Each explicit voice or screen save
  requests a new device fix; both Flutter and Go reject coordinates older than
  30 seconds, future-skewed, out of range or invalid. Records now distinguish
  `not_requested`, `unavailable`, `available` and `deleted`, retain the camera
  capture time separately from location acquisition time, and preserve any
  older unverified coordinates without falsely presenting them as current.
- [x] Add truthful location-aware recall and owner-controlled privacy actions.
  English and Arabic “where” questions return only the matching memory's saved
  coordinates and optional accuracy, or state clearly that no location was
  saved. Mobile and dashboard surfaces show the owner-authorized point and can
  delete location without deleting the observation; full deletion still
  removes the memory, location and protected image together. All dashboard and
  data-channel operations remain behind JWT identity and the existing store/RLS
  boundary.
- [x] Prove Priority 5 persistence through a fresh PostgreSQL 17 + pgvector
  0.8.7 database using `mmdb_app`. The additive migration passed twice, then
  the real Go integration saved/read location and protected media, generated a
  location-aware answer, rejected another owner's location deletion, removed
  only the owner's coordinates while retaining the observation/image, and
  finally deleted the full record. The isolated database, network, volume and
  TCP bridge were removed; protected containers `70c401efc87d`, `616b3dfa4b50`
  and `44e9cc6e9bd5` remained healthy and were not recreated.
- [x] Pass the Priority 5 full regression gate: Flutter analysis, all 114
  mobile tests and a real arm64 debug APK; Go tests/vet/build; all 51 Python
  tests, Ruff, source bytecode compilation and dependency checks; dashboard
  TypeScript checking, all 8 tests, production build and production-dependency
  audit; Compose rendering, host-only launcher validation and the isolated
  authenticated fallback/preflight audit on alternate ports. The APK is
  154,896,421 bytes with SHA-256
  `43A31E3C0EE77C1C6E3FB632F2CF76A588268707F95EBB61C9DD1550976BBED9`.
  Physical phone permission/GPS behavior remains an explicit acceptance item,
  not a computer-side claim.
- [x] Complete Priority 6 shared protected-image galleries. My Memories now
  loads persistent owner records without requiring an active WebRTC session,
  runs backend semantic/text search, renders protected thumbnails, opens the
  full image on demand, speaks accessible descriptions, and exposes capture,
  expiry, privacy, label, OCR and optional-location details. Confirmed actions
  delete only the image, only the location, or the complete memory. English and
  Arabic voice commands open the gallery or search for a saved picture.
- [x] Upgrade the React gallery with real grid/list layouts, image/location
  filters, larger viewing, authorized blob download, retention/privacy/location
  metadata and the same independent deletion controls. A bounded authenticated
  thumbnail variant is
  derived only from the already protected JPEG; no original frame is exposed.
  Local store/API tests and a fresh PostgreSQL 17 + pgvector 0.8.7 integration
  prove image-only deletion retains the observation, removes protected bytes
  and enforces owner isolation. The temporary database container was removed;
  protected container IDs remained healthy and unchanged.
- [x] Pass the Priority 6 full regression gate: Flutter analysis, all 122
  mobile tests and a real arm64 debug APK; Go tests/vet/build; all 51 Python
  tests, Ruff, source bytecode compilation and dependency checks; dashboard
  TypeScript checking, all 9 tests, production build and zero production npm
  vulnerabilities; Compose rendering, host-only readiness, and the isolated
  authenticated fallback/preflight audit. The APK is 154,920,097 bytes with
  SHA-256
  `B61E595DB854941D1F1598477330CE2DE30F2BCB1BEA1B56AF52DD26431D64D2`.
  Physical TalkBack, image-viewer and cross-interface phone acceptance remain
  open and are not inferred from host evidence.
- [x] Replace normal local dashboard JWT pasting with an explicit,
  loopback-only browser session. The backend issues a bounded HttpOnly
  `SameSite=Strict` cookie only when development mode and a valid development
  UUID are both configured; production defaults to 404. Cookie-authenticated
  mutations require exact same-origin proof, logout clears the cookie, bearer
  JWT validation remains as an Advanced workflow, and Nginx preserves the
  external host for origin enforcement. A real alternate-port HTTP process
  proved issue/restore/mutate/logout behavior, rejected a foreign origin and
  rejected mutation without `Origin`. Go tests/vet and dashboard TypeScript,
  all 11 tests and production build pass. This closes the Priority 7
  authentication subtask, not the complete dashboard-management priority.
- [x] Complete the unblocked Priority 7 companion-management surface. The
  live-session view now reports the phone's actual observation-memory,
  semantic-memory, protected-snapshot and location-tagging choices while
  keeping consent authority on the phone. Settings adds confirmed owner-wide
  memory deletion (including protected images and locations) alongside
  conversation deletion and export. Existing overview, health, live consent,
  detection diagnostics, semantic gallery/search, retention metadata and
  per-record image/location/memory controls remain connected to real APIs. Go
  tests and dashboard TypeScript/all 13 tests pass. A managed production
  identity issuer remains an external deployment prerequisite; the restricted
  loopback workflow is the completed local personal-console path.
- [x] Complete Priority 8 mobile preference persistence and disconnected
  control wiring. Observation metadata, semantic embeddings (including the
  separately configured cloud provider), privacy-protected snapshots and
  dashboard live sharing can now be intentionally selected before a WebRTC
  session. Choices are stored locally, applied after the authenticated data
  channel opens, reconciled with effective server capability, and reapplied on
  bounded reconnects. Fresh installs fail closed: observation memory,
  embeddings, protected media, location tagging, cloud images and dashboard
  sharing are all off until selected. A failed local write is visible in
  Settings, missing server capability has an actionable status, and an
  unconfirmed live-sharing revocation closes the camera session instead of
  claiming success. Flutter analysis, all 128 tests and an arm64 debug APK
  pass. The 157,536,816-byte artifact has SHA-256
  `5FF13E5CDF3785FB92EFDAA53FAA2374FACC88DDD7C48F5E115C6EE7D51F339B`.
  Physical switch/reconnect acceptance remains open rather than inferred from
  host evidence.
- [x] Implement the Priority 9 official `mmdb.ps1` entry point with
  `start`, `stop`, `restart`, `status`, `logs` and `test`. Host services no
  longer require an Android device; one unambiguous physical device enters the
  existing app-private credential/install/renewal flow, while `-NoPhone` and
  `-DeviceId` make selection explicit. Startup uses the fixed `mmdb-vision`
  Compose project and `--no-recreate`; stop preserves images and every named
  volume. Missing `.env` setup generates Git-ignored random local secrets, and
  lifecycle changes support `-WhatIf`. A controlled `-RecreateApplication`
  path rebuilds only backend/dashboard while retaining the AI/database
  containers and volumes.
- [x] Validate the unified command surface without replacing the protected
  stack. Parser, status, filtered logs and all lifecycle `-WhatIf` routes pass.
  A real host-only start built and created the previously missing healthy
  dashboard container, then the compatibility probe truthfully rejected the
  preserved stale backend's HTTP 404 instead of declaring the application
  ready. The full default `mmdb.ps1 test` passed Compose/host validation, Go
  tests/vet/build, Ruff/source compilation/all 51 Python tests, Flutter
  analysis/all 128 tests, dashboard typecheck/all 13 tests/production build,
  zero production npm vulnerabilities and the dynamic alternate-port core
  fallback/authenticated-preflight/no-secret-log audit. Protected AI, backend
  and PostgreSQL full IDs remained running, healthy and unchanged. The
  deliberate application-container migration was not executed.
- [x] Complete the Priority 10 computer-side regression and delivery audit.
  A fresh disposable PostgreSQL 17 + pgvector 0.8.7 instance accepted the
  migration twice, passed the rollback-only RLS suite, and passed the current
  protected-image, metadata, location, conversation and semantic-memory Go
  integration path. Five final-source runs measured protected JPEG/database
  persistence at 11.57 ms median (9.33-12.36 ms) and pgvector search at
  6.81 ms median (6.25-9.55 ms) on this host. The consolidated evidence and
  changed-file ledger are in `BEAST_MODE_VALIDATION_2026-11-22.md`; the full
  unlocked-device protocol is in `TECNO_KF8_BEAST_MODE_ACCEPTANCE.md`. This
  closes the reproducible computer-side audit, not physical or production
  acceptance.

## 2026-11-25 physical-device corrective pass

- [x] Accept the corrected TECNO KF8 result that voice interruption is working.
  English/Arabic interruption commands, answer-generation cancellation, TTS
  cancellation, generation-scoped recovery and the existing barge-in tests were
  preserved. No interruption implementation was rewritten in this pass.
- [x] Reproduce and repair the hands-free no-speech stall. The offline recognizer
  returns bounded messages containing `no speech` or `not recognized`, but the
  mobile failure classifier did not mark either form transient, so an otherwise
  enabled automatic listener ended in a terminal idle state. Both forms are now
  retryable. On the installed TECNO build, six independent microphone sessions
  started after successive no-speech outcomes without an Ask-button tap. The
  five-consecutive-human-spoken-question protocol remains open; this evidence
  proves automatic rearming, not acoustic recognition quality.
- [x] Close the Detection-tab/question-answer freshness mismatch without changing
  YOLO. Flutter deliberately displays the latest detections for ten seconds,
  while Go previously discarded them from answers after five seconds; the
  periodic frame selector can itself wait five seconds before inference. Go now
  accepts reliable detections for the same ten-second window while continuing
  to require a frame no older than five seconds for frame-dependent cloud or
  search requests. A regression test proves a seven-second visible laptop still
  grounds the local answer.
- [x] Remove two avoidable live-pipeline bottlenecks. The phone capture request is
  restored to a fluid 24 FPS ideal / 30 FPS maximum while FFmpeg keeps its
  independent two-FPS decode bound. Continuous YOLO publications no longer
  enqueue embeddings and PostgreSQL writes; persistent observations are created
  only by explicit Remember/OCR actions. During the final installed-APK session,
  Go received 29.53 VP8 FPS, FFmpeg decoded 1.99 FPS, and all 54 selected frames
  produced 54 results with zero selected-frame queue drops. Capture-to-result
  inference was 60 ms median, 69.6 ms average and 48-127 ms range. Database
  count/latest timestamp stayed unchanged throughout the live camera session.
- [x] Diagnose the current missing-photo report without weakening privacy. The
  TECNO Settings screen reports `Protected snapshot storage is off`, recent
  PostgreSQL observations have no `media_storage_key`, and no protected bytes
  exist to retrieve. The authenticated mobile/dashboard thumbnail and full-image
  paths remain covered by their existing tests. No preview was fabricated, no
  original frame was exposed, and consent was not changed automatically. A new
  physical save/view/delete run remains required after the user explicitly opts
  into protected snapshots.
- [x] Restore the configured local semantic runtime. The retained AI container
  predated embedding support and lacked both Transformers and the read-only
  model mount. Only `ai-service` was rebuilt/recreated; PostgreSQL, backend and
  dashboard IDs remained unchanged. Health now reports local multilingual E5
  available at 768 dimensions, and a real authenticated request returned 768
  values in 162 ms. The rebuilt authenticated detector also returned the test
  chair at 0.896 confidence in 273 ms warm. Existing phone records correctly
  remain text-only because they were saved while embeddings returned 503; they
  are not relabeled as semantic. The phone disconnected from wireless ADB
  before a new explicit observation and fresh GPS round trip could be completed.
- [x] Pass the final hardware-independent gate from the corrective source: Go
  test/vet/build; Ruff, bytecode compilation and all 51 Python tests; Flutter
  analysis and all 130 mobile tests; dashboard TypeScript checking, all 13
  tests, production build and zero production vulnerabilities; Compose/host
  validation; and the isolated authenticated fallback audit. The installed
  157,536,816-byte APK has SHA-256
  `B3B57FE8180C81174C7358D07A59B34E6B56012CC4DD611B68FD59959D86F65C`.
  The live AI, backend, dashboard and database services are healthy. This is a
  validated corrective checkpoint, not an end-to-end completion declaration.
- [x] Continue the interrupted voice investigation from checkpoint `690b7bd`
  without recreating the protected stack. An asynchronously failing
  Whisper-to-Android fallback could previously escape after `listen()` had
  returned and leave the UI permanently listening. The fallback now reports
  through the bounded recovery callback and attempts every microphone owner
  during cleanup. Android `microphone busy`/record-start failures are transient
  rather than being misclassified as terminal permission denials, while real
  permission and language failures remain terminal. Idle wake capture is
  released before camera startup, and Stop Assistant now also attempts keyword,
  offline, barge-in and phone-recognizer cleanup before WebRTC disposal.
- [x] Repair the remaining spoken-command boundary found in that pass. Natural
  English shutdown forms such as `Stop the assistant`, `Shut the assistant
  down` and `Turn the camera off` now route to the same generation-safe Stop
  Assistant path during listening or answer interruption. Corrupted Arabic
  Remember-command literals were replaced with genuine Arabic Unicode; Arabic
  start/stop, automatic response-language selection, Arabic-only TTS locale
  candidates and interruption behavior remain covered. Flutter analysis and
  all 134 mobile tests pass. A fresh arm64 debug APK built successfully at
  182,148,136 bytes with SHA-256
  `0D0BFD588155FA80C3DAE57A376A9CBB435323322A425544E594CDE613287200`.
  No TECNO device was visible through ADB or wireless mDNS, so this is a host
  corrective candidate, not physical Arabic/acoustic acceptance.

## Mandatory Beast Mode reconciliation

- Priorities 1 through 10 have complete computer-side implementation and
  validation paths for camera/WebRTC perception, bounded bilingual voice
  interaction, accessible navigation, explicit observation creation, genuine
  multilingual pgvector retrieval and fail-closed protected-image persistence,
  fresh opt-in location metadata, and shared authenticated mobile/dashboard
  galleries and the companion console.
  Physical Arabic/acoustic/GPS/TalkBack/toggle acceptance, the controlled
  current-stack backend refresh, and physical/production delivery evidence
  remain open.
- Evidence-driven architecture decisions remain intentional: Pion/FFmpeg are
  retained, YOLO26 is selectable while the locally stronger YOLO11 remains the
  default, and unsupported hazard labels remain silent rather than being
  inferred from unrelated classes.
- The unified command implementation, current backend/dashboard deployment and
  isolated current-source validation are complete. The local embedding runtime
  is now current as well. No end-to-end completion is declared before the
  remaining physical spoken-question, explicit protected-image, semantic/GPS,
  TalkBack and production acceptance work.

## Active implementation work

- [ ] Finish `docs/TECNO_KF8_ARABIC_VOICE_ACCEPTANCE.md` on the unlocked TECNO
  KF8. Voice interruption was confirmed working and checkpoint `690b7bd`
  rearmed six no-speech sessions automatically. Install and exercise the newer
  host-validated microphone-handoff/shutdown APK before recording five
  consecutive human-spoken questions. Arabic/English acoustic quality,
  follow-ups, environmental noise, speaker/headset latency, audio focus and
  failure recovery remain. Host tests do not close these items.
- [x] Complete the Priority 2 accessible Assistant / My Memories / Settings
  navigation, camera-screen simplification and concise local answers.
- [x] Complete Priority 3 semantic memory with a real local multilingual model,
  explicit semantic/text mode reporting, English/Arabic create/search/delete
  voice commands, and persistence/RLS evidence through PostgreSQL + pgvector.
- [x] Complete Priority 4 persisted-image privacy qualification for visible
  faces, multiple/partial/angled faces, person-without-face, no-person and
  processor-failure cases by inspecting the bytes that are actually stored.
- [x] Complete Priority 5 fresh opt-in location tagging, persistence,
  location-aware recall and deletion without continuous tracking. Physical
  Android/iOS permission and GPS acceptance remains explicitly open.
- [x] Complete Priority 6 shared mobile/React galleries, protected thumbnail
  and full-image access, semantic/text search, spoken descriptions, authorized
  dashboard download and independent image/location/memory deletion. Physical
  TalkBack and phone image-viewer acceptance remains open.
- [x] Complete Priority 7 dashboard management with validated convenient local
  authentication, owner data controls, active mobile preference visibility,
  and real API tests. Production identity issuance remains deployment-blocked.
- [x] Complete Priority 8 persistent, disconnected mobile controls for
  observation memory, semantic embeddings, protected snapshots and dashboard
  live sharing with privacy-safe first-run defaults and reconnect application.
- [x] Implement and source/integration-test Priority 9 unified lifecycle,
  status, logs and test commands with optional secure physical-phone launch.
  The current protected backend/dashboard compatibility migration remains a
  deliberately unexecuted acceptance item.
- [x] Complete Priority 10 computer-side regression, fresh-database/RLS
  validation, repeatable host performance evidence, changed-file accounting,
  artifact hashing and comprehensive physical acceptance documentation.
- [ ] Execute `docs/TECNO_KF8_BEAST_MODE_ACCEPTANCE.md` against the final APK
  and a current migrated backend/dashboard stack. Host evidence does not close
  Arabic acoustics, TalkBack, real GPS, reconnect settings, device latency,
  CPU/RAM or battery acceptance.

## Current external blockers

- No ElevenLabs credential, voice IDs, privacy approval or authorization to
  spend API credits.
- Pothole, 63-class traffic-sign and road/sidewalk semantic checkpoints are now
  present and locally validated. Curbs, stairs, drains, drop-offs and other
  hazard classes remain unsupported rather than inferred from COCO labels.
- YOLOE's Apple MobileCLIP2-B encoder and the Cityscapes-derived semantic
  checkpoint are research/non-commercial assets. A commercial deployment must
  replace them or obtain suitable rights.
- The qualified sherpa checkpoint is English-only. The current official sherpa
  KWS catalog lists Chinese/English, Chinese and English checkpoints, not an
  Arabic checkpoint. Arabic foreground start therefore uses bounded private
  Whisper Small Q8_0 first and the installed phone recognizer as fallback.
  Real TECNO dialect/noise/latency acceptance is still required.
- The unlocked TECNO KF8 was reachable over wireless ADB on 2026-11-25. The
  corrective APK installed without clearing app data; interruption remained
  working, automatic no-speech rearming and live WebRTC/YOLO performance were
  observed, and the device privacy settings were inspected. Wireless ADB then
  disconnected before the post-embedding explicit semantic/GPS/protected-image
  workflows could run. It was still absent from `adb devices` and wireless mDNS
  discovery for the later microphone-handoff/shutdown candidate, which is not
  physically accepted. No iOS device is connected.
- Production TLS/TURN, signing, deployment identity and secret-manager values
  are not available.
- No trusted production dashboard identity issuer or account-login contract is
  available. Bearer validation remains production-safe; the new cookie issuer
  is deliberately absent unless explicitly enabled on a loopback development
  host.
- Flutter analysis/tests and arm64 sherpa APK packaging pass, but packaging
  reports that `flutter_tts`, `flutter_webrtc` and `record_android` must
  eventually migrate away from applying the Kotlin Gradle Plugin before a
  future Flutter release enforces built-in Kotlin. The installed Android tools
  also warn that an older SDK XML reader encountered version 4 metadata.
- The clean AI image is locally validated, but its full OCR/depth/YOLOE runtime
  is storage-heavy. This host needs additional free space before retaining
  multiple image revisions or rebuilding other large artifacts in parallel.
- The 2026-11-17 npm registry now reports the high-severity picomatch ReDoS
  advisory in current Vite/Vitest build-only dependencies; picomatch 4.0.7 is
  the latest release and is still in the affected range. Production dashboard
  dependencies audit clean, and the final Nginx image contains no Node tooling.

## Exact next actions

1. Reconnect the unlocked TECNO KF8 and complete five consecutive spoken
   questions without touching Ask, including a YOLO-grounded answer and an
   interruption during TTS. Preserve the now-working interruption path.
2. With each privacy switch enabled only by the user, explicitly save a new
   semantic observation with a fresh GPS fix and a protected snapshot; recall
   it in English and Arabic, view it in Flutter and React, delete location and
   image independently, then delete the observation. Do not infer this result
   from host integration evidence.
3. Finish TalkBack, headset/noise, reconnect, CPU/RAM and battery acceptance in
   `docs/TECNO_KF8_BEAST_MODE_ACCEPTANCE.md`.
4. Provision the iOS and production deployment prerequisites (device/signing,
   trusted identity, TLS/TURN and managed secrets) and run their acceptance
   gates; do not invent local substitutes.
5. Expand localized sign and hazard evaluation only with licensed, labeled
   day/night/weather data; keep failed and unsupported classes explicit.
6. Replace research-only model assets before any commercial deployment.

## Acquired model ledger

### Multilingual E5 Small semantic memory

- Source: official `intfloat/multilingual-e5-small` repository, pinned revision
  `fd1525a9fd15316a2d503bf26ab031a61d056e98`; model card license MIT.
  Reproducible acquisition is `tools/download_embedding_model.ps1`.
- `model.safetensors`: 470,641,600 bytes,
  `1A55775F53449DAC10A2BCBC312469FAC40B96D53198C407081A831F81C98477`.
- `tokenizer.json`: 17,082,730 bytes,
  `0B44A9D7B51C3C62626640CDA0E2C2F70FDACDC25BBBD68038369D14EBDF4C39`.
- `sentencepiece.bpe.model`: 5,069,051 bytes,
  `CFC8146ABE2A0488E9E2A0C56DE7952F7C11AB059ECA145A0A727AFCE0DB2865`.
- The script additionally pins `config.json`, `tokenizer_config.json`,
  `special_tokens_map.json` and the model card by exact size and SHA-256. It
  deliberately excludes the pickle-based checkpoint and refuses unexpected
  existing files.
- Runtime: CPU-only local Transformers, one bounded request at a time, no
  runtime network access. The model's normalized 384 values are padded with
  384 zeros solely for the existing pgvector schema; cosine rankings are
  unchanged and model IDs prevent comparisons with Gemini vectors.

### OpenCV Zoo YuNet face privacy model

- Source: official OpenCV Zoo face-detection directory, pinned revision
  `26cc381e4d2594bb9f47a26eb8fd96c94a13660d`; that directory declares the MIT
  license. Reproducible acquisition is `tools/download_yunet_model.ps1`.
- `face_detection_yunet_2026may.onnx`: 229,738 bytes,
  `EBAFCE4E3C118D6554634BE5C27AB333B4C047A9A8C3FAF1D7CF93101C22F0F0`.
- The model is loaded only from the verified local path. Face regions are
  combined with the already-qualified YOLO11 person regions; neither model is
  allowed to download assets at runtime. Missed detections remain a documented
  limitation rather than a guarantee of complete anonymization.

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

### YOLOE-26 explicit object search

- Source: official Ultralytics v8.4.0 YOLOE asset and a byte-identical encoder
  mirror pinned at `noumankhan014/yoloe-triton-inference` revision
  `32e275d2f0f4748be0102481cb7bddf659852899`.
- `yoloe-26n-seg.pt`: 11,710,443 bytes,
  `1741C1F8DA3CEA47E2C01829C334A50DC0B9BBD05E685B90A3CE84FAE32C8C1B`.
- `mobileclip2_b.ts`: 253,794,476 bytes,
  `35D7F213E4D75F38514E4656AD3CB91158BD33E3805D8AC349F23B186F66982F`.
- License: Ultralytics code/weights and its pinned CLIP tokenizer fork are
  AGPL-3.0/enterprise; the Apple-derived encoder is limited to non-commercial
  research and academic development by the Apple ML Research Model License.
- Runtime: explicit requests only, at most four category names, one serialized
  search at a time. Real authenticated result: chair 0.852; 6,244 ms first
  request, 47.6 ms five-run warm median, 746.1 MiB peak RSS.

### Specialized pothole, traffic-sign and semantic models

- Pothole source: `SPatel02/pothole-detection-yolo11` revision
  `d27578943968889c970a0c08d5c96e852c8dde98`, AGPL-3.0.
  `pothole-yolo11n.pt`: 5,445,722 bytes,
  `96452CE9BBB16EB84723E755321AA23B23955744C9DE3260F331FEB55F106D1E`.
- Pothole local gate: ten images/23 boxes from the OpenRAIL
  `Ryukijano/Pothole-detection-Yolov8` test split, pinned by revision and file
  hash. At confidence 0.35 and IoU 0.5: precision 0.7333, recall 0.4783, F1
  0.5789. The failed larger candidate was removed after comparison.
- Sign source: `AlessandroFerrante/StreetSignSenseY12n` revision
  `01ea831ba91825bbc8c725ef7bb730e15de34fe4`, CC-BY-4.0, 63 classes.
  `streetsignsense-yolo12n.pt`: 5,583,123 bytes,
  `04EF39E2BEFA4E566CC99C394F58A9FF6B32C457869F5641E73E9AE8E41690C5`.
  The pinned final training row reports precision 0.8700, recall 0.7960,
  mAP50 0.8689 and mAP50-95 0.7592; local in-domain and out-of-domain positive
  and negative results are recorded in the operations guide.
- Semantic source: official Ultralytics v8.4.0 `yolo26n-sem.pt`, 3,487,283
  bytes, `F3F293CCA764DE1F93044030D8D5612DE9C5FFBF37C9C8EA1B69418B73038999`.
  It is Cityscapes-derived and therefore limited to non-commercial research,
  teaching and evaluation. Local warm median was 61.6 ms.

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

### sherpa-onnx GigaSpeech keyword spotting

- Source: official k2-fsa sherpa-onnx `kws-models` release archive
  `sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01.tar.bz2`.
  sherpa-onnx and the model release are Apache-2.0.
- Archive SHA-256:
  `F170013B4716E41B62B9BFD809687C207CEF798EF9BC6534D524E17AF9B6561A`.
- Local directory:
  `mobile/assets/models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01`
  (Git ignored; reproducible with `tools/download_sherpa_kws_model.ps1`).
- INT8 encoder: 4,807,159 bytes,
  `1E721676515BCD42A186979733981213C66C80DB680E1CC582DFEDF3BE76E678`.
- INT8 decoder: 277,985 bytes,
  `E40FF43297ABE815E8898494C17E71BBA2152D9D40FA3EB803F75D0F7533329A`.
- INT8 joiner: 163,380 bytes,
  `EAE9DA0C7E1E6C6A3F4CC42D167899C388F6C6701B94CB96320E4F55DF79624C`.
- Tokens: 5,006 bytes,
  `FD2DED4050A55D2B1578870BA8697D02371980217806B7558BD0A5CC60F3BA53`.
- MMDB keyword token sequences: 51 bytes,
  `D6BA9DD06609D1E6765A5C64AE3918ABC85E26E6BFDD0077C7EB657158EACA82`.
  The full-precision files and source archive were deleted after verification;
  the pinned script restores them if needed.
- Scope: foreground-only English Start/Stop. The runtime owns the microphone
  only while idle and is stopped before question recording or speech output.

### whisper.cpp multilingual Small Q8_0 with Base rollback

- Source: official ggml-org/whisper.cpp release `b5454` / v1.9.5 and the
  official `ggerganov/whisper.cpp` Base model repository. whisper.cpp is MIT;
  model and runtime acquisition is pinned in `tools/download_whisper_cpp.ps1`.
- `ggml-base.bin`: 147,951,465 bytes; official SHA-1
  `465707469FF3A37A2B9B8D8F89F2F99DE7299DAC`; local SHA-256
  `60ED5BC3DD14EEA856493D334349B405782DDCAF0028D4B5DF4088345FBA2EFE`.
- `ggml-small-q8_0.bin`: 264,464,607 bytes; official Hugging Face
  SHA-256
  `49C8FB02B65E6049D5FA6C04F81F53B867B5EC9540406812C643F177317F779F`.
  It is the default after the 2026-11-21 real-audio comparison; Base remains
  available as rollback.
- Windows x64 runtime archive SHA-256:
  `6BA69E3482D7826214F90A6A9C84CA07782AEC1E1D0C6A7C30C994FD5D816CCB`.
- Ubuntu x64 runtime archive SHA-256:
  `A72BECF15D7917F990F6313867A52638B82B7F9EF237FB0C980DAC56A135781C`.
- Runtime: one isolated CLI process per request, CPU-only, at most one request
  concurrently, 45-second timeout, 2 MiB body cap and 0.2-30 second strict
  mono 16-bit PCM WAV validation. The mobile recorder locally endpoints speech
  and deletes the transient WAV on every outcome.
- Evaluation audio: official whisper.cpp JFK sample plus Google FLEURS
  `ar_eg` test row 1993 (CC-BY-4.0), normalized locally to 16 kHz PCM. The
  redundant Tiny checkpoint and downloaded archives were deleted after the
  comparison; all are exactly reproducible from pinned official URLs.
