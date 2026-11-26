# MMDB Vision — AI engineer handoff

Authoritative hand-over between the AI engineers (OpenAI Codex and Claude
Code). Read with [`FINAL_ACCEPTANCE_MATRIX.md`](FINAL_ACCEPTANCE_MATRIX.md).
Git history, source and test evidence take precedence over chat summaries.

## Update — 2026-11-26 (fourth round: double speech, Link a caregiver, permissions, memories)

Commits on `ai/claude-core` after `4ab9a9d`: speech fix, link codes and
permissions (backend + `db/init/004_link_permissions.sql`, applied to the
live database; additive, 179 memories still there), phone "Link a
caregiver" and dashboard caregiver code, live linking smoke script, memory
recall phrases and guide, developer fall simulation, Lebanese answer style,
Arabic sign normalisation.

- **Double voice fixed in code**: once natural-voice (ElevenLabs) audio was
  handed to the player, a later player error no longer falls back to phone
  TTS (that replayed the same answer in a second voice). Each voice turn is
  spoken at most once. Not yet verified by ear on the TECNO.
- **Start/stop cue** says one phrase in the interface language only.
- **Link a caregiver (ربط مرافق)** in More, next to SOS. Both directions:
  user code → dashboard "Link a person", or caregiver code (dashboard "Or
  give the person your code") → phone (typed or dictated). The user always
  approves on an approval page that names the caregiver and e-mail; Reject
  is there too. Seven permissions, all off by default (SOS pre-selected on
  the approval page): approximate location, live location, SOS alerts,
  calls, activity, memories, photos. Per-account wrong-code limit.
  Design and API: `docs/ACCOUNTS_AND_CAREGIVERS.md`.
- **Caregivers see only what is shared**: presence needs "activity";
  last-known location is rounded to ~1 km; memories and redacted
  thumbnails only with those permissions.
- **Memories**: "بتتذكر…", "ورجيني آخر صورة حفظتها", "وين كنت لما شفت…",
  "What did you see earlier?", "Do you remember…" now search memories;
  "Show my saved photos" opens My Memories, which has a bilingual guide and
  labels records without a photo.
- **Fall**: developer-only simulation (sends nothing, dials nothing).
- **Answers**: prompts ask for natural Lebanese Arabic (MSA if asked in
  MSA), starting with the answer, usually two short sentences.
- **Signs**: Persian letter/digit forms from OCR normalised; synthetic set
  now 198 images.

Phone not reachable over adb at the end of this round (wireless debugging
port changed), so the new build is **not installed** on the TECNO. The
debug APK compiles. Reconnect with Developer options → Wireless debugging
and run `tools/run_docker_flutter_dev.ps1 -DeviceId <ip:port>`.

Not done: wake-word reliability measurements and Arabic latency profiling
(need the phone and the owner's voice), door-state accuracy (no labelled
door photos; door state stays a cautious description, never a safety
claim), real Arabic sign photos, two-person call test.

## Update — 2026-11-26 (third round: accounts, caregivers, SOS, calls, fall check)

Commits on `ai/claude-core`: `894d6e5` (backend accounts), `418b566`
(dashboard), `e8e3d04` (mobile), `2466bf8` (live smoke script), `c513b6a`
(signs), `2f54fcc` (fall check). Design and security notes:
`docs/ACCOUNTS_AND_CAREGIVERS.md`.

- **Accounts** for blind users and caregivers (bcrypt, session-bound
  tokens, lockout, one-time recovery code, password change ends other
  sessions). Schema `db/init/003_accounts.sql` was applied to the live
  database (additive; existing tables untouched; 179 memories still there).
  `mmdb_app` reaches account data only through permission-checking
  functions.
- **The phone no longer opens the shared development identity by
  itself.** It starts on a sign-in screen (Arabic first). In test builds a
  "Developer session" button keeps the old development identity and its
  existing memories. A new account starts with no memories; moving the
  owner's existing memories to their account would need a one-off,
  owner-approved data change that has not been done.
- **Caregiver linking**: user-issued 8-character code, caregiver redeems
  it, user approves on the phone, with separate location and call
  permissions; either side can remove it.
- **Dashboard**: password sign-in / sign-up / recovery; caregiver console
  (online, assistant active, live/recent/stale location on an OpenStreetMap
  tile map, SOS acknowledge/resolve, voice-call request); account page
  (profile, password, recovery code, devices, invitations and
  permissions). The development session moved under "Developer options".
- **Phone**: account and caregivers screen, presence heartbeat every 30 s,
  location only while a caregiver is allowed to see it, SOS also raises a
  backend alert and announces the acknowledgement, incoming call with
  Accept/Decline and an audio-only WebRTC call (the assistant hands over the
  microphone and restarts after).
- **Start/stop cue** (owner request): rising chime + "المساعد اشتغل /
  Assistant started", falling chime + "المساعد وقف / Assistant stopped".
- **Signs**: added no pedestrians / ممنوع مرور المشاة, room numbers and
  arrow/word directions. Photo dataset workflow: `docs/sign_photos/`.
- **Experimental fall check** (off by default): accelerometer through an
  Android event channel; asks first, alerts caregivers on "I need help" or
  no answer in 30 s; never calls emergency services.

Not implemented this round: known-person face recognition (no consented
enrolment data, no validated embedding model; stays disabled), TURN server
for calls outside the local network, email/SMS-based password reset.

Still needing the owner on the phone: barge-in replacement-question
accuracy, ten start/stop cycles, sign-in and caregiver flows, SOS,
a real caregiver call, signs on real photographs, ElevenLabs by ear.

## Update — 2026-11-26 (second round: interruption, routing, signs, SOS)

Snapshot of the previous state: branch `working-base` at `0887c8f`.
Commits on `ai/claude-core`: `db47d7f`, `34f98b6`, `bf662e2` (+ format).

- **Barge-in rewritten** (`mobile/lib/services/barge_in_listener.dart`).
  During playback the phone streams echo-cancelled audio
  (`voiceCommunication` source, no AGC). A 20 ms level detector compares
  each frame with the 90th percentile of the last 2 s of echo (+10 dB,
  floor −42 dBFS, 10 of 15 loud frames). On trigger, playback stops at once
  (Flutter TTS and ElevenLabs), the utterance is recorded with 0.6 s
  pre-roll until 700 ms of silence, gain-normalised, transcribed once, and
  the echoed start of the answer is stripped before the text is handled as
  a stop command or new question. Measured on the TECNO: echo after
  cancellation −55 to −70 dBFS. The owner confirmed interruption now stops
  speech; the first replacement questions were mis-transcribed (quiet
  audio), which the gain normalisation addresses — **not yet re-verified
  by voice**.
- **Question router** (`backend/intent_router.go`): time/date (server
  clock, `MMDB_TIMEZONE`, Levantine month names), weather (Open-Meteo, no
  key; the phone attaches a location rounded to ~1 km only to weather
  questions; 10 min cache, 20 calls/min; "won't guess" on failure),
  emergency guidance (never calls), text-only general questions via
  Gemini (`/vision/general-question`, gated by
  `MMDB_TEXT_QUESTIONS_ENABLED`, enabled in the local `.env`; no image or
  location sent), and walking questions. Everything else stays visual.
- **Walking questions** (`backend/walking_answer.go`): fresh detections
  plus the door/wall/stairs YOLOE search; names obstacles ahead and to the
  sides; never says the path is safe.
- **Important signs** (`backend/sign_alerts.go`): background OCR every 4 s
  (own guard, never pauses YOLO, skipped during questions/explicit OCR),
  normalised Arabic/English phrase rules, two readings within 15 s to
  confirm, per-sign cooldown (30 s–5 min, phone setting). The phone speaks
  them only when no conversation is in progress. Text signs only; not
  comprehensive or safety-certified.
- **OCR bug fixed**: PaddleOCR's binary fallback received a one-channel
  image and crashed the request whenever the first pass read nothing.
- **Manual SOS** (`emergency_service.dart`): button in More and voice
  (SOS / emergency / طوارئ / النجدة / وقعت); spoken 5 s countdown with
  Cancel, then the SMS composer to the caregiver number (Settings) with a
  map link; dialer for caregiver or Red Cross 140. No CALL_PHONE/SEND_SMS
  permission: the user presses Call/Send. Caregiver number is not stored
  in the repository.

Not implemented: caregiver accounts/linking, caregiver acknowledgement,
two-way audio, fall detection, known-person face recognition (left out:
no consented enrolment data or validated model this round).

## Update — 2026-11-26 (owner's device findings, ElevenLabs, UX)

| Commit | Change | Evidence |
| --- | --- | --- |
| `860e19c` | **Restart bug**: an alert or typed question stopped the question recogniser silently, leaving "listening" with no microphone owner, so re-arming was skipped until an unrelated reset (Settings). Re-arm when no recogniser runs + `HandsFreeWatchdog`; recorders no longer pause forever on audio focus; barge-in uses 2.5 s windows and finds stop words beside the echoed answer; "assistant stop" / "المساعد وقف" recognised; WebRTC keeps 540x960 | TECNO: 10 consecutive start/stop cycles (camera released, wake re-armed ~1 s each, traced), background/return re-arms; typed question re-arms; preview ~30 fps (p95 50 ms) with 540x960 at the server (was 270x480) |
| `b2013d6` | Protected-media volume was root-owned: backend could not save protected images or the voice usage counter. Dockerfile fix; live empty volume re-owned | Usage file now written; volume had 0 files |
| `e7796eb` | ElevenLabs via backend only: `/api/v1/voices`, `/api/v1/profile` (RLS `assistant_profiles`, migration `db/init/002_…` applied additively to the live DB), gender default pairing, manual override, speed/style, response cache; Flutter Settings voice panel; playback stop no longer hangs | Male → Matilda, Female → Brian on the TECNO, stored per account; sample played 3.4 s (mixer frame count); Arabic answer 0.88 s, cache hit 0.2 s |
| `8ef8bd0` | Doors/walls/stairs via local YOLOE-26n on general and structure questions | TECNO: "I can see a chair in the center. There appears to be a door ahead." |

**ElevenLabs key:** authenticates and synthesises, but lacks `voices_read`
and `user_read`, so voices cannot be listed. Catalog voices are ElevenLabs
premade voices verified by synthesis with this key (Whisper CER 0.00–0.07 on
short MSA/Lebanese sentences): Matilda (female), Brian (male), River
(neutral), Daniel (male). Config lives only in the Git-ignored `.env`
(`ELEVENLABS_VOICE_CATALOG`, key copied from the live `.env`, never printed).
Characters used in testing: about 450 (224 voice selection + backend tests).

**YOLO measurement:** COCO128 YOLO11n mAP50 0.620 at 270 px vs 0.680 at
540 px (imgsz 640); imgsz 768 did not help (0.604 / 0.662).

**Still needs a person:** spoken barge-in ("stop" during an answer), voice
"assistant stop" timing, Arabic hands-free questions, natural-voice
listening quality, wall-only scenes.

Running images: backend `981d4b9a…` (code `8ef8bd0`), ai-service unchanged
`dd84ee69…`. Phone: profile APK from the working tree at `8ef8bd0`.

## Earlier state — 2026-11-25 (Claude, release-stabilisation session)

| Item | Value |
| --- | --- |
| Active owner | Claude Code, worktree `MMDB-Claude`, branch `ai/claude-core` |
| Release scope | Owner brief of 2026-11-25: Arabic voice first; specialised hazard models removed; general YOLO only |
| Codex checkpoint incorporated | `210a68f` (`ai/codex-voice`), fast-forward |
| Integration branch | `beast-mode-upgrade` **not touched**; its worktree has separate uncommitted changes |
| Running Docker stack | ai-service `dd84ee69…` (code `de9eba7`), backend `3c7fde51…` (code `87bbfe7`), dashboard `09e0919b…` (`2f0ced3`), database unchanged since 2026-11-10; 179 memories intact |

## Release-scope changes (commits after `fd0d4ae`)

| Commit | Change | Evidence |
| --- | --- | --- |
| `65a0525` | Pothole, traffic-sign and road-segmentation models and relative depth are off unless `MMDB_SPECIALIZED_PERCEPTION_ENABLED` / `MMDB_DEPTH_ENABLED` are `true`; mobile hazard/sign speech gated off | Python + Flutter tests |
| `6eb6bbb` | Phone runs an AOT **profile** build (debuggable, dev bridge via `--dart-define=MMDB_LOCAL_DEVICE_TESTING=true`); launcher `-BuildMode profile` default | TECNO: preview 22.2 → 28–29 FPS, p95 frame gap 215 → 50–66 ms |
| `0d90399` | Whisper: clip-sized encoder window + greedy decoding (`MMDB_WHISPER_FAST_DECODING`) | 24 FLEURS Arabic clips: median 6.0 → 2.85 s, max 9.0 → 3.8 s, CER 0.117 → 0.132 |
| `659b599` | Whisper model copied once to container-local `/tmp` | Model load 1.2–1.4 s → 0.17 s per request |
| `1f5eab2` | Local answers: Arabic/English labels for all 80 COCO classes, counts, “possibly/ربما” below 0.55, yes/no presence questions, unsupported-class and spatial-relation honesty | 7 Go tests |
| `025978f` | Arabic punctuation (؟ ، ؛) broke command matching (“شو مكتوب؟”, “فيك تعيد؟”) and barge-in echo detection | Regression tests fail without the fix |
| `b2a10fa` | Arabic interface + RTL for the assistant journey; **Arabic idle-wake stall fixed** (phone-recogniser fallback without Arabic pack killed Whisper wake) | TECNO: reproduced, then 10 wake turns/3 min with re-arm |
| `9963195` | Main screen shows why hands-free stopped | Flutter tests |
| `de9eba7` | Hidden pages no longer rebuilt during a live session | TECNO: 29.5–30 FPS, max frame gap 67 ms, 0 gaps over 100 ms |
| `2f0ced3` | Dashboard nginx re-resolves the backend (no 502 after redeploy) | 401 before/after backend restart |
| `87bbfe7` | Semantic memory: query expansion, 0.80 cut-off, object guard | Calibration 20/20 top-1; pgvector integration 0.8065 |
| `181fa63` | `.gitattributes`: LF for `*.sh`/`*.sql` (CRLF broke fresh DB init) | Throwaway DB initialised |

Earlier this session (see git log `31cf7c8..fd0d4ae`): Whisper wake prompt
removed (it invented start commands from noise), depth input 392, AI CPU knob,
Arabic/Android recogniser error classification, bounded retry budget, idle
microphone label.

## Measured evidence summary

- **General YOLO (COCO128):** YOLO11n mAP50 0.668 full / 0.620 at 270 px vs
  YOLO26n 0.650 / 0.607 → YOLO11n stays default.
- **Arabic TTS on TECNO:** Google TTS embedded offline voice
  `ar-xa-x-arz`; playback starts ~0.36 s after request.
- **Whisper auto language** costs a second encoder pass (~2×). Arabic users
  should select Arabic (fast path).
- **AI CPU contention:** at 4 CPUs speech + perception throttled 897/960
  cgroup periods; with hazard/depth now off, perception is general YOLO only
  (~65 ms/frame). `MMDB_AI_CPUS=8` is set for the local deployment.
- **Phone recogniser:** Google speech recogniser on the TECNO has **no Arabic
  pack**; Arabic relies on Whisper. Installing Google's offline Arabic pack
  would restore the backup path but is not required.

## Deployment

**Live transcription after deployment:** Arabic 5.4–6.6 s clips 1.47 s
median / 1.69 s max end to end through `/api/v1/transcriptions`; English
command 0.87 s; automatic language ~2.9 s.

**Dashboard sign-in:** the browser's “Continue on this computer” is disabled
because neither `.env` sets `MMDB_DEVELOPMENT_MODE=true`. Claude's attempt to
enable it was blocked by the permission system as an authentication change;
the owner must decide. All dashboard APIs were verified with a short-lived
development token.

Images are built from this worktree with the live project name so named
volumes are reused:

```powershell
docker compose -p mmdb-vision -f compose.yml build ai-service backend
docker compose -p mmdb-vision -f compose.yml up -d --no-deps ai-service backend
```

This worktree's Git-ignored `.env` is a copy of the live `.env` plus
`MMDB_MODEL_DIR` (the `MMDB Project/ai-service` model folder, identical to the
running mount) and `MMDB_AI_CPUS=8`. Never commit it. The 2026-11-25 AI image
build stalled for 47 min in a PaddlePaddle download on a slow link; the hung
pip step was killed and the build restarted (cached layers reused).

Phone install (TECNO at `192.168.10.217:<port>`):

```powershell
.\tools\run_docker_flutter_dev.ps1 -DeviceId "192.168.10.217:41991"
```

If “Unable to connect” appears after the phone's wireless ADB reconnects,
re-run `adb -s <device> reverse tcp:8080 tcp:8080` (the reverse tunnel is
per-transport).

## Environment notes for this worktree

`mobile/assets` and `ai-service/models` are junctions to the `MMDB Project`
copies; `ai-service/.venv` is a junction to `MMDB-Codex/ai-service/.venv`;
`yolo11n.pt` and the YuNet ONNX are hard links. All are Git-ignored.

## Outstanding work and how to continue

0. Existing 179 memories have no embeddings, photos or GPS (saved
   metadata-only); semantic search uses text matching for them.
1. **Human acoustic acceptance (blocker):** a person must speak the Arabic
   checklist on the TECNO. Nothing spoken by a human has been verified on the
   current build; room audio has only exercised wake re-arming.
2. Verify the refreshed AI/backend containers on device: Arabic local answers,
   Whisper latency, detection latency during speech.
3. Photo, memory and GPS scenarios need the owner's explicit consent toggles
   on the phone; not exercised this session.
4. Semantic margin is thin (related min 0.800 vs threshold 0.80); collect
   real saved observations and re-calibrate if recall misses appear.
5. Developer guidance strings still mention `tools/start_mmdb_dev.ps1`.

## Safety record

No Docker volume, database row, model asset or protected image was deleted.
Throwaway containers used `--rm`, read-only mounts and alternate ports. One
hung build step (pip) was killed inside BuildKit; no service container was
affected. External downloads: FLEURS Arabic test audio (CC-BY-4.0) into the
scratch directory. An attempted `edge-tts` voice generator was removed
unused because it relies on an unofficial key.
