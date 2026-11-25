# MMDB Vision — final acceptance matrix

Updated 2026-11-25 by Claude at commit `2336bfc` (`ai/claude-core`).

Evidence levels, strongest first:

- **Device** — observed on the TECNO KF8 with an APK from the stated commit.
- **Device (old)** — observed on the TECNO KF8 with an earlier build, recorded
  in `BEAST_MODE_PROGRESS.md`; not repeated on the current build.
- **Host** — automated test, isolated container or host measurement.
- **Code** — implemented, no execution evidence.
- **Open** — not done or failed. **Blocked** — needs something unavailable.

A feature is accepted only at **Device** level for phone behaviour. Host
evidence never closes a device row.

## 1. Arabic hands-free

| Requirement | Level | Evidence / gap |
| --- | --- | --- |
| Arabic start phrases recognized (`ابدأ/شغّل/بلّش المساعد`) | Host | Command parser tests. Acoustic recognition **Open**: no Arabic speaker or Arabic test audio |
| Noise does not start the assistant | Host | Real Whisper noise transcripts (no prompt) are non-activating: Flutter test plus container probe (`afa7b63`) |
| Silent Arabic wake turn re-arms | Host | Classifier tests (`26aaa4d`). Device **Open** |
| Arabic stop (`وقف/سكّر المساعد`) releases resources | Host | Parser tests; resource release itself is Device-verified via tap |
| Arabic answers with Arabic TTS | Host | Language-policy and TTS tests. Device **Open** |
| Arabic interruption (`وقف الحكي`, `اسكت`) | Device (old) | Owner confirmed interruption working on the `690b7bd` build |
| Lebanese follow-ups (`وين`, `شو مكتوب`, `عيد الجواب`) | Host | Codex tests (`210a68f`) |

## 2. English control and microphone recovery

| Requirement | Level | Evidence / gap |
| --- | --- | --- |
| Idle wake listening is active and announced truthfully | **Device** | `cfb8079`: label matches RecordActivityMonitor; stable for 3.5 min |
| Start via button → camera/WebRTC live | **Device** | `2336bfc`: connected, ~30 VP8 FPS in, detections out |
| Stop via button releases camera and re-arms wake | **Device** | Camera DISCONNECT ≤1 s; wake label returns |
| Spoken “Start Assistant” / “Stop the assistant” | Device (old) / Host | Earlier builds; not spoken on current build |
| Transient recognizer errors re-arm, bounded | Host | `2336bfc` budget plus classifier tests. 19:49 idle stall **not reproduced** |
| No unprompted starts | **Open** | Three unexplained sessions; not reproduced on a controlled relaunch |

## 3. Interruption and cancellation

| Requirement | Level | Evidence / gap |
| --- | --- | --- |
| Spoken interruption stops TTS; stale audio never resumes | Device (old) | Owner confirmation, `690b7bd` build; generation-safe tests |
| Non-echo barge-in replaces answer | Host | Barge-in policy tests |

## 4. YOLO-grounded answers

| Requirement | Level | Evidence / gap |
| --- | --- | --- |
| Live detections reach the phone | **Device** | Backend “Sent N detections to Flutter” during the `2336bfc` session |
| Detection latency stays bounded during speech | Host | Fixed only with `MMDB_AI_CPUS=8` (p95 1.9 s); at the current 4 CPUs, median 10.6 s and timeouts. Live stack **not yet updated** |
| Spoken grounded answer within 10 s freshness | Device (old) / Host | Go regression test (`690b7bd`); not spoken on current build |

## 5. WebRTC and camera

| Requirement | Level | Evidence / gap |
| --- | --- | --- |
| Session establish/teardown | **Device** | Repeated start/stop on `2336bfc` |
| Isolated backend/AI preflight | Host | `test_core_fallback.ps1` passed at `2336bfc` |
| Network-loss recovery 1/2/4/8 s | **Open** | Not exercised this session |

## 6–8. Protected photos, semantic memory, GPS, dashboard

| Requirement | Level | Evidence / gap |
| --- | --- | --- |
| Protected image save/view/delete in Flutter and React | Host | PostgreSQL integration (earlier). Device **Open**: snapshot consent is off on the phone |
| Semantic recall EN/AR | Host | E5 + pgvector integration (earlier). Device **Open** |
| Fresh opt-in GPS tag and deletion | Host | Round-trip tests (earlier). Device **Open** |
| Dashboard health/live/memories/export | Host | 13 tests + build at identical sources; `/api/v1/system` now 401 without auth, i.e. route present on the live backend |

## 9–10. Mobile UX, build and release

| Requirement | Level | Evidence / gap |
| --- | --- | --- |
| Flutter analyze/tests | Host | 150 pass at `2336bfc` |
| Fresh arm64 APK | **Device** | SHA-256 `9F2DD8D1…FC4AB5FE`, installed |
| TalkBack, 200% text, battery, CPU/RAM | **Open** | Needs a person at the device |
| Live stack at current code | **Blocked** | Needs owner approval to rebuild `ai-service` and `backend` |
| iOS, production TLS/TURN/identity | **Blocked** | Unchanged |

## Release decision

**Not a release candidate yet.** Required before RC:

1. Owner-approved AI/backend refresh with `MMDB_AI_CPUS=8`.
2. A person runs the Arabic voice checklist and the full TECNO checklist on
   the `2336bfc` APK (or later).
3. No unexplained automatic starts during a quiet 15-minute idle run.
