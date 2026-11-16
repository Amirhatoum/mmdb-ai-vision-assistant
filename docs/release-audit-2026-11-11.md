# MMDB Vision release audit — 2026-11-11

> Historical audit note: this records the repository state at the time of the
> original audit. The launcher, credential transport, unified assistant, and
> visual-memory implementation have since changed. Use
> [integration-status-2026-11-11.md](integration-status-2026-11-11.md) for the
> current verification matrix and [api-contracts.md](api-contracts.md) for the
> current protocol.

## Release decision

The authenticated manual-development path is operational on the tested Tecno
KF8 running Android 11: Flutter camera to WebRTC, Go VP8/FFmpeg decode, Python
YOLO, results back to Flutter, on-demand OCR transport, TTS engine playback,
stop, cleanup and restart were observed. This is an academic accessibility
prototype, not a certified navigation system.

The release is **conditional**, not production-ready. Real English speech
transcription was not demonstrated, the phone has no Arabic speech-recognition
locale, location services were disabled, audible speaker output needs a person
beside the phone to confirm, Gemini was not configured, Docker is blocked by
the host's storage/snapshot state, and no production identity provider/TLS/TURN
deployment exists.

No `.env` file was read or changed. No Docker cleanup, rebuild, volume removal,
major dependency reinstall or model download was performed.

## Root-cause analysis

### Camera and WebRTC

- **Original observation:** video was connected and Go decoded adapted
  270x480 frames, but independent media negotiation, result freshness and the
  complete lifecycle had not been demonstrated.
- **Root causes:** `createOffer()` advertised an unused receive-only audio
  section even though capture requested `audio: false`. The phone clock was
  about three seconds behind the laptop while Flutter rejected results more
  than two seconds in the future. WebRTC bandwidth adaptation, not the camera
  constraint, produced the lower decoded resolution.
- **Fix:** explicitly offer no receive audio/video sections beyond the attached
  video track; ignore non-video server tracks; request 1280x720 video at a
  bounded frame rate; log negotiated media and actual capture settings; allow
  ten seconds of clock skew while retaining an eight-to-ten-second freshness
  lifetime; preserve VP8 and the one-frame inference queues.
- **Verification:** the physical phone logged a video-only offer and actual
  1280x720@30 capture. Go received VP8, FFmpeg decoded frames, Python returned
  HTTP 200, Flutter displayed a zero-second-old result, stop closed the data
  channel/track/decoder/workers, and a later start reconnected successfully.

Decoded resolution varied between 270x480, 360x640 and 540x960 as WebRTC
adapted. A 270x480 resize still detected the chair at 0.901, but synthetic
printed OCR at that size read `EXIT 123` as `EXI7 123`. Low-resolution frames
are adequate for some large objects, but are not reliable for small or
distant text. The higher source request and OCR enlargement help without
changing transport codecs; they do not guarantee OCR accuracy.

### YOLO HTTP 503

- **Original failure:** Go logged only `Python AI returned HTTP 503`; the
  underlying Python exception was discarded.
- **Root cause:** the historic exception cannot be recovered because the old
  client discarded the response detail and no failing log was retained. The
  old service also loaded `yolo11n.pt` eagerly from the process working
  directory, had no warm-up/readiness proof and hid model state. Current
  execution rules out missing/unreadable local weights, unsupported CPU
  inference and a general PyTorch/OpenCV incompatibility on this laptop.
- **Fix:** resolve the model relative to `ai-service`, require a real local
  file, lazy-load under a lock, run a startup inference warm-up on the selected
  device, expose bounded readiness details, log the actual exception, return a
  useful 503 detail, and make Go preserve bounded JSON error details. Missing
  weights never trigger an implicit download.
- **Verification:** `yolo11n.pt` was readable (5,613,764 bytes); CPU inference
  found a chair at 0.896 in the repository photo, 0.901 in a 270x480 resize,
  and 0.727 in a crop. The physical WebRTC path produced repeated `/detect`
  HTTP 200 responses and Flutter rendered the latest result.

Installed runtime observed: Python 3.12.10, Ultralytics 8.4.184, PyTorch
2.14.1+cpu (CUDA unavailable), OpenCV 5.0.0, NumPy 2.5.4 and Pillow 12.3.

### OCR HTTP 404

- **Original failure:** `POST /vision/ocr` returned 404.
- **Root cause:** `api_app:app` included the OCR router, but the commonly
  started `main:app` exposed only `/health` and `/detect`. Go's configured path
  was already correct. Ultralytics also patches Pillow's opener; without
  protection, malformed OCR input could attempt an unrelated HEIF package
  installation.
- **Fix:** the canonical FastAPI app now registers OCR and scene routers, and
  `api_app.py` re-exports that same app. OCR captures Pillow's original opener,
  rejects invalid input, constrains image size, improves low light, enlarges
  low-resolution frames, reports asset status and disables runtime model
  downloads.
- **Verification:** route enumeration showed `/detect`, `/health`,
  `/vision/ocr` and `/vision/scene` on the launched app. English, Arabic and
  mixed generated images exercised real EasyOCR. A physical-camera OCR request
  traversed Flutter, Go and Python, returned HTTP 200 and sent three recognized
  characters back to Flutter. That dark live frame had no known ground truth,
  so its recognition accuracy is not claimed.

The local EasyOCR assets are `craft_mlt_25k.pth` (83,152,330 bytes) and
`arabic.pth` (215,400,714 bytes), about 299 MB total. Generated English
`EXIT 123` was recognized. Arabic rendering on this Windows Pillow installation
lacks libraqm and was visually reversed, so that synthetic case proves model
execution but is not a valid Arabic typography-quality benchmark.

### Voice input

- **Original failure:** a speech service existed, but the camera UI never
  invoked it; STT initialization was coupled to TTS initialization and Android
  11 package visibility did not declare recognition/TTS services.
- **Fix:** add push-to-talk, language selection, transcript and explicit
  listening/processing/speaking/error states; initialize STT independently;
  route commands to real OCR, location, stop or grounded current observations;
  cancel prior listeners; surface permission/no-speech/network/locale errors;
  declare recognition and TTS service queries.
- **Verification:** microphone permission and the installed Google recognition
  service were observed. English listening initialized and a no-speech attempt
  produced a clean UI error. No person spoke a test phrase, so real English
  transcription is blocked. Arabic initialization truthfully failed because
  the phone exposes no Arabic recognition locale; an Arabic language pack or
  compatible recognizer is required. Wake-word/hands-free operation is not
  implemented or claimed.

### Voice output

- **Original failure:** speech was not connected to a complete question flow,
  statuses were mostly invisible and overlapping requests were insufficiently
  coordinated.
- **Fix:** configure navigation audio attributes, queue-flush interruption,
  language/rate/volume/pitch, start/completion/error callbacks, generation-based
  cancellation and coordination between routine alerts and explicit OCR/voice
  responses.
- **Verification:** on the physical phone, English `en-US` and Arabic `ar-LB`
  both reached playback-start and completion callbacks. Audible sound/volume
  could not be confirmed remotely and remains blocked pending an on-site
  listener.

### Scene understanding and conversational responses

- **Original state:** YOLO labels were displayed, but there was no bounded
  scene-provider pipeline and no complete voice-question UI.
- **Fix:** add an opt-in, one-slot, interval-bounded Gemini route and Go worker
  with enum-constrained door/path/dog observations; validate every provider
  result; add two-frame confirmation, freshness and cooldown rules; add local
  English/Arabic answers grounded only in current YOLO/scene results. The app
  refuses behind-camera and road-safety claims, does not infer distance, and
  never maps a closed door to locked.
- **Verification:** Python, Go and Flutter policy tests passed with provider
  responses mocked. The external provider was disabled and no key was read, so
  real Gemini response quality, billing and privacy behavior are blocked. Only
  the camera-facing direction can be described.

### Location

- **Original failure:** location did not produce a position on the phone.
- **Root cause:** Android reported device location mode disabled; this was not
  an HTTP or API-key failure. Raw latitude/longitude retrieval does not require
  reverse geocoding or a map key.
- **Fix:** preserve request-only location access, add actionable service and app
  settings controls, and surface disabled-service, denied, permanently denied,
  timeout and unavailable-position errors without fabricated coordinates.
- **Verification:** the physical phone displayed the correct disabled-service
  message. Actual coordinates were not retrieved because the audit did not
  alter the user's system location setting. No location is persisted.

### JWT and service authentication

- **Original risk:** three terminals could accidentally use unrelated secrets;
  development configuration needed a safe repeatable path.
- **Fix:** preserve HS256 validation, UUID subject, expiration, optional
  not-before, issuer and audience; centralize Flutter bearer validation; retain
  a distinct Go-to-Python token; add a secure interactive current-process
  helper and an eight-hour local development-token launcher. No login/token
  endpoint was added.
- **Verification:** unit tests reject malformed, expired, wrong-signature,
  wrong-issuer and wrong-audience tokens. The authenticated physical offer and
  protected AI requests returned HTTP 200. The temporary define file is deleted
  when Flutter exits. A debug-build token remains extractable by design, so
  only short-lived development credentials are appropriate.

### Database, memory and Docker

- **Original failure mode:** a configured but unreachable PostgreSQL instance
  aborted backend startup even though live camera/AI does not require memory.
- **Fix:** absent database configuration means `disabled`; unreachable means
  `unavailable` and `/health` reports `degraded`; the core server continues
  while memory operations fail honestly. Existing transaction-local user ID,
  RLS and pgvector integration remain intact. Compose retains its named volume,
  health gates and service order.
- **Verification:** Go tests cover disabled/unavailable health state and the
  manual physical workflow ran without PostgreSQL. Docker was not started or
  rebuilt because the host reports an overlay snapshot failure and insufficient
  space. No volumes or data were touched.

## Feature verification matrix

`PASS` means the named behavior was executed successfully. `FAIL` means it was
executed and failed. `BLOCKED` identifies the concrete missing external/device
condition. `NOT TESTED` means no verification was performed.

| Feature | Status | Evidence |
| --- | --- | --- |
| Flutter install/start on Tecno KF8 Android 11 | PASS | Debug app launched through the development JWT runner. |
| Authenticated WebRTC signaling | PASS | Protected offer returned 200; invalid-token paths have tests. |
| Independent video/audio negotiation | PASS | Offer logged `video=true audio=false`; camera capture deliberately has no audio track. |
| Camera to Go VP8/FFmpeg | PASS | Track, decoded frames and dynamic resolutions observed. |
| Go frame to Python detection | PASS | Repeated authenticated `/detect` 200 responses. |
| YOLO CPU model readiness/inference | PASS | Warm-up plus real photo/resize/crop inference. |
| Detection result returned/rendered in Flutter | PASS | Current visual result displayed with frame age 0s. |
| Detection-triggered spoken object alert on phone | NOT TESTED | No stable supported object was staged long enough for the two-frame spoken-alert policy. |
| Stop, cleanup and restart | PASS | Data channel, track, workers and FFmpeg stopped; a new session started. |
| FastAPI OCR route/auth | PASS | Route tests and authenticated live requests passed. |
| English OCR model inference | PASS | Generated `EXIT 123` recognized; low-resolution error documented. |
| Arabic/mixed OCR model execution | PASS | Real EasyOCR executed with local Arabic assets. |
| Live-camera OCR transport to Flutter | PASS | Phone request returned 200 and a text result. |
| Live-camera OCR accuracy | BLOCKED | Captured frame was dark and had no known text ground truth. |
| Unreadable/invalid OCR input | PASS | Empty, oversized, unsupported and malformed paths are bounded/tested. |
| English speech recognizer initialization/error UI | PASS | Recognizer started; no-speech error was surfaced cleanly. |
| Real English spoken transcription | BLOCKED | No audible test phrase was supplied during remote execution. |
| Arabic speech recognition | FAIL | Device exposes no Arabic recognition locale. |
| Repeated-listener cancellation | PASS | Service logic/tests and repeated UI lifecycle use one active listener. |
| English and Arabic TTS engine playback | PASS | Start/completion callbacks observed for en-US and ar-LB. |
| Speaker audibility | BLOCKED | Requires an on-site person and known volume/audio-route conditions. |
| Grounded local voice-command routing | PASS | Flutter tests cover safety refusal, OCR and current detections. |
| Real Gemini scene analysis | BLOCKED | Feature disabled; no provider key/configuration was read. |
| Door/path safety policy | PASS | Mocked provider/validation tests reject locked/safe inventions. |
| Location disabled/error flow | PASS | Physical phone reported disabled location and showed settings action. |
| Actual coordinate retrieval | FAIL | Device location service was disabled during the test. |
| PostgreSQL-independent core flow | PASS | Physical camera/detection/OCR ran with database disabled. |
| PostgreSQL persistence/RLS against a live DB | NOT TESTED | Docker/database intentionally not started. |
| Docker Compose startup | BLOCKED | Host disk and container snapshot store are unhealthy; rebuild prohibited. |
| iOS build/device behavior | NOT TESTED | No macOS/iPhone execution in this audit. |
| Angular administration dashboard | NOT TESTED | No Angular dashboard exists in this repository state. |

## Tests and observed results

### Executed successfully

- Go: `go test -count=1 ./...` — all packages passed.
- Python: `python -m unittest discover -v` — 14 tests passed.
- Flutter: `flutter test` — 22 tests passed.
- Flutter static analysis: `flutter analyze --no-pub` — no issues.
- Real YOLO CPU warm-up and inference on the repository image, a 270x480
  resize, a crop and live phone frames.
- Real EasyOCR inference on generated English, Arabic and mixed samples, plus
  one live camera request.
- Physical authenticated video/OCR/TTS/lifecycle scenarios listed above.

`pytest` was not installed in the existing virtual environment, so the
repository's Python tests were executed with the standard-library `unittest`
runner; no package installation was necessary. FastAPI's test client emitted a
forward-compatibility warning for a future HTTPX release, not a failure.

### Attempted but failed or blocked

- Arabic STT: failed because the recognizer provides no Arabic locale.
- Position retrieval: failed because Android location services were disabled.
- Audible TTS, real English utterance recognition, external Gemini, live text
  accuracy, PostgreSQL/pgvector and Docker: blocked as stated in the matrix.

## Manual launch instructions

Use three new PowerShell terminals at the repository root. The helper sets only
the current process environment. Paste the same AI token into terminals 1 and
2 and the same JWT secret into terminals 2 and 3; each must be at least 32
characters. These commands do not use `.env`.

### Terminal 1 — Python

```powershell
. .\tools\set_dev_secrets.ps1 -AIServiceToken
Set-Location .\ai-service
.\.venv\Scripts\python.exe -m uvicorn api_app:app --host 127.0.0.1 --port 8000
```

Optional readiness check from another terminal:

```powershell
Invoke-RestMethod http://127.0.0.1:8000/health | ConvertTo-Json -Depth 6
```

### Terminal 2 — Go

```powershell
. .\tools\set_dev_secrets.ps1 -AIServiceToken -JwtSecret
$env:MMDB_JWT_ISSUER = "mmdb-vision"
$env:MMDB_JWT_AUDIENCE = "mmdb-mobile"
$env:AI_DETECT_URL = "http://127.0.0.1:8000/detect"
$env:AI_OCR_URL = "http://127.0.0.1:8000/vision/ocr"
$env:AI_SCENE_URL = "http://127.0.0.1:8000/vision/scene"
Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
Remove-Item Env:PGHOST -ErrorAction SilentlyContinue
Set-Location .\backend
go run .
```

Optional health check:

```powershell
Invoke-RestMethod http://127.0.0.1:8080/health
```

Expected manual-mode database state is `disabled`, not `ready`.

### Terminal 3 — Flutter on the phone

```powershell
. .\tools\set_dev_secrets.ps1 -JwtSecret
$env:MMDB_JWT_ISSUER = "mmdb-vision"
$env:MMDB_JWT_AUDIENCE = "mmdb-mobile"
$env:MMDB_DEV_USER_ID = "11111111-1111-4111-8111-111111111111"
$deviceId = Read-Host "Android device ID shown by flutter devices"
$adb = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe"
& flutter devices
& $adb -s $deviceId reverse tcp:8080 tcp:8080
.\tools\run_flutter_dev.ps1 -DeviceId $deviceId -SignalingUrl "http://127.0.0.1:8080/webrtc/offer"
```

After Flutter exits, remove only the temporary port reverse if desired:

```powershell
& $adb -s $deviceId reverse --remove tcp:8080
```

For LAN testing without `adb reverse`, use the laptop's reachable private IP
in `-SignalingUrl`, allow the port only on the trusted private network, and do
not expose this HTTP development endpoint to the internet.

### Docker Compose mode

Only after the host's disk/snapshot problem is repaired and the images already
exist, use the project's private `.env` without printing it:

```powershell
docker compose up -d --no-build
docker compose ps
```

Do not use `down -v`, prune, reset, or cleanup commands: the named
`postgres_data` volume may contain user data. A fresh image build is not part
of this audit. It needs the local 5.6 MB YOLO file in `ai-service` and roughly
299 MB of EasyOCR model assets provisioned into the container; runtime model
downloads are intentionally disabled.

## File-change report

### Modified

- `.env.example` — documents listen address and opt-in scene-provider settings;
  it contains placeholders only.
- `.github/workflows/ios-build.yml` — runs Flutter tests, validates the plist
  and keeps location permission scoped to while-in-use during iOS builds.
- `.gitignore` — normalizes the final newline; ignore policy is unchanged.
- `README.md` — replaces stale setup/status text with verified launch modes and
  limitations.
- `ai-service/.dockerignore` — excludes the virtual environment, caches and
  tests without excluding required local model weights.
- `ai-service/api_app.py` — makes the historical entry point re-export the one
  canonical FastAPI app.
- `ai-service/main.py` — deterministic local YOLO load/warm-up/readiness,
  bounded inference errors, normalized boxes and complete route registration.
- `ai-service/ocr_processor.py` — safe decoding, no implicit downloads,
  low-resolution/low-light processing, bounded OCR and runtime asset status.
- `backend/ai_pipeline.go` — preserves normalized detection metadata and safe,
  bounded upstream error detail.
- `backend/auth.go` — strengthens JWT claim checks, security responses,
  transport/rate controls and authenticated user context.
- `backend/auth_test.go` — expands signature, claim, expiry, transport and rate
  security coverage.
- `backend/database.go` — distinguishes disabled/unavailable/ready database
  state and keeps user-scoped transaction handling.
- `backend/main.go` — configurable listen address, graceful database fallback,
  honest health and controlled server shutdown.
- `backend/ocr_client.go` — uses the shared bounded upstream-error parser.
- `backend/video_decoder.go` — feeds the already-selected decoded frame to the
  optional scene worker and closes it with the decoder.
- `backend/webrtc.go` — video-only track handling, lifecycle cleanup, structured
  result publication and bounded peer resources.
- `compose.yml` — wires the optional scene endpoint/settings while preserving
  health dependencies and the PostgreSQL named volume.
- `mobile/android/app/src/main/AndroidManifest.xml` — Android 11 recognition/TTS
  service visibility and required camera/microphone/location declarations.
- `mobile/ios/Runner/Info.plist` — accessibility feature privacy strings, local
  development network permission and MMDB display name.
- `mobile/lib/screens/camera_screen.dart` — complete camera, OCR, voice,
  location, TTS status, freshness and cleanup UI workflow.
- `mobile/lib/services/speech_service.dart` — independent STT/TTS setup,
  language selection, callbacks, cancellation and actionable errors.
- `mobile/lib/services/webrtc_service.dart` — higher source preference,
  video-only offer, validated data messages, timestamps/boxes and diagnostics.

### Added

- `ai-service/scene_analyzer.py` — bounded enum-constrained optional Gemini
  request/response validation.
- `ai-service/scene_routes.py` — authenticated in-memory JPEG scene endpoint.
- `ai-service/test_api.py` — FastAPI route, authentication and missing-model
  readiness tests.
- `ai-service/test_scene_analyzer.py` — provider schema, abstention and failure
  tests without network use.
- `backend/health_test.go` — listen-address and database health-state tests.
- `backend/scene_pipeline.go` — rate-bounded optional scene client/worker.
- `backend/scene_pipeline_test.go` — rejects unsafe or invented scene states.
- `backend/service_clients_test.go` — bounded upstream-error propagation tests.
- `docs/ios-testflight.md` — truthful iOS/TestFlight build and signing guide.
- `docs/proactive-scene-announcements.md` — scene-policy design, privacy and
  scenario evidence.
- `docs/release-audit-2026-11-11.md` — this evidence-based release handoff.
- `mobile/lib/services/alert_coordinator.dart` — one freshness, confirmation,
  cooldown, mute and speech coordination policy.
- `mobile/lib/services/auth_service.dart` — debug-token presence/expiry checks
  and bearer construction.
- `mobile/lib/services/voice_command_processor.dart` — grounded bilingual local
  command/answer policy with safety refusals.
- `mobile/test/alert_coordinator_test.dart` — freshness, clock skew,
  confirmation, cooldown and cancellation tests.
- `mobile/test/auth_service_test.dart` — missing/malformed/expired token tests.
- `mobile/test/voice_command_processor_test.dart` — grounding and unsafe-claim
  refusal tests.
- `tools/run_flutter_dev.ps1` — short-lived local JWT provisioning through a
  debug-only app-private Android file, with cleanup; no credential is passed to
  Flutter or Gradle arguments.
- `tools/set_dev_secrets.ps1` — interactive current-process secret setup.

### Deleted

None.

## Remaining limitations and next release gates

1. Install/enable an Arabic-capable Android recognizer and execute recorded
   English and Arabic transcription scenarios with expected phrases.
2. Enable location services with user consent and verify real coordinates,
   denial, permanent denial and timeout on the phone.
3. Have an on-site tester confirm English/Arabic audibility, interruption,
   speaker routing and volume over repeated requests.
4. Stage known printed English, properly shaped Arabic and mixed signs at
   multiple sizes/distances; record word/character accuracy at each decoded
   resolution. Current evidence is not an OCR benchmark.
5. Validate proactive speech with staged dog/door/path cases; current policies
   deliberately abstain and must not be treated as mobility guarantees.
6. Before enabling Gemini, approve provider privacy/retention/cost, set a
   private key, and run grounded real-scene evaluations. Open-ended remote
   conversational Q&A remains unimplemented.
7. Repair Docker's disk and snapshot store non-destructively, provision model
   assets, then test Compose health, PostgreSQL migrations, RLS isolation,
   pgvector persistence and restart without deleting `postgres_data`.
8. Add production identity-provider token issuance/refresh, secure platform
   storage, TLS, managed TURN, monitoring, backups and deployment hardening.
9. Run the documented macOS/iOS pipeline and physical iPhone checks. The
   Angular administration dashboard and automated accuracy evaluation remain
   future deliverables.
