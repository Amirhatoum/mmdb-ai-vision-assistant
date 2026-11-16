# MMDB Vision — Full Forensic Diagnostic Report

**Audit date:** 2026-11-12 (Asia/Beirut)  
**Repository:** `MMDB Project`, branch `codex-added`, HEAD `d89dc23`  
**Device:** TECNO KF8, Android 11, debug app `1.0.0+1`  
**Scope:** diagnostic only. No application source, dependency, image, database, volume, branch, or secret was changed. No Gemini request or microphone upload was made. The private `.env` and all credential values were neither read nor printed.

## A. Executive summary

### Operational verdict

The current application is **unusable for its intended primary workflow** (camera-assisted, voice-first conversation), although several isolated components are healthy.

The physical phone reproduced the exact reported failure at 06:31:58:

```text
WebRTC: Connection failed: TimeoutException after 0:00:20.000000: Future not completed
```

This timeout is now localized and verified. The phone is configured to POST its WebRTC SDP offer to `http://192.168.10.177:8080/webrtc/offer`, but Docker publishes Go only at host loopback `127.0.0.1:8080`. The host can connect to `127.0.0.1:8080` and cannot connect to `192.168.10.177:8080`. The camera opened and generated local frames, then the HTTP POST timed out. Go recorded no WebRTC, data-channel, or video-track event. Therefore the failure is **after local camera/SDP preparation but before an HTTP signaling response**. ICE negotiation, FFmpeg, Python inference, memory, assistant answers, and TTS are not reached.

A second P0 issue exists: the running Go image is stale. It was created on 2026-11-10 and implements the committed pre-memory/pre-assistant contract, while the installed Flutter app and working tree contain large uncommitted assistant, memory, scene, speech, and data-channel additions. The live Go `/health` returns only `status` and `service`; current source also returns `database` and `memory`. The live binary's startup wording also matches the old source. Even after restoring signaling transport, this version skew is expected to break current memory/assistant initialization.

Current counts used by this report:

- **18 verified failures or material implementation defects** (`V1`–`V18`).
- **3 suspected next-stage failures** (`H1`–`H3`), explicitly separated from verified root causes.
- **Primary timeout cause:** unreachable LAN signaling address caused by Docker's loopback-only port publication and the phone's non-reversed LAN URL.
- **Primary speech failure:** spoken and typed conversation are gated on a successful WebRTC session; that session never starts, so listening, question routing, answer delivery, and answer TTS are never reached. An installed TTS engine is not evidence of audible playback.
- **Semantic embeddings:** unavailable at three layers: the assistant never connects, both running backend and AI feature flags are false, and no current observation can be embedded. pgvector itself is healthy.
- **Open-ended Gemini vision:** implemented in source but disabled in both running services; no real provider call was authorized or made.

### What still works

- The user-observed location coordinate retrieval is accepted as working. The device currently grants fine/coarse location permission. It is not classified as broken.
- The TECNO is ADB-connected; camera and microphone permissions are granted.
- The physical camera opens and produces frames locally during the attempted session.
- Python AI health reports YOLO ready on CPU and performs a synthetic warm-up inference at startup.
- PostgreSQL is ready; migration exited 0; pgvector `0.8.7`, the memory schema, forced RLS policies, and a transactional two-user isolation test pass.
- Docker health checks are green for the three long-running services, but this proves process readiness only.
- Flutter static analysis, Flutter tests, Go tests/vet, Python tests, and Python lint pass in their correct project environments.
- Google TTS and Google speech-recognition services are installed and enabled on the phone; microphone permission and media output are not muted. Audible output and language availability remain human tests.

## B. Reconstructed architecture and complete feature inventory

### Runtime data flow

| Hop | Source/function | Protocol, endpoint, auth, data | Timeout/retry/error behavior | Current observed state |
|---|---|---|---|---|
| Flutter UI → session | `CameraScreen._startAssistant`, `mobile/lib/screens/camera_screen.dart:844` | Calls `WebRTCService.connect`; status/errors are stored in widget state | One attempt; raw exception text is shown at lines 934–944 | **FAIL.** Ends as `Unable to connect` and `Camera is off` |
| Flutter auth/config | `AuthService.authorizationHeaderAsync`, `mobile/lib/services/auth_service.dart:30`; `DevelopmentConfigService._load`, `mobile/lib/services/development_config_service.dart:28` | Android-debug private JSON supplies bearer JWT and signaling URL. JWT expiry is decoded locally. | No token refresh; invalid/missing/expired token requires relaunch | Config exists mode 0600. URL was safely extracted without exposing the token. Token/backend compatibility was not inspected. |
| Flutter camera/offer | `WebRTCService.connect`, `mobile/lib/services/webrtc_service.dart:520` | `getUserMedia(audio:false, video: rear/1280×720/15–20fps)`, one VP8 track, data channel `detections`; JSON SDP offer | ICE gathering wait 15s at line 742; errors dispose stream/peer | **PASS only through local camera/offer preparation.** Camera opened during controlled attempt. |
| Flutter → Go signaling | `WebRTCService.connect`, lines 762–808 | HTTP POST to `/webrtc/offer`, `Content-Type: application/json`, `Authorization: Bearer <JWT>`, SDP JSON | HTTP future timeout **20s** at line 773; then SDP validation; data-channel wait 15s | **FAIL at this hop.** Configured LAN endpoint has no listener. Exact 20s timeout reproduced. |
| Go auth/signaling | `requireAuthentication`, `backend/auth.go:151`; `webrtcOfferHandler`, `backend/webrtc.go:285` | HS256 JWT; UUID `sub`; `exp`, optional `nbf`, issuer and audience; max 128 KiB SDP; returns SDP answer JSON | HTTP read 15s/write 30s; rate limit 20/min/IP. Pion answer waits for ICE gathering with no server-side deadline at `webrtc.go:555–568` | Not contacted successfully in current attempt. Live backend lacks request/access logging before the handler. |
| WebRTC media | Flutter VP8 → Pion `OnTrack`, `backend/webrtc.go:516` | ICE/DTLS/SRTP; VP8 RTP; data channel SCTP/DTLS | Flutter logs connection/ICE state; no retry/reconnect policy | **NOT REACHED.** No Go `WebRTC state`, `Video track`, or data-channel log. |
| Go → FFmpeg | `processVideoTrack`, `backend/video_pipeline.go:43`; `startVideoDecoder`, `backend/video_decoder.go:158` | Pion samplebuilder reconstructs VP8; IVF over stdin to FFmpeg; raw BGR24 over stdout at 2 fps | Waits for first VP8 keyframe; decoder capacity 2; process errors stop the track | FFmpeg is installed in the container, but this path was not reached. |
| Go → YOLO | `AIPipeline.detect`, `backend/ai_pipeline.go:181` | Authenticated multipart JPEG to `http://ai-service:8000/detect`; service bearer token | Go client 10s; queue size 1 replaces old frames; Python semaphore 1 and bounded 5 MiB input | AI model is **ready**, but no phone frame reached it in this audit. |
| Go → OCR | `VisionSession.requestOCR/maybeRunOCR`, `backend/webrtc.go:177`; `recognizeFrameText`, `backend/ocr_client.go:31` | Data-channel `vision.read_text`; next raw frame JPEG POST to `/vision/ocr`, bearer token | Go context/client 20s; Flutter UI timer 25s; one pending request | **Runtime unavailable.** AI health says OCR assets absent. Host assets exist but are not mounted/copied into the container. |
| Go → automatic scene provider | `ScenePipeline`, `backend/scene_pipeline.go:81`; `analyze_scene`, `ai-service/scene_analyzer.py:107` | Every configured interval, selected JPEG → `/vision/scene` → Gemini `generateContent`, AI bearer then `x-goog-api-key` | Go 18s; provider 15s; one running/one recent frame; errors fall back | Current Go image is too old to execute it. Current source would enable it from process config without per-user UI consent. No provider call made. |
| Flutter question → Go | `WebRTCService.askAssistant`, `webrtc_service.dart:866`; `VisionSession.requestAssistant`, `backend/assistant_query.go:348` | Data-channel `assistant.ask`, language, four context turns, `allowCloud`; answer/error JSON | Flutter 30s; Go one pending; requires a frame ≤5s old | Not available because data channel never opens; old Go image predates this command. |
| Go → optional Gemini question | `callQuestionProvider`, `backend/assistant_query.go:263`; `answer_image_question`, `ai-service/question_analyzer.py:85` | Current JPEG + question metadata multipart to `/vision/question`; Gemini `generateContent` | Go/Python 25s/20s; falls back to bounded local YOLO answer | **Disabled** in both live services. No real call made. |
| Go → memory | `maybeRememberDetections/OCR`, `backend/memory_service.go:141`; `MemoryStore`, `backend/memory_store.go:54` | Metadata only: summary, labels, OCR text, timestamps, hash, optional vector. PostgreSQL when connected; JSON file fallback otherwise. | Save/search context 20s; duplicate suppression 10 min; maximum 1000/user | Implemented/tested in source; **not present in live stale Go binary** and not physically verified. |
| Go → embeddings | `requestMemoryEmbedding`, `backend/memory_service.go:30`; `embed_text`, `ai-service/embedding_service.py:31` | Authenticated JSON text to `/embeddings/text`; text then goes to Gemini `embedContent`; normalized 768-vector | Go 18s; provider 15s; lexical fallback on error | **Disabled** in backend and AI. No provider call made. |
| Memory → PostgreSQL | `postgresMemoryStore`, `backend/memory_store.go:514`; `withUserTransaction`, `backend/database.go:73` | `mmdb_app`; transaction-local `app.current_user_id`; forced RLS; pgvector cosine distance | Exact scan/rank, max 200 candidates; logical expiry filter | Schema/RLS pass. Current live Go binary does not expose/use the new memory contract. |
| Go → Flutter | `VisionSession.send`, `backend/webrtc.go:85`; `channel.onMessage`, `webrtc_service.dart:598` | Versioned UTF-8 JSON over one `detections` data channel; max 12 KiB Go send/64 KiB Flutter receive | Invalid messages are dropped/logged; request completers time out | Not reached. Current Flutter expects messages absent from old Go image. |
| Flutter → TTS | `CameraScreen._speakVoiceAnswer`, `camera_screen.dart:651`; `SpeechService.speak`, `speech_service.dart:416` | Local `flutter_tts`; installed language selection; volume 1, rate .45, navigation audio attributes | TTS stops STT first; reports plugin rejection; no retry/alternate engine | Not reached for assistant answers. Installed engine only; audibility not verified. |

### Feature inventory: implementation versus runtime verification

| Area / feature | Implemented state | Runtime evidence and status |
|---|---|---|
| Rear camera lifecycle | Implemented with lifecycle stop/dispose and no WebRTC audio | **PARTIAL:** permission granted; camera opened and closed cleanly after failure; no connected preview |
| WebRTC signaling | Implemented with JWT, VP8 offer, SDP checks and data channel | **FAIL:** exact 20s HTTP timeout |
| ICE/STUN/TURN | Optional comma-separated ICE URLs on both peers | **UNVERIFIED/RISK:** live values empty; Docker has no UDP publication |
| Voice recognition | Partial/final accumulator, installed-locale selection, 25s listen/3s pause, friendly errors | **BLOCKED:** button disabled until assistant active; engine installed but real English/Arabic utterances not tested now |
| TTS | Lazy init, voice/language selection, STT cancellation, mute, error callbacks | **BLOCKED:** no answer reached it; audible English/Arabic requires a person |
| English/Arabic UI | Language selector and Arabic response strings | **PARTIAL:** source/tests pass; current locale packs and audible Arabic not verified |
| Voice commands | Vision, memory, OCR, location, repeat, stop speech, stop assistant | Unit-tested; **not runtime-verified** in current session |
| Location | Permission/error handling, one-shot high accuracy, no upload in this path | **PASS by user observation**; permissions granted. Do not reclassify as broken. |
| TalkBack/accessibility | Default Material semantics plus live regions for voice status/transcript/answer | **PARTIAL/DEFECTIVE:** no end-to-end TalkBack test; primary navigation remains visually dense and backend-gated |
| Permission handling | Camera/mic/location manifest declarations and runtime plugins | Device shows all three granted. iOS not tested. |
| Consent | On-demand question and semantic embedding switches default off | Those switches exist. Automatic scene upload is not tied to either; metadata memory defaults on. |
| YOLO | Model load, warm-up, bounded authenticated endpoint, selected-frame queue | AI health **ready**, model present, CPU warm-up real; phone-frame accuracy/transport not tested |
| OCR English/Arabic | EasyOCR `ar,en`, enhancement, bounded route, download disabled | **FAIL in Docker:** health `unavailable`, assets absent. Host model files are present. |
| Structured scene descriptions | Enum-constrained Gemini route and Go interval pipeline | Source/tests only; live Go stale; external call not authorized |
| Open-ended Gemini image questions | Current-frame, consent bit, server flag, bounded context and local fallback | **Unavailable:** both live flags false; no real call |
| Proactive alerts | Confirmation/cooldowns/dedup/mute/session cancellation | Unit tests pass; live path blocked. Some alerts depend on automatic cloud scene analysis. |
| Model readiness/error propagation | AI health exposes YOLO/OCR/question/embedding state | Useful but incomplete: scene readiness is omitted; Go health does not probe AI/FFmpeg/WebRTC |
| Memory creation | Meaningful YOLO ≥0.6 and requested OCR create metadata records | Source/tests only; stale Go binary and failed session prevent runtime creation |
| PostgreSQL/local selection | PostgreSQL if pool ready, mode-0600 JSON fallback otherwise | Source/tests pass; DB is ready; live old binary does not report memory mode |
| Migration/pgvector | Idempotent migration service, vector extension and 768-dimension constraint | **PASS:** migration exit 0, pgvector 0.8.7, expected columns/policies present |
| Embedding generation | Consent + server flag + service key, 768 normalized Gemini vectors | **Unavailable:** flags false; external call not tested |
| Vector ranking | pgvector cosine order; strict compatible-model vectors; lexical fallback | Go/Python tests pass; no physical semantic retrieval |
| User isolation | JWT subject → transaction setting → forced RLS | **PASS at DB test level:** two-user transactional RLS test rolls back successfully; no mobile E2E |
| Expiration | `expires_at`, queries hide expired rows, purge on owner save/search | **DEFECT:** no global purge; inactive-user rows can remain physically stored beyond 30 days |
| Deletion | Per-user `DeleteAll` and confirmation dialog | Source/tests only; not runtime-verified |
| Historical retrieval | Data-channel search, top 5, explicit “past observation” wording | Source/tests only; current runtime unavailable |
| Cross-language retrieval | Gemini embeddings intended multilingual; small lexical alias map | **Not genuine without embeddings:** fallback only has a few Arabic bag/backpack aliases |
| Docker Compose | Health-gated AI/DB/migration/backend, loopback port exposure | Processes healthy/config valid, but backend image stale and phone route invalid |
| Service authentication | JWT mobile→Go; separate bearer Go→AI; DB RLS | Tests pass; current device token vs Docker secret not inspected; no successful phone offer |
| Release authentication | None | **Not implemented:** Android debug private config is the only runtime token source |
| Privacy | Metadata-only memory; no raw frame persistence in implemented path | Positive design, but default-on metadata, background scene upload, log retention, and debug credential backup need correction |
| Failure recovery | Stop/dispose exists | No retry, endpoint preflight, reconnect, stage-specific error, or offline voice/location primary path |

## C. Failure matrix

“Verified” means supported by current source, live configuration, live endpoint/device evidence, or a deterministic contract mismatch. It does not mean every downstream effect was physically exercised.

### Verified failures

#### V1 — P0 — Signaling endpoint is unreachable from the phone

- **Symptom/reproduction:** On the TECNO, press **Start Assistant**. Camera opens; after 20 seconds UI shows `Unable to connect`, then `Camera is off`, with the exact `TimeoutException`.
- **Locations:** `mobile/lib/services/webrtc_service.dart:762–773`; `mobile/lib/screens/camera_screen.dart:844–945`; `compose.yml:46–47`.
- **Root cause:** device config uses host LAN `192.168.10.177:8080`; Compose listens only at `127.0.0.1:8080`. No ADB reverse exists, and the config does not use phone loopback.
- **Evidence:** listener is `127.0.0.1:8080`; host loopback TCP test succeeds; host LAN-address TCP test fails; controlled device attempt reproduces exactly 20 seconds; no Go session log.
- **Repair:** use the documented `adb reverse tcp:8080 tcp:8080` plus `http://127.0.0.1:8080/webrtc/offer`, or deliberately expose a secured LAN/HTTPS listener. Add a preflight/diagnostic that rejects a LAN URL when the server is loopback-only.
- **Dependencies/expected result:** matching short-lived JWT and reachable media candidates are still required. Signaling should return HTTP 200 SDP before the 20s deadline.

#### V2 — P0 — Running Go backend is stale relative to Flutter/current source

- **Symptom/reproduction:** call live `/health`; compare response with `HealthResponse` in current source.
- **Locations:** `backend/main.go:15–44`; current assistant/memory handlers in `backend/webrtc.go:419–501`; live binary `/usr/local/bin/mmdb-backend`.
- **Root cause:** backend image created 2026-11-10 14:58Z and reused with `--no-build`; current working tree contains uncommitted protocol additions. AI image is newer (2026-11-11 22:25Z), producing a split deployment.
- **Evidence:** live health omits `database`/`memory`; startup log is old `Starting server on port 8080...`; binary timestamp is Nov 10; current source uses different fields/wording.
- **Repair:** after approval, produce one versioned build from the audited source and verify mobile/backend data-channel contract together. Do not treat container “healthy” as version compatibility.
- **Dependencies/expected result:** source decision/commit and controlled image build. Live health and command protocol should match the installed APK.

#### V3 — P1 — Docker OCR is unavailable

- **Symptom/reproduction:** `GET /health` on AI reports OCR `unavailable`, `assetsPresent:false`, `downloadEnabled:false`.
- **Locations:** `ai-service/ocr_processor.py:24–63`; `ai-service/Dockerfile`; `README.md:240–242`.
- **Root cause:** host EasyOCR assets exist (83,152,330-byte detector and 215,400,714-byte Arabic model), but the Docker container has no model mount/provisioning and runtime downloads are intentionally disabled.
- **Evidence:** AI health response; read-only host asset check.
- **Repair:** explicitly provision/mount the approved model directory read-only into the container with ownership/path aligned to the `mmdb` user, or build a controlled image containing the assets.
- **Expected result:** AI health OCR `available`/`ready`, followed by staged English, Arabic, mixed, low-light, and live-frame tests.

#### V4 — P1 — Open-ended Gemini vision is disabled

- **Symptom:** consent switch cannot produce a real Gemini answer; local YOLO fallback is the only implemented answer path available.
- **Locations:** `backend/assistant_query.go:105–110, 380–394`; `ai-service/question_analyzer.py:24–37`; `compose.yml:19,72`.
- **Root cause:** `MMDB_VLM_ENABLED=false` in both live backend and AI. The presence of a configured key does not enable the feature.
- **Evidence:** live AI health says `questionAnswering.status=disabled`, `enabled=false`, `configured=true`; live container flags false.
- **Repair:** only after privacy/cost approval, enable matching flags in one consistent deployment and test one consented current-frame request. Show server availability before allowing the UI switch.
- **Expected result:** `source=gemini:<model>` only when both consent and provider success are true; otherwise a clearly labelled local answer.

#### V5 — P1 — Semantic embeddings and genuine semantic memory retrieval are disabled

- **Symptom:** semantic switch is unavailable while disconnected and the server would report semantic disabled; no semantic result can be demonstrated.
- **Locations:** `camera_screen.dart:1558–1574`; `backend/memory_service.go:23–83`; `ai-service/embedding_service.py:18–37`; `compose.yml:20,73`.
- **Root cause:** assistant never becomes active; backend and AI `MMDB_EMBEDDINGS_ENABLED` values are false; existing observations have not been embedded.
- **Evidence:** live AI health `embeddings.status=disabled`; both container flags false; UI enable predicate requires active assistant and memory.
- **Repair:** first restore version-matched memory transport and create consented metadata. Then, with approved provider credentials, enable both flags, reconfigure the session, embed new observations, and run multilingual retrieval. Do not relabel lexical results semantic.
- **Expected result:** `memory.configured.semanticServerEnabled=true` and search `mode=semantic` with compatible real vectors.

#### V6 — P1 — Voice/typed conversation is unnecessarily hard-gated on WebRTC

- **Symptom:** no usable voice-first conversation and no assistant speech when camera connection fails.
- **Locations:** `_startVoiceInput` guard at `camera_screen.dart:228–230`; typed input at lines 1329–1347; PTT enable predicate at lines 1253–1258.
- **Root cause:** `_assistantActive` is required before STT, typed submission, location voice command, or question routing. The P0 signaling failure therefore disables the entire conversation layer.
- **Evidence:** source predicates and reproduced inactive session. Google recognition/TTS services are installed and microphone permission is granted, but neither answer pipeline nor answer TTS is reached.
- **Repair:** make voice-first controls primary and stage-aware. Permit local TTS self-test, help, and location independent of camera backend; provide spoken connection errors and a reconnect action. Keep visual questions gated only where a live frame is truly required.
- **Expected result:** a blind user can hear status and use non-camera functions even during backend failure; camera questions become enabled after live-frame readiness.

#### V7 — P1 — Automatic Gemini scene uploads lack per-user consent

- **Symptom:** after a current-source backend rebuild with scene analysis enabled, selected camera JPEGs would be uploaded every interval even if the phone's on-demand cloud switch remains off.
- **Locations:** `backend/scene_pipeline.go:64–114,206–231`; `ai-service/scene_analyzer.py:107–153`; only phone cloud switch at `camera_screen.dart:1396–1411`.
- **Root cause:** scene upload is gated only by operator environment `MMDB_SCENE_ANALYSIS_ENABLED`; no per-session data-channel consent reaches `ScenePipeline`. The phone switch controls only `assistant.ask.allowCloud`.
- **Evidence:** deterministic source path; live backend process flag is true and AI key is configured, though stale Go means uploads are not active now. README line 145 overstates that provider calls require a phone consent switch.
- **Repair:** default scene provider off and require explicit, revocable per-user/session consent before any frame leaves local services. Separate local alert controls from cloud-transfer consent and disclose cadence/provider.
- **Expected result:** zero provider image requests before affirmative phone consent; immediate cancellation when revoked/stopped.

#### V8 — P1 — Visual-memory collection defaults on without affirmative opt-in

- **Symptom:** a successfully connected new session immediately configures metadata memory enabled and starts saving qualifying detections.
- **Locations:** `_memoryEnabled=true`, `camera_screen.dart:45`; `WebRTCService._memoryEnabled=true`, `webrtc_service.dart:508`; automatic save at `backend/memory_service.go:141–175`.
- **Root cause:** metadata retention is opt-out, not opt-in, and the preference is not persisted as a prior informed choice.
- **Evidence:** source defaults and automatic `configureMemory` after data-channel open.
- **Repair:** default off for first use, present a short accessible consent flow, persist the decision securely, and allow live camera/YOLO without retention.
- **Expected result:** no database/local record until user opts in; clear, independently revocable embedding consent.

#### V9 — P1 — “30-day retention” does not guarantee physical deletion

- **Symptom:** expired rows for an inactive user can remain stored indefinitely, despite UI stating 30-day retention.
- **Locations:** UI claim `camera_screen.dart:1543–1545`; deletion only during owner save/search at `backend/memory_store.go:542–543,607–608`; query filters at lines 618 and 654.
- **Root cause:** expiration hides records and opportunistically purges per active owner; there is no global scheduled deletion job.
- **Evidence:** source inspection and schema. `expires_at` index exists, but no worker/cron performs global purge.
- **Repair:** add an auditable server-side purge schedule using a privileged maintenance role, metrics, and tests; align UI wording until guaranteed.
- **Expected result:** expired metadata is physically deleted near the promised window even if the user never returns.

#### V10 — P1 — Production and iOS authentication are not implemented

- **Symptom:** a release/iOS client may have a signaling URL but cannot acquire a bearer token.
- **Locations:** `AuthService.authorizationHeaderAsync`, `auth_service.dart:30–35`; `DevelopmentConfigService._load`, `development_config_service.dart:28–33`; README `122–124`.
- **Root cause:** the only default token path is Android-debug private configuration; no login, refresh, secure token store, or production issuer integration exists.
- **Evidence:** source and documentation explicitly state the gap.
- **Repair:** integrate a real identity provider/token exchange, platform secure storage, refresh/revocation, HTTPS, and user-bound claims before release/iOS claims.
- **Expected result:** release clients authenticate without developer files or embedded secrets.

#### V11 — P2 — Main screen is overloaded and nested-scroll dependent

- **Symptom:** user sees a control-heavy technical dashboard rather than a voice-first assistant.
- **Locations:** `_buildAssistantControls`, `camera_screen.dart:1592–1617`; 330px constrained nested scroll at lines 1666–1669.
- **Root cause:** detection, voice, OCR, memory, location, language, mute, cloud, deletion, settings, and diagnostics are all on the primary camera screen (roughly 18 interactive controls).
- **Evidence:** widget tree and user observation.
- **Repair:** primary screen should expose one Start/Stop state, one large Ask/Interrupt control, concise spoken status, and optional quick Read Text. Move memory, cloud, language, diagnostics, permissions, and destructive actions into accessible settings/details.
- **Expected result:** primary journey is discoverable without scrolling through technical switches.

#### V12 — P1 — Accessibility is partial, not a blind-first workflow

- **Symptom:** major recovery and navigation depend on finding visual controls in a nested scroll; `Camera is off`/connection error are not automatically spoken.
- **Locations:** only voice status/transcript/answer live regions at `camera_screen.dart:1243–1249,1275–1298`; main status/error at lines 1639–1643 and 1678–1684 have no live semantics; camera preview lines 1645–1661 has no useful semantic role.
- **Root cause:** default Material semantics were added around a visually designed dashboard, without focus order, spoken startup/recovery, heading semantics, or backend-independent voice entry.
- **Evidence:** source audit. Human TalkBack traversal was not performed, so no stronger runtime claim is made.
- **Repair:** define a simple semantic order, headings, state/value/hint text, assertive but non-repeating connection announcements, focus movement to recovery, preview exclusion/description, and large stable targets; test with TalkBack and screen off where appropriate.
- **Expected result:** full start–ask–hear–recover path can be completed without sight.

#### V13 — P2 — Language, mute, alert, cloud, and memory preferences are not persisted

- **Symptom:** all controls reset when the widget/app restarts; “saved settings” cannot be audited because there are none.
- **Locations:** state defaults at `camera_screen.dart:41–46,63`; no preferences/storage dependency or persistence call exists.
- **Root cause:** settings are widget-local/session-local only.
- **Evidence:** repository-wide search found no SharedPreferences or equivalent settings store.
- **Repair:** persist non-secret user choices with versioned defaults; keep cloud/memory consent separately auditable and revocable; do not silently default prior users into collection.
- **Expected result:** predictable restart behavior and truthful current mute/language/consent state.

#### V14 — P2 — Launch modes permit incompatible network/runtime combinations

- **Symptom:** Docker is running, while the app was provisioned with a LAN URL that cannot reach Docker. The supported native launcher cannot start while Docker owns ports 8000/8080.
- **Locations:** `tools/start_mmdb_dev.ps1:220–236,506–507,634–649`; `tools/run_flutter_dev.ps1:28–31`; README `90–124,199–235`.
- **Root cause:** two modes exist without a single Docker-to-device orchestration/validation path. The lower runner accepts any absolute HTTP URL and assumes its caller handled reachability.
- **Evidence:** current config differs from the documented reversed-loopback URL; no ADB reverse; Docker owns both ports; stale images were explicitly started `--no-build` per docs.
- **Repair:** select and label one demo mode. For native mode, stop conflicting services and use the one-command launcher. For Docker, add an explicit, version-checking device launcher that creates/verifies reverse, provisions a matching token, and validates the exact endpoint before opening camera.
- **Expected result:** one command produces a version-matched reachable session or fails early with a precise stage.

#### V15 — P2 — Debug bearer configuration can outlive the launcher and app backups are enabled

- **Symptom:** app-private config containing the short-lived token remains on the current device after the launcher is no longer attached.
- **Locations:** `MainActivity.kt:32–44`; `tools/run_flutter_dev.ps1:123–128,202–205`; Android package flags show `ALLOW_BACKUP`.
- **Root cause:** cleanup is in runner `finally`; interrupted/manual provisioning can leave the file until expiry. Manifest does not disable backup for this development credential.
- **Evidence:** file exists mode 0600 and app is debuggable/backup-enabled. No token content was read.
- **Repair:** exclude credential file from backup, clear on expiry/startup/logout, keep lifetimes short, and move production tokens to platform-backed secure storage.
- **Expected result:** no recoverable stale development bearer after session end.

#### V16 — P2 — Health and logging cannot prove or localize the complete workflow

- **Symptom:** all containers appear healthy while the primary workflow is unusable; auth rejection versus no contact is not logged; AI health omits scene readiness.
- **Locations:** `backend/main.go:29–46`; no request log in `requireAuthentication`; `ai-service/main.py:163–183` omits scene component; object names are printed at `backend/ai_pipeline.go:316–327`.
- **Root cause:** health is process/component-local, lacks build/version and dependency contract information, and signaling has no sanitized stage/correlation logging. Meanwhile logs may retain environmental object labels.
- **Evidence:** green Docker state, stale Go response, and empty offer/session logs during failure.
- **Repair:** add build/protocol version, dependency readiness, sanitized correlation/stage logs, and privacy-aware structured logging without scene content or credentials.
- **Expected result:** health detects version skew; one connection attempt can be traced as pre-auth/auth/SDP/ICE/data/video without exposing private data.

#### V17 — P2 — Non-semantic cross-language memory retrieval is extremely limited

- **Symptom:** Arabic queries generally cannot retrieve English YOLO summaries when embeddings are off.
- **Locations:** `memoryTokens`, `backend/memory_store.go:344–384`.
- **Root cause:** lexical search matches tokens exactly and contains only a small bag/backpack Arabic alias set.
- **Evidence:** source. Semantic service is disabled, so the intended multilingual path is unavailable.
- **Repair:** keep the fallback honestly labelled; add a bounded bilingual object taxonomy/query normalization or use approved multilingual embeddings. Add Arabic↔English retrieval fixtures.
- **Expected result:** controlled bilingual queries retrieve the same user-owned observation with an explicit search mode.

#### V18 — P2 — Failure recovery exposes raw exceptions and offers no retry path

- **Symptom:** user sees a Dart `TimeoutException` and must infer how to recover.
- **Locations:** `camera_screen.dart:934–944`; `_displayError`, lines 216–219; `webrtc_service.dart:813–816`.
- **Root cause:** stage information is collapsed into `error.toString()`; there is no endpoint preflight, retry/backoff, “check connection” action, or spoken guidance.
- **Evidence:** reproduced UI/log text and source.
- **Repair:** map failures to safe stage-specific messages (configuration, auth, signaling HTTP, SDP, ICE, data channel), preserve a diagnostic code, add one controlled retry, and speak the failure for TalkBack/voice-first use.
- **Expected result:** actionable recovery without technical stack text.

### Suspected next-stage failures (not counted as verified)

#### H1 — P1 — Docker ICE/media likely cannot reach the backend container

- **Hypothesis/evidence:** live Go container address is `172.18.0.4`; only TCP 8080 is published to host loopback; no UDP range is published; both peers have empty ICE server lists. A phone cannot normally route directly to the Docker bridge address. This stage is currently unreachable, so no ICE failure was physically observed.
- **Locations:** `backend/runtime_config.go:35–52`; `mobile/lib/services/webrtc_service.dart:555–570`; `compose.yml:46–47,75–77`.
- **Test/repair:** after V1/V2, capture sanitized candidates and ICE states. Use a deliberate Pion NAT/UDP range plus firewall rules or a managed TURN service; do not assume ADB TCP reverse transports WebRTC UDP.

#### H2 — P1 — Current device JWT may not match Docker issuer/audience/signing secret

- **Hypothesis/evidence:** the device file was manually provisioned with the non-documented LAN URL. The token and private `.env` were deliberately not inspected, so matching cannot be proven. If mismatched, the next response will be HTTP 401 after network repair.
- **Locations:** `backend/auth.go:33–110`; `tools/generate_dev_token.py:31–48`.
- **Test/repair:** generate a new short-lived token through one approved launcher using the exact running backend configuration; verify only status/error code, never print the bearer.

#### H3 — P1 — Old Go will ignore current memory/assistant commands after a connection

- **Hypothesis/evidence:** committed old `webrtc.go` understands only OCR, while current Flutter immediately sends `memory.configure` and waits 10 seconds. The live binary strongly matches the old source, but the binary was not reverse-engineered, so the expected 10-second post-connect timeout is not labelled physically verified.
- **Locations:** `mobile/lib/services/webrtc_service.dart:808–812,911–940`; current versus HEAD `backend/webrtc.go` diff.
- **Test/repair:** deploy a version-matched build and assert a correlated `memory.configured` response before declaring connection ready.

## D. Architecture and integration findings

1. **The current failure is before ICE.** The exact 20-second future is the HTTP POST timeout at `webrtc_service.dart:773`. The 15-second ICE-gathering and data-channel waits are different durations. Camera/offer preparation succeeded; no HTTP response arrived.
2. **Docker “up” is not an end-to-end condition.** Health checks are loopback-local and do not test the physical phone, JWT, SDP, UDP ICE, data channel, FFmpeg, a live AI request, or TTS.
3. **Deployment units are version-skewed.** New Flutter and AI code is paired with an old Go binary. There is no build/protocol version handshake.
4. **Voice is coupled to the most failure-prone subsystem.** STT, typed input, and voice location are placed behind a WebRTC/video session even where not technically necessary.
5. **One data channel multiplexes detections, scene, OCR, assistant, and memory.** This is workable, but session readiness currently includes a new memory handshake that old peers do not know. Protocol negotiation/version capability discovery is missing.
6. **There are two materially different development architectures.** The historically successful native launcher uses host Go/Python, an ADB reverse, a fresh in-memory secret set, and host OCR assets. Current Docker mode uses persistent `.env`, bridge networking, loopback port publication, a DB, and separately built images. Results from one cannot be reported as proof of the other.
7. **The provider architecture is fragmented by consent semantics.** On-demand questions and text embeddings have phone consent bits; automatic scene images have only an operator feature flag.
8. **Backend answer behavior is bounded when current source is actually deployed.** Local answers refuse behind-camera and path-safety claims, use fresh detections, and label evidence. This is a positive implementation finding, not current runtime proof.

## E. Security and privacy

### Positive controls verified in source/tests

- Mobile JWT and backend-to-AI token are separate.
- JWT verification restricts algorithm to HS256, uses constant-time signature comparison, validates UUID subject/expiry/issuer/audience, and rate-limits offers.
- The debug token file is app-private mode 0600 and is not passed as a Dart define or process argument.
- AI endpoints require the service bearer token; test coverage passes.
- PostgreSQL application access uses `mmdb_app`, a transaction-local user setting, and forced RLS. The two-user test passed and rolled back.
- Raw camera images are not stored by the implemented memory path. Location retrieval is not uploaded by `LocationService`.
- Provider errors are bounded and do not echo credentials or images.

### Required corrections

- Fix V7 (automatic scene-provider consent) before deploying current source with scene enabled.
- Fix V8/V9 (memory opt-in and actual deletion) before calling retention privacy-preserving.
- Fix V10/V15 (production identity, secure storage, backup exclusion, stale debug file cleanup).
- Debug cleartext HTTP is enabled in `android/app/src/debug/AndroidManifest.xml`; release Flutter requires HTTPS unless explicitly overridden, but Go only requires HTTPS when its environment flag is set. Production must make HTTPS mandatory on both sides and use an authenticated TLS endpoint.
- Current Go logs object names, which can reveal environmental context. Adopt privacy-minimized structured logs and retention controls.
- Do not expose the current loopback service to LAN merely to fix V1 without also addressing TLS, firewall scope, JWT provisioning, and WebRTC media ports/TURN.

## F. Accessibility review

The app has useful foundations—large Material buttons, text labels, a live voice-status region, live transcript/answer regions, bilingual strings, and proactive alert coordination—but it is not yet blind-first.

Major visual dependencies and redesign requirements:

| Current interaction | Accessibility problem | Required redesign |
|---|---|---|
| Find Start at bottom after camera/controls | Primary action follows a dense nested control area | Put Start/Stop first in semantic order; optionally auto-focus and speak readiness |
| Interpret `Camera is off` plus raw error | Neither explains the failed stage audibly | Speak one concise status and expose a labelled retry/help action |
| Scroll a 330px panel containing five feature panels | High TalkBack traversal cost and unstable discovery | Primary screen: status, Ask/Interrupt, Read Text; settings in separate route |
| PTT disabled until WebRTC connects | User cannot ask why it failed or use voice location | Keep help/status/location voice commands available independently |
| Detection chips/door/path text | Primarily visual, rapidly changing, not a controlled semantic summary | Suppress noisy nodes; offer one user-requested summary and carefully throttled alerts |
| Language/mute/cloud/memory switches | Technical terms and consent mixed into main task | Accessible settings with plain-language consequences, current value, and confirmation |
| Exact coordinates | Often not useful to a blind user without place context | Keep coordinates for privacy/offline use, but clearly say no place name and offer approved map handoff if desired |
| Clear memory | Standard dialog is usable but buried | Put under Privacy/Data with record count/status and a clear confirmation announcement |

Required human tests: full TalkBack focus order; exploration by touch; switch/heading/state announcements; error/retry focus; keyboard interaction; dynamic live-region repetition; 200% font/display scaling; English and Arabic directionality; use with the screen obscured; and confirmation that routine alerts do not interrupt explicit answers.

## G. Prioritized repair order

1. **Restore one coherent development runtime without changing product behavior.** Choose the historically successful native launcher for the first recovery demonstration, or deliberately repair Docker as a separate track. Do not mix Docker services with a manually provisioned LAN URL.
2. **Fix the exact signaling route.** Verify the selected service owns port 8080; create and verify ADB reverse; provision `127.0.0.1` URL and a matching short-lived JWT; add endpoint preflight. Expected first milestone: HTTP 200 SDP.
3. **Eliminate backend/mobile version skew.** Commit/review the intended current source, build one traceable Go artifact after authorization, add protocol/build version to health and the data-channel handshake, and reject incompatible peers early.
4. **Verify media before AI.** Prove SDP answer, ICE connected, data channel open, video track received, VP8 keyframe, and FFmpeg frames in that order. For Docker, resolve H1 with an explicit UDP/TURN design.
5. **Restore the local core journey.** With Gemini/scene/embeddings off: camera → Go → FFmpeg → YOLO → Flutter; typed local question → labelled local answer; Stop/restart. This isolates provider issues.
6. **Restore voice with a human present.** Test TTS self-test first, then English STT, final transcript submission, local answer delivery, audible playback, interruption, media volume/routing, and mic/TTS focus. Test Arabic locale and voice separately; install language assets only with user approval.
7. **Provision OCR into the selected runtime.** Mount/copy approved EasyOCR assets; verify health; stage controlled English, Arabic, mixed, low-light, and live text.
8. **Repair consent and retention before enabling cloud/background features.** Default memory off, add per-user scene consent, persist preferences, add global expiry purge, and align disclosures.
9. **Prove memory without semantic claims.** Create a meaningful live observation, restart with the same identity, retrieve via text/label, verify user isolation and deletion.
10. **Only then test external Gemini features.** With explicit authorization and consent, run one current-frame question and one multilingual embedding retrieval; record provider model, latency, failure behavior, cost/privacy settings, and evidence label.
11. **Redesign the main screen and complete TalkBack testing.** Make voice/status primary and move diagnostics/settings out of the camera journey.
12. **Production hardening:** real identity provider, secure storage, mandatory HTTPS, TURN, release signing, backup rules, structured privacy-safe telemetry, iOS device validation, and network-loss recovery.

## H. Remaining blockers and required human/external involvement

- A person beside the TECNO must confirm whether English and Arabic TTS are actually audible, intelligible, correctly routed, and at a usable volume.
- A person must speak controlled English and Arabic phrases and confirm recognition accuracy. The installed service does not prove installed locale support; historical reports say Arabic recognition was absent.
- TalkBack navigation and screen-obscured workflow require a human accessibility test.
- YOLO and OCR accuracy require staged, consented visual targets and ground truth. Model readiness/unit tests are not accuracy tests.
- No Gemini question, scene, or embedding request can be verified without explicit authorization, approved provider privacy/cost settings, feature flags, and user consent.
- Current device JWT compatibility cannot be checked without replacing it through an approved provisioning flow; credentials were intentionally not inspected.
- Docker ICE requires network design and a post-signaling candidate test.
- iOS requires a physical device, production-capable authentication, signing, and reachable HTTPS/TURN infrastructure.
- Wi-Fi loss/recovery, Bluetooth/headset routing, phone-call interruptions, and background/foreground behavior were not exercised.

## I. Exact test evidence

### Executed during this audit

| Check | Result | Exact evidence/limitation |
|---|---|---|
| Git status/history/diff | **PASS (inspection)** | HEAD `d89dc23`; large pre-existing dirty tree; uncommitted additions identified; no reset/revert |
| ADB device | **PASS** | TECNO KF8, Android 11, connected; app process running |
| Android permissions | **PASS** | Camera, microphone, fine/coarse location granted |
| Device speech services | **PASS (availability only)** | Google TTS and Google recognition services installed/enabled; not audible/locale proof |
| Media state | **PASS (limited)** | music stream not muted; observed volume nonzero; no human audibility proof |
| Controlled Start attempt | **FAIL** | camera opened; exact 20s signaling timeout; camera disposed; no microphone used |
| Host socket path | **FAIL for configured address** | `127.0.0.1:8080` succeeds; `192.168.10.177:8080` fails; listener is loopback-only |
| Backend health | **FAIL against current source contract** | HTTP 200 but only old `status/service` fields, proving stale runtime |
| AI health | **PARTIAL** | YOLO ready; OCR unavailable; questions disabled; embeddings disabled |
| Docker Compose config | **PASS** | `docker compose config --quiet` exit 0; no secret output |
| Docker services | **PARTIAL** | DB/AI/Go healthy; migration exited 0; does not prove E2E |
| FFmpeg dependency | **PASS (availability only)** | FFmpeg 5.1.9 present in backend container; no live decode this run |
| PostgreSQL schema/pgvector | **PASS** | vector 0.8.7; expected columns and four RLS policies |
| RLS test | **PASS** | two users inserted in transaction; `mmdb_app` saw one and could not insert for the other; rollback completed |
| Flutter analysis | **PASS** | `flutter analyze --no-pub`, no issues |
| Flutter tests | **PASS** | 33 tests |
| Go tests | **PASS** | `go test ./...` |
| Go vet | **PASS** | `go vet ./...` |
| Python tests | **PASS** | project `.venv`: 19 tests; expected missing-model test logs a handled initialization error |
| Python Ruff | **PASS** | all checks passed |
| System Python test attempt | **SUPERSEDED/TOOLING ERROR** | lacked FastAPI/OpenCV; rerun in the correct existing project `.venv` passed. Not an app failure. |
| Container Python tests | **NOT TESTED** | stale image excludes `test_*.py`; no files or dependencies were copied/installed |
| Real Gemini | **NOT TESTED** | explicitly prohibited without authorization; no call made |
| English/Arabic audible TTS | **BLOCKED — HUMAN** | engine presence and callbacks are insufficient |
| English/Arabic live STT | **BLOCKED — HUMAN** | session is also backend-gated |
| TalkBack | **BLOCKED — HUMAN** | source review only |
| Live YOLO accuracy | **BLOCKED** | no frame crossed signaling; no staged ground truth |
| Live OCR accuracy | **BLOCKED/FAIL readiness** | container assets absent |
| Live memory create/restart/retrieve/delete | **BLOCKED** | failed session + stale backend |
| Semantic multilingual retrieval | **BLOCKED** | embeddings disabled and external call unauthorized |
| ICE/data channel/video/FFmpeg | **NOT REACHED** | signaling transport failed first |

## Recent-change/regression attribution

- Commit `d89dc23` (2026-11-10) added authentication, Docker/security work, and the committed backend currently represented by the old image.
- Since 2026-11-11, the working tree accumulated roughly 3,170 added/384 removed tracked lines plus many untracked files. The largest changes are `camera_screen.dart`, `webrtc_service.dart`, `speech_service.dart`, and new assistant/memory/scene services/tests/scripts.
- A stash marker `pre-mmdb-integration-2026-11-11` records an earlier partial working state, but the current changes remain uncommitted. Git cannot reliably attribute those changes to a person or atomic change, so this report does not invent authorship.
- The strongest regression mechanism is deployment skew: the mobile/current protocol was expanded without replacing the Nov 10 Go image. The current app-private URL also deviates from the documented reverse/loopback workflow.
- The UI bloat, default-on metadata memory, and scene-consent gap were introduced in the uncommitted integration layer. Exact author/individual edit attribution is unknown.
- Historical reports that marked the native one-command camera/YOLO/OCR path PASS describe a different runtime. They do not contradict the current controlled failure; they show that the native reversed-loopback path previously worked. Historical TTS callbacks also do not satisfy the required human audible confirmation.

## Final assessment

MMDB Vision contains substantial implementations and useful safety constraints, but the currently installed/deployed system is not an integrated product. The immediate failure is a deterministic signaling-address mismatch. Fixing only that address is insufficient: the Go artifact must be version-matched, Docker media reachability must be proven, OCR assets must be provisioned, and consent/accessibility defects must be resolved before semantic memory or Gemini features can be honestly demonstrated.
