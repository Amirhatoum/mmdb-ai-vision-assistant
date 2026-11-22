
# MMDB Vision

## AI That Describes the World Out Loud

MMDB Vision is a mobile AI assistant designed to help
blind and visually impaired users understand their
surroundings through live computer vision and speech.

This is an academic Multimedia Databases and
Image Processing project for Fall 2026/2027.

The current evidence-backed architecture and feature audit is in
[the 2026-11-17 beast-mode audit](docs/beast-mode-audit-2026-11-17.md).

## Technology Stack

### Mobile Application
- Flutter and Dart
- Android and iOS project support
- flutter_webrtc for camera streaming
- Geolocator for consent-based GPS
- local whisper.cpp Small Q8_0 speech recognition with Base rollback and
  speech_to_text fallback
- sherpa-onnx foreground keyword spotting (official Android arm64 runtime)
- flutter_tts for spoken output
- audioplayers for interruptible authenticated natural-voice audio

### Backend
- Go
- Pion WebRTC
- FFmpeg for VP8 video decoding
- HTTP and WebRTC data channels

### AI Processing
- Python
- FastAPI
- Ultralytics YOLO11n default with a selectable YOLO26n candidate
- PaddleOCR PP-OCRv5 mobile default with an automatic EasyOCR rollback
- Checksum-pinned pothole and 63-class traffic-sign specialists, scheduled
  YOLO26 road/sidewalk semantics, and relative-only Depth Anything V2
- Explicit on-demand YOLOE-26 object search outside the warning loop
- OpenCV for image preprocessing
- OpenCV YuNet plus person anonymization before any camera image is persisted

### Infrastructure
- PostgreSQL and pgvector
- Private object storage
- Docker Compose
- GitHub Actions
- React + Vite + TypeScript authenticated operations dashboard

## System Architecture

1. Flutter captures live phone-camera video.
2. WebRTC transports the video to Go.
3. Go reconstructs incoming VP8 frames.
4. FFmpeg decodes the frames into raw pixels.
5. The frame selector filters unsuitable or
   redundant frames.
6. Selected frames are sent to the modular Python perception engine with
   normalized boxes, spatial position, conservative visual priority and no
   fabricated physical-distance estimate.
7. The authenticated Go session retains only the latest short-lived decoded
   frame and recent bounded evidence for that caller.
8. OCR, memory search and general camera questions use the same WebRTC data
   channel, so evidence cannot be taken from another user's session.
9. Explicit `find`/`where is` object searches use local YOLOE-26 text prompts
   against one transient frame; misses remain uncertainty, never clearance.
10. General questions use fresh local YOLO evidence by default. With explicit
   phone consent and backend configuration, one current JPEG can be sent to
   Gemini for grounded on-demand image reasoning.
11. Meaningful, non-duplicate observation metadata is retained for 30 days.
    Images are off by default and require explicit phone consent; when enabled,
    only a fail-closed YuNet/person-anonymized JPEG is persisted. Raw camera
    images are never written by the memory workflow.
12. Consent-gated semantic memory uses the pinned local multilingual E5 Small
    model by default. Its normalized 384-dimensional output is zero-padded to
    the retained PostgreSQL `vector(768)` column, which preserves cosine
    similarity. Gemini remains an explicit cloud-provider option; when no
    compatible vector is available, search is honestly labelled as
    text/object-label matching.
13. Flutter coordinates STT, typed input, TTS, OCR, memory, foreground answers
    and lower-priority proactive announcements through one assistant screen.
14. Requested answers may use the authenticated ElevenLabs proxy only after
    both server configuration and phone opt-in. Warnings always use immediate
    phone TTS, which is also the automatic offline/error fallback.
15. The React dashboard uses the same JWT identity and PostgreSQL RLS boundary
    for real health, consented live frames, detections, memories, conversations,
    semantic search, deletion and export.

## Main Components

### Flutter
Directory: mobile/

Responsible for camera access, user interaction,
GPS, speech features and displaying AI results.

### Go Backend
Directory: backend/

Responsible for signaling, WebRTC sessions,
video decoding, frame selection and AI requests.

### Python AI Service
Directory: ai-service/

Responsible for object detection, OCR and image
preprocessing.

### React Dashboard
Directory: dashboard/

Responsible for authenticated system monitoring, consented transient live view,
privacy-protected memory management, conversation history and data export. It
contains no fabricated records or simulated camera feed.

## One-command Android development (PowerShell)

For a first native run on Windows, create the ignored project environment and
install the core detector plus the EasyOCR fallback once:

```powershell
python -m venv .\ai-service\.venv
.\ai-service\.venv\Scripts\python.exe -m pip install --no-cache-dir `
  -r .\ai-service\requirements.txt `
  -r .\ai-service\requirements-ocr.txt
```

Keep the approved `ai-service/yolo11n.pt` checkpoint local; the application
never downloads model weights at runtime. Optional PaddleOCR, depth, specialist
and open-vocabulary packages have separate requirements and operations in
[perception model operations](docs/perception-model-operations.md).

## Official unified startup

The supported entry point coordinates the Compose host stack, dashboard and an
optional physical Android phone:

```powershell
.\mmdb.ps1 start
```

The dashboard, backend, PostgreSQL and AI service start even when no phone is
connected. If exactly one authorized physical Android device is available, the
launcher builds/installs the arm64 debug app, provisions a short-lived token in
app-private storage and supervises renewal. Press `q` to end that phone session;
the host services remain running. Use `-NoPhone` for host-only startup, or
select a device explicitly when more than one is connected:

```powershell
.\mmdb.ps1 start -NoPhone
.\mmdb.ps1 start -DeviceId "192.168.10.217:45681"
```

All lifecycle and validation commands use the same entry point:

```powershell
.\mmdb.ps1 status
.\mmdb.ps1 logs -Service backend -Tail 100
.\mmdb.ps1 logs -Follow
.\mmdb.ps1 test
.\mmdb.ps1 restart -NoPhone
.\mmdb.ps1 stop
```

`stop` stops only the fixed `mmdb-vision` Compose project and never removes
named PostgreSQL/protected-media volumes or images. `start` reuses existing
containers with `--no-recreate`, preventing accidental replacement of a
working database or AI service. On a new checkout, if `.env` is absent, the
launcher creates a Git-ignored local development file with independent random
secrets and a stable local user UUID; it never prints those values.

If the compatibility check proves that preserved application containers
predate the current authenticated dashboard API, review the migration and run:

```powershell
.\mmdb.ps1 start -NoPhone -RecreateApplication
```

That explicit path rebuilds/recreates only `backend` and `dashboard`; it leaves
the AI and PostgreSQL container identities and every named volume intact.
`-WhatIf` previews start, stop and restart without mutation. The `test` command
runs Compose/host validation, Go, Python, Flutter and dashboard gates followed
by the isolated alternate-port fallback integration; pass `-SkipIntegration`
only for a focused source gate.

## Alternative host-process Android launcher

The older non-Docker development launcher remains available for focused host
diagnostics. Connect one physical Android device, then run:

```powershell
.\tools\start_mmdb_dev.ps1
```

When more than one physical Android device is connected, select one explicitly:

```powershell
.\tools\start_mmdb_dev.ps1 -DeviceId "192.168.10.217:45681"
```

Use `-ValidateOnly` to check the local virtual environment, Go, Flutter,
FFmpeg, model assets, disk space, ADB and device selection without starting
services. The launcher does not read or modify `.env`, download models, invoke
Docker, or require PostgreSQL or Gemini for camera, local YOLO and OCR.
Before a phone is available, use `-ValidateOnly -HostOnly` to run every host
and asset check while explicitly skipping physical-device selection. `-HostOnly`
is rejected for real launches so it cannot weaken installation safeguards.

For every run it creates independent random development-only JWT and service
secrets in memory, builds and starts the Go and Python services, waits for their
real health endpoints, creates the ADB reverse, installs the debug APK without
discarding app data, provisions a short-lived JWT through ADB standard input
into the debuggable app's private storage, launches Flutter and cleans up the
processes, reverse and credential file on exit. The token is not printed,
placed in a Dart define, Gradle argument or repository file. A stable,
non-secret development user UUID is kept under the Windows user's LocalAppData.
Every Go-to-AI endpoint is pinned to the same loopback service for the run and
the caller's prior environment is restored on exit, preventing stale shell
variables from splitting one session across different AI services.
The runner also validates the short-lived mobile JWT and protocol versions
against the live Go backend before spending time building or installing the
APK, so mismatched secrets and stale services fail early without opening the
phone app.
If the phone disconnects during launch or cleanup, best-effort ADB force-stop
and credential removal cannot replace the original build, preflight or install
error with a secondary device-not-found message.
On Start Assistant, the app performs a five-second authenticated protocol
preflight before requesting camera access. Unreachable, unauthorized, stale or
incompatible backends therefore fail with an actionable message instead of
opening the camera and waiting through WebRTC negotiation.
When startup still fails, the app converts authentication, compatibility,
timeout and camera-permission failures into bounded English/Arabic guidance,
announces it locally unless speech is muted, and never speaks a raw server or
platform error. Hands-free Start Assistant listening resumes after the message.
Transient sessions still use bounded 1/2/4/8-second recovery. A successful
recovery is announced once; exhaustion announces that the camera is off before
hands-free start listening resumes. Routine alerts wait for these status
messages and continue afterward only if their evidence is still fresh.
Speech-recognition failures also stay bounded: raw engine and plugin details
are never displayed or spoken. Permission and missing-language failures direct
the user to phone settings or the typed question without creating an automatic
retry loop; only transient no-match, timeout, busy or network failures rearm
foreground listening.
Location, visual-question, memory, dashboard live-view, Read Text and speech
playback failures follow the same rule: the UI shows bounded English/Arabic
recovery guidance instead of backend, provider, file-path or plugin details.
Oversized OCR error frames are rejected at the mobile data-channel boundary.
Read Text success, server rejection, local request failure and timeout all
release the explicit-response state and resume enabled hands-free listening.
Question completion is generation-scoped: a late callback from an older turn
cannot release a newer turn or resume a stale listener. Completed, retryable,
canceled and interrupted turns return to idle and rearm only when appropriate;
permission/language failures, mute, disabled hands-free mode and backgrounded
apps remain stopped. Moving the app to the background stops an active assistant
and releases camera, microphone, speech and WebRTC resources.
Stop Assistant uses best-effort cleanup across recognition, speech, data
channel, peer connection, camera tracks and media streams. An early cleanup
error cannot skip later camera-release attempts; if any step still reports a
failure, restart is disabled and bounded privacy guidance asks the user to
close the app if a platform privacy indicator remains active.

Press `q` in the Flutter terminal to stop the app and all services. A normal
camera-only run explicitly disables inherited database variables. Pass
`-EnableDatabase` only when an already-configured PostgreSQL instance should be
retained; this flag does not install or start PostgreSQL.

This mechanism is debug-only. Android native code refuses to expose the private
configuration to a non-debuggable build. Production still requires a real
identity provider, platform-backed credential storage and HTTPS signaling.
Android backup and device-to-device restore are disabled for the application,
so the short-lived debug credential cannot enter a platform backup. The main
manifest also rejects cleartext traffic; only the debug manifest explicitly
permits local HTTP for the ADB-reversed development endpoint.

## Optional Gemini configuration

Local camera streaming, YOLO, OCR, deterministic visual answers and local
semantic memory do not require Gemini. Download and checksum the pinned
MIT-licensed embedding model once; the supported launcher then enables it
locally and warms it before accepting requests:

```powershell
.\tools\download_embedding_model.ps1
.\tools\start_mmdb_dev.ps1
```

Cloud provider features are independently off by default. Configure the key
outside the repository, then enable only the needed capability in the parent
PowerShell process. Set the embedding provider to `gemini` only when cloud text
processing is explicitly intended:

```powershell
# First inject GEMINI_API_KEY into this process with an approved credential
# manager without echoing it or placing it in shell history.
$env:MMDB_VLM_ENABLED = "true"          # On-demand image questions
$env:MMDB_EMBEDDING_PROVIDER = "gemini" # Optional cloud memory vectors
$env:MMDB_EMBEDDINGS_ENABLED = "true"
$env:MMDB_SCENE_ANALYSIS_ENABLED = "true" # Optional background scene analysis
.\tools\start_mmdb_dev.ps1
```

Do not paste a real key into source, command history or `.env.example`. The
launcher gives the key only to the Python process and removes it from the
parent before Go, Gradle, ADB and Flutter start. Provider calls additionally
require the corresponding consent switch on the phone. The cloud defaults are
`gemini-3.5-flash-lite` for image questions and `gemini-embedding-2` with 768
dimensions for multilingual memory. Model availability and billing must be
rechecked before deployment; no cloud provider feature is considered verified
until a real request succeeds in the configured project.

## Saved mobile privacy preferences

The Settings screen keeps deliberate assistant choices on the device, so they
can be changed while disconnected and applied after the next authenticated
WebRTC data channel opens. Fresh installs keep observation metadata, semantic
embeddings, protected snapshots, location-tagged memories, cloud image
questions and dashboard live sharing off. Enabling observation metadata is a
prerequisite for semantic embeddings, protected snapshots and location tags;
turning it off also clears those dependent consents.

The semantic switch permits the configured embedding provider. The default
local multilingual model keeps derived text on the host; selecting Gemini on
the server additionally requires the same explicit phone consent before any
derived observation text or query can be sent. Camera frames are never sent
for embeddings.

At connection time the phone reconciles saved requests with the backend's
effective capabilities and shows why a feature could not be enabled. Settings
also reports a local persistence failure instead of silently losing the
choice. Dashboard sharing remains transient and authenticated; if disabling it
cannot be confirmed, the phone closes the assistant session to fail closed.
Reconnects reapply the saved choices, but do not manufacture consent.

## Privacy-protected snapshots

Protected snapshots are explicit opt-in. The backend sends one in-memory JPEG
to the authenticated local privacy route; YuNet face regions and YOLO person
regions are anonymized before the returned JPEG is written to protected
storage. If either detector or encoding fails, observation metadata may still
be saved but no image bytes or image reference are persisted.

Acquire and verify the pinned MIT-licensed YuNet checkpoint with:

```powershell
.\tools\download_yunet_model.ps1
```

The supported development launcher validates the exact model checksum and
enables the server media capability. The ignored COCO128 assets can be used to
repeat the real-image privacy qualification without writing protected outputs:

```powershell
.\tools\download_yolo_benchmark_assets.ps1
Set-Location .\ai-service
.\.venv\Scripts\python.exe .\validate_privacy_pipeline.py
```

The validation includes a visible face, multiple angled faces, an edge/partly
obscured face, people whose faces are not detected, a no-person image, and an
intentional processor failure. Detection is best-effort and cannot guarantee
that every face or person in arbitrary real-world conditions will be found.

## Opt-in location-tagged memories

“Save location with memories” is off by default. Enabling it requests the
platform location permission once to confirm availability. Each later explicit
“Remember this” action requests one new fix; the app never polls location or
runs background tracking. Mobile and backend both reject a point older than 30
seconds or outside valid coordinate/accuracy bounds.

An opted-in save records latitude, longitude, optional accuracy, the location
acquisition time, the independent camera capture time, and a truthful
`available` or `unavailable` state. Location-aware English and Arabic memory
questions read only the stored point and say clearly when none was saved. The
My Memories UI and authenticated dashboard can display a saved point, delete
only that point, or delete the complete memory and associated private data.
Every database operation uses the JWT owner and forced PostgreSQL RLS; no
unauthenticated endpoint exposes location.

## Shared protected memory galleries

The phone's My Memories destination and the React companion console read the
same owner-scoped `GET /api/v1/memories` records. Both support recent listing
and real backend search, capture/expiry times, labels, recognized text,
privacy-processing metadata, optional saved location, and independent deletion
of the protected image, location, or complete memory. Changes made in either
interface are visible to the other on refresh; no demonstration records are
substituted for unavailable data.

Protected thumbnails and full images are fetched only through authenticated
routes. `variant=thumbnail` returns a bounded server-generated JPEG for gallery
cards; the phone requests the full protected JPEG only when the user opens the
viewer. The dashboard viewer uses an authenticated blob URL for authorized
download and revokes it when closed or removed. Neither interface receives an
original pre-anonymization frame.

Mobile controls remain TalkBack-labelled and include spoken descriptions,
loading/empty/error states, search, zoomable image viewing and confirmation for
every destructive operation. Voice commands can open My Memories or search for
a saved picture in English and Arabic.

## Optional ElevenLabs natural voice

Natural voice is paid and doubly opt-in. The API key and voice IDs remain only
on the Go backend; the mobile app receives authenticated MP3 audio and never a
provider credential. Leave the feature disabled until paid use and provider
privacy terms are approved:

```text
MMDB_ELEVENLABS_ENABLED=false
ELEVENLABS_API_KEY=
ELEVENLABS_VOICE_ID_EN=
ELEVENLABS_VOICE_ID_AR=
MMDB_ELEVENLABS_DAILY_CHARACTER_LIMIT=5000
```

After server enablement, the user must separately enable “Natural cloud voice
for requested answers” on the phone. A persistent daily character budget,
600-character request bound, authenticated rate limit and phone-TTS fallback
limit cost and failure impact. Important warnings never wait for this service.

## Manual development fallback (PowerShell)

The one-command launcher above is the supported Android workflow. The commands
below remain as a diagnostic fallback for running individual services.

The commands below do not read or modify `.env`. The helper prompts securely
and sets secrets only in the PowerShell process in which it is invoked. Use the
same AI token in terminals 1 and 2, and the same JWT secret in terminals 2 and
3. Each secret must contain at least 32 characters.

### Terminal 1 — Python AI service

From the repository root:

```powershell
. .\tools\set_dev_secrets.ps1 -AIServiceToken
Set-Location .\ai-service
.\.venv\Scripts\python.exe -m uvicorn api_app:app --host 127.0.0.1 --port 8000
```

`api_app:app` and `main:app` now expose the same routes, but `api_app:app` is
the documented compatibility entry point. Readiness is available at
`http://127.0.0.1:8000/health`.

### Terminal 2 — Go backend

Open a second terminal at the repository root. Enter the exact AI token used in
terminal 1 and choose one JWT secret to reuse in terminal 3:

```powershell
. .\tools\set_dev_secrets.ps1 -AIServiceToken -JwtSecret
$env:MMDB_JWT_ISSUER = "mmdb-vision"
$env:MMDB_JWT_AUDIENCE = "mmdb-mobile"
$env:MMDB_DEVELOPMENT_MODE = "true"
$env:MMDB_DEV_USER_ID = "11111111-1111-4111-8111-111111111111"
$env:AI_DETECT_URL = "http://127.0.0.1:8000/detect"
$env:AI_OCR_URL = "http://127.0.0.1:8000/vision/ocr"
$env:AI_SCENE_URL = "http://127.0.0.1:8000/vision/scene"
$env:AI_QUESTION_URL = "http://127.0.0.1:8000/vision/question"
$env:AI_OBJECT_SEARCH_URL = "http://127.0.0.1:8000/vision/search"
$env:AI_EMBEDDING_URL = "http://127.0.0.1:8000/embeddings/text"
$env:AI_HEALTH_URL = "http://127.0.0.1:8000/health"
$env:AI_METRICS_URL = "http://127.0.0.1:8000/metrics/perception"
$env:AI_PRIVACY_URL = "http://127.0.0.1:8000/privacy/redact"
$env:AI_SPEECH_URL = "http://127.0.0.1:8000/speech/transcribe"
Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
Remove-Item Env:PGHOST -ErrorAction SilentlyContinue
Set-Location .\backend
go run .
```

The Go server listens on port 8080. With no database variables, `/health`
reports `"database":"disabled"` and `"memory":"local-text"`; camera,
detection, OCR and persistent local metadata memory remain available.

### Terminal 3 — local companion dashboard

Open another terminal at the repository root:

```powershell
Set-Location .\dashboard
npm run dev
```

Open `http://127.0.0.1:5173` and select **Continue on this computer**. The
backend issues an HttpOnly, `SameSite=Strict` cookie only when development mode
is explicitly enabled, the configured user ID is a UUID, and the request is
same-origin on `localhost` or a loopback IP. State-changing cookie requests
also require a matching `Origin`. The endpoint is disabled by default and is
not a production identity provider. Signed access-token entry remains under
the Advanced disclosure for production identity integration and diagnostics.

### Terminal 4 — physical Android phone

Open a third terminal at the repository root, enable USB or wireless debugging,
and enter the same JWT secret used in terminal 2:

```powershell
. .\tools\set_dev_secrets.ps1 -JwtSecret
$env:MMDB_JWT_ISSUER = "mmdb-vision"
$env:MMDB_JWT_AUDIENCE = "mmdb-mobile"
$env:MMDB_DEV_USER_ID = "11111111-1111-4111-8111-111111111111"
$deviceId = Read-Host "Android device ID shown by flutter devices"
$adb = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe"
& $adb -s $deviceId reverse tcp:8080 tcp:8080
.\tools\run_flutter_dev.ps1 -DeviceId $deviceId -SignalingUrl "http://127.0.0.1:8080/webrtc/offer"
```

The lower-level runner provisions the same short-lived JWT through standard
input into app-private debug storage and removes it when Flutter exits. It does
not expose a token-issuing endpoint or weaken backend validation. Prefer
`start_mmdb_dev.ps1`, which maintains a stable development UUID automatically
and coordinates complete cleanup.

Production builds require HTTPS signaling. Configure `MMDB_ICE_URLS`,
`MMDB_ICE_USERNAME` and `MMDB_ICE_CREDENTIAL` with a managed STUN/TURN service
for connectivity outside the local network. Access tokens must be issued by a
trusted authentication service; the development script is not an identity
provider.

### Docker Compose mode

Compose preserves the named `postgres_data` volume and has health-gated
database, AI, backend and dashboard startup. On a machine with already-built images and a
valid private `.env`, start without rebuilding:

```powershell
docker compose up -d --no-build
docker compose ps
```

By default Compose mounts `MMDB_MODEL_DIR=./ai-service` read-only and loads
`YOLO_MODEL_FILE=yolo11n.pt`. Model files are deliberately excluded from Git
and container images; a missing checkpoint makes readiness fail clearly rather
than downloading one. See [perception model operations](docs/perception-model-operations.md)
for profiles, YOLO26 evaluation, specialized checkpoints, relative depth and
the optional PaddleOCR setup.

To test without replacing a running default stack, use the checked-in isolated
overlay and a unique project name. It binds only alternate localhost ports:

```powershell
docker compose -p mmdb-completion-audit `
  -f compose.yml -f compose.isolated.yml `
  --env-file .env.example up -d --build
```

The isolated endpoints are AI `127.0.0.1:18000`, backend
`127.0.0.1:18080`, and dashboard `127.0.0.1:15173`. Replace all placeholder
secrets for any non-ephemeral environment.

Before startup, the selected checkpoint must exist below `MMDB_MODEL_DIR` and
the EasyOCR `craft_mlt_25k.pth` and `arabic.pth` assets must be provisioned at
runtime; the service does not silently download models.

## Security and database isolation

- Mobile-to-backend requests require an HS256 JWT with a UUID `sub`, expiry,
  configured issuer and audience.
- Backend-to-AI requests use a separate `AI_SERVICE_TOKEN`.
- PostgreSQL application queries must connect as `mmdb_app`, begin a
  transaction, and run `SELECT set_config('app.current_user_id', $1, true)`
  with the validated JWT subject before reading or writing memories.
- Forced row-level security prevents `mmdb_app` from reading, inserting,
  updating or deleting another user's rows.
- Do not use the PostgreSQL owner account for application queries.

## Current implementation status

Implemented and automated/integration tested:

- full-screen camera-first Flutter UI with foreground spoken Start/Stop,
  continuous question turns, self-speech suppression and explicit resource
  release;
- silent-by-default observation with confirmed priority warnings, conservative
  high-confidence pedestrian-relevant traffic-sign announcements, a
  validated pothole-only specialist speech allowlist and cooldowns;
- authenticated WebRTC, VP8/FFmpeg decode, bounded local perception and
  question/OCR/memory commands over one user-owned session, with bounded
  1/2/4/8-second mobile reconnection and stale-attempt cancellation;
- local/PostgreSQL visual memory, real pgvector semantic retrieval, conversation
  history, RLS isolation, retention/deletion and protected-media cleanup;
- fail-closed in-memory YuNet/person anonymization before optional JPEG storage;
- authenticated React dashboard with real backend data and mobile-controlled
  transient live view, plus aggregate dependency health that cannot remain
  green when AI, memory, conversation or a configured database is unavailable;
  privacy-safe AI request/failure/average/recent-p95 latency counters,
  per-session capture-to-result timing and fresh/stale/clock-skew labels expose
  pipeline health without storing frame or user content; allowlisted module
  readiness shows which detector, OCR, speech and reasoning capabilities are
  actually ready, configured, disabled or unavailable;
- secure disabled-by-default ElevenLabs proxy/mobile playback with persistent
  usage limit and immediate Flutter TTS fallback;
- local foreground sherpa-onnx Start Assistant activation plus authenticated,
  bounded whisper.cpp English/Arabic question transcription. Arabic and
  automatic foreground activation use the bilingual Whisper path because the
  bundled sherpa model is English-only; the installed phone recognizer remains
  an automatic fallback;
- real checksum-pinned pothole, traffic-sign and road/sidewalk semantic
  specialists with measured limitations, plus a relative depth contract;
- authenticated YOLOE-26 text-prompt search for explicit object-finding
  requests, isolated from continuous warnings and never treating a miss as
  clearance;
- bounded database startup retry so ordinary PostgreSQL recovery does not
  strand the backend in local fallback until a manual restart.

Validated earlier on a TECNO KF8 Android 11 device: secure debug provisioning,
camera-to-WebRTC transport, real YOLO inference, OCR transport, a grounded local
question, English STT partial/final handling, Stop/Restart cleanup, and truthful
Arabic-locale-unavailable guidance. The latest dashboard/privacy/natural-voice
changes have an automated debug APK build and install/launch smoke test but
still require an unlocked interactive camera/voice run.

External blockers remain exact and visible: no paid ElevenLabs/Gemini approval
or credentials; no validated curb/stair/drain/drop-off specialist; no official
Arabic sherpa keyword checkpoint; no completed unlocked Android or iOS Arabic
activation/barge-in acceptance for the latest build; and no production
identity, TLS/TURN, signing or deployment environment. The YOLOE encoder and
Cityscapes-derived semantic checkpoint are research/non-commercial assets and
must be replaced or relicensed for commercial use. Acquired models are pinned,
locally measured and documented with failures; phone recognizer/TTS remains
the fallback and no unrestricted background wake-word claim is made.

## Privacy and Accessibility

- No face recognition.
- Never identify people from facial appearance.
- Use consent-based camera and location access.
- Do not permanently save unredacted faces.
- Keep retained visual data to a minimum.
- Provide deletion and retention controls.
- Do not describe a scene as guaranteed safe.
- Admit uncertainty when visual evidence is weak.
- External scene analysis is disabled by default. Enabling it sends selected
  camera JPEGs to the configured Gemini API and may incur provider charges.
- The assistant does not replace a white cane,
  guide dog, or other mobility aid.

## Project Deliverables

- Source code in Git
- Technical documentation
- Architecture and technology presentation
- Speed and accuracy testing
- Search quality evaluation
- User feedback
- Live demonstration
- Team responsibilities

## Development Status

Academic prototype. Not a certified navigation
or safety system.

The evidence, root causes, verification matrix and complete file-change report
are in [`docs/release-audit-2026-11-11.md`](docs/release-audit-2026-11-11.md).
The current launcher, unified-assistant and memory verification matrix is in
[`docs/integration-status-2026-11-11.md`](docs/integration-status-2026-11-11.md).
The versioned WebRTC data-channel messages and private AI-service endpoints are
documented in [`docs/api-contracts.md`](docs/api-contracts.md).
Detailed proactive-scene behavior is in
[`docs/proactive-scene-announcements.md`](docs/proactive-scene-announcements.md).

To verify the no-Gemini/no-PostgreSQL core fallback without launching Android
or Docker, run `./tools/test_core_fallback.ps1`. It uses the existing local YOLO
weights, generated in-memory credentials, isolated temporary logs, and cleans
up both services and artifacts when finished.
