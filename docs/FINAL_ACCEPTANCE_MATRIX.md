# MMDB Vision — final acceptance matrix

Updated 2026-11-25 by Claude at `ai/claude-core` `181fa63`, against the
release brief of 2026-11-25 (Arabic voice first; specialised hazard models
removed).

**Status values:** PASS (evidence shown), FAIL, BLOCKED (needs something not
available), NOT TESTED. “Device” means the TECNO KF8 with the profile APK
built from `de9eba7` (mobile code unchanged since). “Live stack” means the
running Docker services listed in `AI_HANDOFF.md`. Room audio is ambient
speech/noise near the phone, not a test person.

## 2026-11-26 fourth round

| Area | Item | Status | Evidence |
| --- | --- | --- | --- |
| Speech | No second voice after natural-voice playback; one playback per turn | PASS (unit) | `natural_speech_output_provider_test.dart`; ten questions on the TECNO NOT TESTED |
| Speech | Start/stop phrase in one language | PASS (unit) | `assistant_cue_test.dart`; by ear NOT TESTED |
| Linking | Flow A: user code → dashboard → approve | PASS (live API) | `tools/smoke_linking.py` steps 3–5 |
| Linking | Flow B: caregiver code → phone → approve | PASS (live API + widget) | smoke step 11; `link_caregiver_test.dart` |
| Linking | Identity shown before approval; never automatic | PASS | smoke step 5; widget test (approval page names e-mail) |
| Linking | Reject; reused, wrong, malformed, cancelled codes | PASS (live API) | smoke steps 12–13 |
| Linking | Expired codes; single use; role checks | PASS (SQL) | `db/tests/link_permissions_test.sql` |
| Linking | Wrong-code limit per account (429) | PASS (live API + SQL) | smoke; SQL test |
| Permissions | Minimum by default; location revoke immediate; unlink removes all | PASS (live API) | smoke steps 5, 8–10 |
| Permissions | Approximate vs live location | PASS (SQL + live API) | 33.89 vs 33.89381 |
| Permissions | Cross-account: stranger, other user, memories without permission | PASS (live API + Go) | smoke step 14; `TestCaregiverCodeReverseLinkRejectAndPermissions` |
| Dashboard | Caregiver code panel; only shared details shown | PASS (component) | `LinkPerson.test.tsx`; not opened by a person |
| Phone | Link a caregiver screen on the TECNO with TalkBack | NOT TESTED | build not installed (adb disconnected) |
| Memories | Recall phrases (5 Arabic, 3 English) route to memory | PASS (unit) | `memory_recall_phrases_test.dart` |
| Memories | Guide, saved-vs-live text, no fake photos | PASS (widget) | `memory_gallery_view_test.dart`; on phone NOT TESTED |
| Memories | Caregiver shared memories with real data | NOT TESTED | needs a linked account with saved memories |
| Fall | Simulation never alerts or dials; real prompt never dials by itself | PASS (unit) | `fall_detector_test.dart` (`fallFollowUp`) |
| Fall | Simulation on the phone | NOT TESTED | build not installed |
| Signs | Synthetic 198 images (Arabic, English, mixed, rooms, arrows, non-signs) | 184 correct, 0 false alarms, 0 wrong kind | misses: 12 cluttered, 1 dark, 1 tilted |
| Signs | Room numbers (30 images) | 24 exact, 2 wrong number, 4 no reading | wrong: dark “105”→“10”, “٢٠٤”→“٢٤” |
| Signs | Real Arabic photographs | BLOCKED | no photos yet (`docs/sign_photos/`) |
| Doors | Door state accuracy | NOT TESTED | no labelled photos; never used to call a path safe (`walking_answer.go`) |
| Voice | Wake-word hit/miss/false-activation rates, Arabic latency profile | NOT TESTED | needs the phone and the owner's voice |
| Answers | Lebanese, direct, short style in prompts | PASS (unit, prompt content) | `test_question_analyzer.py`; quality by ear NOT TESTED |
| Automated | Go, Flutter (217), dashboard (19), SQL, ai-service prompt tests | PASS | run on 2026-11-26 |

## 2026-11-26 third round

| Area | Item | Status | Evidence |
| --- | --- | --- | --- |
| Accounts | Signup, login, logout, password change, recovery, lockout | PASS (unit + live) | `accounts_test.go`; `tools/smoke_accounts.py` against the live stack, 26/26 |
| Accounts | Database isolation (no direct table access, stranger, revoked link) | PASS | `db/tests/accounts_test.sql` (rolled back) |
| Accounts | Browser session cookie only, same-origin | PASS (unit) | `TestBrowserSignupNeedsSameOriginAndGetsCookie` |
| Accounts | Phone sign-in screen on a fresh install; no silent dev identity | PASS (widget) + seen on TECNO | `widget_test.dart`; screenshot of sign-in screen on the TECNO |
| Accounts | Sign-in / sign-up on the phone by the owner | NOT TESTED | |
| Caregiver | Invite → accept → approve → permissions → revoke | PASS (unit + live) | handler tests, smoke script |
| Caregiver | Dashboard console, map, SOS acknowledge | PASS (component tests) | `Accounts.test.tsx`; not yet opened by a person |
| Location | Stored only while shared; deleted on revoke | PASS (SQL + live) | smoke script |
| Location | Phone heartbeat sends location only with permission | PASS (unit) | `account_service_test.dart` |
| SOS | Backend alert, caregiver notified count, acknowledgement | PASS (live API) | smoke script; phone flow NOT TESTED |
| Calls | Consent before connection, audio-only, stranger blocked | PASS (unit) | `TestCaregiverCallNeedsLinkAndUserConsent` |
| Calls | Real two-way audio phone ↔ browser | NOT TESTED | needs a second person at the dashboard |
| Cue | Start/stop chime + Arabic and English phrase | PASS (unit) | `assistant_cue_test.dart`; by ear NOT TESTED |
| Signs | Synthetic, 162 images incl. no pedestrians, rooms, arrows | 152 correct, 0 false alarms, 0 wrong kind | misses: 9 cluttered, 1 tilted room number |
| Signs | Arrow direction read by OCR | WEAK | arrows survived OCR in 2 of 12 images; a direction is announced only when actually read |
| Signs | Room number accuracy | 11/12 exact | one dark image read “105” as “10” (a wrong number is possible) |
| Signs | Real photographs | BLOCKED | awaiting owner photos, see `docs/sign_photos/README.md` |
| Fall check | Detector on synthetic traces (fall vs walking, sitting, pick-up) | PASS (unit) | `fall_detector_test.dart`; real-world NOT VALIDATED, stays experimental and off by default |
| Known people | Face recognition | NOT IMPLEMENTED | disabled: no consented enrolment data or validated model |
| Interruption | Replacement question understood | NOT RE-TESTED | needs the owner's voice on the TECNO |
| Automated | Go, Flutter (205), dashboard (16) suites | PASS | run on 2026-11-26 |

## 2026-11-26 second round

| Area | Item | Status | Evidence |
| --- | --- | --- | --- |
| Interruption | Speech stops when the user talks over it | PASS (owner, by voice) | Owner report; TECNO trace `bargein speech detected` → playback stopped |
| Interruption | Replacement question understood | FAIL → fix pending verification | First runs transcribed garbled text; gain normalisation added after |
| Interruption | Echo level after cancellation | MEASURED | −55 to −70 dBFS during TTS on the TECNO |
| Interruption | Unit tests (detector, policy, cancellation) | PASS | 191 Flutter tests |
| Routing | Intent classification EN/AR (26 cases) | PASS | `intent_router_test.go` |
| Weather | Live provider reachable from backend | PASS | Open-Meteo returned Beirut conditions |
| Weather | Spoken weather on the phone | NOT TESTED | Needs a voice/typed question on the TECNO |
| Time/date | Beirut clock, Arabic month names | PASS (unit) | `TestTimeDateAnswerUsesBeirutClock` |
| General | Text-only Gemini, wrong-language rejection | PASS (unit) | `test_general_question.py`; live call NOT TESTED |
| Walking | Obstacles named, never "safe" | PASS (unit) | `TestWalkingAnswer...` |
| OCR | Synthetic signs, 138 images, 6 conditions | MEASURED | CER: clean 0.04, small 0.02, dark 0.05, tilt 0.02, blur 0.06, clutter 0.39; median 1.5–2.0 s |
| Signs | Classification on those readings | 130/138 correct, 0 false alarms, 0 wrong kind | 8 misses, all cluttered scenes |
| Signs | Real photographs | BLOCKED | Awaiting the owner's labelled photos (`tools/evaluate_sign_ocr.py --photos`) |
| Signs | Spoken announcement on the phone | NOT TESTED | |
| OCR | Binary fallback crash | FIXED | Regression test fails on old code, passes on new |
| SOS | Countdown, cancel, composer, dialer | PASS (unit) | `emergency_service_test.dart`; device NOT TESTED; no call placed |
| Caregiver | Accounts, linking, acknowledgement, audio | NOT IMPLEMENTED | |
| Fall detection | | NOT IMPLEMENTED | |
| Known people | Face recognition | NOT IMPLEMENTED | No consented data; stays disabled |
| ElevenLabs | Arabic/English playback by ear | NOT TESTED | |

## 2026-11-26 additions (device findings round)

| Area | Item | Status | Evidence |
| --- | --- | --- | --- |
| Restart | Start → Stop → Start without navigation, 10 cycles | PASS (button) | TECNO traced: camera released, wake re-armed ~1 s every cycle |
| Restart | Re-arm after backgrounding | PASS | TECNO: paused stop, wake mic back in 1 s |
| Restart | Voice start/stop cycles | NOT TESTED | Needs a person speaking |
| Hands-free | No stuck "listening" after alert/typed question | PASS | Device re-arm after typed questions; watchdog tests |
| Interrupt | Stop during an answer | NOT TESTED (spoken) / PASS (logic) | 2.5 s barge-in windows observed; residual stop-word tests |
| Voice | "assistant stop" / "المساعد وقف" | PASS (parser) | `barge_in_stop_test.dart` |
| ElevenLabs | Key stays server-side | PASS | Voices/profile responses tested; no key in Flutter |
| ElevenLabs | Male→female, female→male default, manual override | PASS | TECNO Settings + DB row; Go/Flutter tests |
| ElevenLabs | Playback reaches phone | PASS | Sample 3.4 s rendered by the mixer |
| ElevenLabs | Arabic naturalness by ear | NOT TESTED | Whisper CER proxy only |
| ElevenLabs | Voice listing | BLOCKED | Key lacks `voices_read` |
| Vision | Objects beyond people | PASS | TECNO: bottles, vase, chair answers |
| Vision | Door / wall | PASS (door, device) / NOT TESTED (wall-only) | "There appears to be a door ahead." |
| Camera | Preview smoothness with 540x960 analysis | PASS | ~30 fps, p95 50 ms |
| Storage | Protected-media volume writable | PASS | Usage file written |

## Release acceptance scenario (owner's 14 steps)

| # | Step | Status | Evidence / gap |
| --- | --- | --- | --- |
| 1 | Launch MMDB Vision | PASS | Device: cold launch, Arabic UI, wake armed |
| 2 | Activate by Arabic voice | NOT TESTED | Needs a person to say “ابدأ المساعد”. Parser PASS for all brief phrases; Arabic wake stays armed (10 Whisper turns/3 min, no false start) |
| 3 | Smooth live camera preview | PASS | Device: 29.5–30 FPS, p95 frame gap 50 ms, max 67 ms, 0 gaps over 100 ms (5 windows) |
| 4 | Ask what is in front | NOT TESTED (spoken) | Live stack: Arabic transcription 1.47 s median (end to end); local answer logic Go-tested |
| 5 | Accurate Arabic spoken answer | NOT TESTED (spoken) | Arabic TTS device PASS (offline `ar-xa` voice, 0.36 s to playback); Arabic answer text Go-tested |
| 6 | Second question hands-free | NOT TESTED | Needs a person |
| 7 | Second relevant Arabic answer | NOT TESTED | Needs a person |
| 8 | Interrupt speech | NOT TESTED (current build) | Owner confirmed on the `690b7bd` build; Arabic echo regression fixed in `025978f` |
| 9 | Read visible text aloud | NOT TESTED | Routing PASS (“اقرألي المكتوب”, “شو مكتوب؟”); OCR service healthy |
| 10 | Stop by Arabic voice | NOT TESTED (voice) / PASS (button) | Arabic Stop button released the camera; voice phrases parser-tested incl. “طفي المساعد” |
| 11 | Restart | PASS (button) | Device: repeated start/stop cycles |
| 12 | Save observation with consent | BLOCKED | Requires the owner to enable memory/photo/GPS consent on the phone |
| 13 | Retrieve saved memory | BLOCKED (device) / PASS (integration) | pgvector integration with real E5: Arabic query → English memory 0.8065 |
| 14 | View observation in app and dashboard | BLOCKED | Dashboard loopback sign-in is off (see below); APIs PASS with a dev token |

## Feature matrix

| Area | Item | Status | Evidence |
| --- | --- | --- | --- |
| Scope | Specialist hazard/sign/segmentation models off | PASS | Live `/health`: hazard, traffic-sign, ground-segmentation `disabled`; depth `disabled` |
| Scope | No hazard speech | PASS | `AlertConfig.specializedHazardSpeech=false`; test proves silence |
| Arabic | Command routing for all brief phrases | PASS | `release_arabic_commands_test.dart` |
| Arabic | Arabic punctuation in commands/echo | PASS | Regression test fails without fix |
| Arabic | Idle wake survives missing phone language pack | PASS | Device: reproduced stall, then 10 turns re-armed |
| Arabic | Arabic UI + RTL | PASS | Device accessibility dump |
| Arabic | Arabic TTS | PASS | Device logcat, offline Google voice |
| Speech | Whisper latency | PASS | Live: Arabic 1.47 s median / 1.69 s max (5.4–6.6 s clips); English command 0.87 s |
| Speech | Whisper accuracy trade-off | PASS (measured) | 24 FLEURS clips CER 0.117 → 0.132 |
| Speech | Noise does not start assistant | PASS (host) | No wake prompt; noise transcripts non-activating |
| Speech | Retries bounded | PASS | `VoiceRetryBudget` tests |
| Vision | General YOLO model choice | PASS | COCO128: YOLO11n mAP50 0.668 / 0.620 at 270 px > YOLO26n |
| Vision | Local answers honest (counts, uncertainty, unsupported classes) | PASS | Go tests |
| Vision | Detection latency during speech | PASS (replica) | 8 CPUs: no frame over 10 s; live AI now general YOLO only |
| Camera | Preview smoothness | PASS | Device SurfaceFlinger timings |
| Memory | Unrelated memories not recalled | PASS | Calibration 20/20 top-1; guard tests |
| Memory | Existing 179 memories have vectors | FAIL (data) | All saved metadata-only earlier; search falls back to text for them |
| Photos | Protected image save/view/delete | PASS (integration) / BLOCKED (device) | pgvector integration incl. JPEG; phone consent off |
| GPS | Location tag and deletion | PASS (integration) / BLOCKED (device) | Integration round trip |
| Dashboard | APIs (system, live, settings, memories, search, conversations) | PASS | Live via proxy with dev token |
| Dashboard | Proxy after backend redeploy | PASS | 401 before and after backend restart |
| Dashboard | Loopback browser sign-in | BLOCKED | `MMDB_DEVELOPMENT_MODE` not set in `.env`; enabling it needs owner approval |
| Dashboard | Browser UI workflows | NOT TESTED | Blocked by sign-in |
| Release | Fresh APK installed | PASS | Profile APK from `de9eba7` on TECNO |
| Release | Automated gates | PASS | Python 61, Go (unit + pgvector integration), Flutter 159, dashboard 13 + build, isolated audit |
| Release | TalkBack walk-through, battery/CPU | NOT TESTED | Needs a person |
| Release | iOS, production TLS/identity | BLOCKED | Unchanged |

## Release decision

**Release candidate for human acceptance, not yet accepted.** Automated,
integration and device-level (non-spoken) checks pass. Remaining before
submission:

1. A person performs steps 2, 4–10 on the TECNO in Arabic (then English).
2. Owner enables consent and runs steps 12–14.
3. Owner decides on dashboard loopback sign-in (`MMDB_DEVELOPMENT_MODE=true`
   with `MMDB_DEV_USER_ID` = this machine's development user) or uses the
   Advanced token path.
