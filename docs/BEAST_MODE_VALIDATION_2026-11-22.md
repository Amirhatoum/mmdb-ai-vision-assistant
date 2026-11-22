# MMDB Vision Beast Mode validation — 2026-11-22

Branch: `beast-mode-upgrade`

Status: **computer-side implementation validated; final product acceptance is
not complete**.

The remaining gates require an unlocked TECNO KF8 and an authorized controlled
refresh of the preserved backend application container. This report does not
convert host, simulated, typed, or prerecorded evidence into physical-device
success.

## Validated source and artifact

- Unified lifecycle checkpoint: `4346457` (`feat: add unified application lifecycle`).
- Persistent mobile preferences checkpoint: `e2a8558`
  (`feat: persist mobile privacy preferences`).
- No mobile source changed after the APK build.
- arm64 debug APK: `mobile/build/app/outputs/flutter-apk/app-debug.apk`.
- Size: 157,536,816 bytes.
- SHA-256:
  `5FF13E5CDF3785FB92EFDAA53FAA2374FACC88DDD7C48F5E115C6EE7D51F339B`.

## Final automated gate

| Area | Evidence | Result |
| --- | --- | --- |
| Unified command | PowerShell AST parse; real `status`, filtered `logs`, host-only `start`; `start/stop/restart -WhatIf` | Pass; stale live backend is correctly rejected |
| Flutter | `flutter analyze`; `flutter test` | Pass; 128 tests |
| Android | `flutter build apk --debug --target-platform android-arm64` | Pass; artifact above |
| Go | `go test ./...`; `go vet ./...`; `go build ./...` | Pass |
| Python | Ruff; source `py_compile`; `unittest discover` | Pass; 51 tests |
| Dashboard | TypeScript; Vitest; Vite production build | Pass; 13 tests |
| Runtime dependency audit | `npm audit --omit=dev --audit-level=high` | Pass; zero production vulnerabilities |
| Compose | Render validation and host prerequisite validation | Pass |
| Isolated core | Dynamic alternate-port AI/backend fallback, authenticated mobile preflight, secret-log scan | Pass |
| PostgreSQL | Fresh PostgreSQL 17 + pgvector 0.8.7; migration repeated twice; rollback-only RLS script | Pass |
| PostgreSQL integration | Protected JPEG, metadata-only memory, semantic search, location round trip/deletion, image-only deletion, full deletion, conversation persistence, owner isolation | Pass |

The final PostgreSQL container used tmpfs storage and was removed. The protected
AI/backend/database containers remained running and healthy with unchanged full
IDs:

- AI: `70c401efc87d7541e775f7fa5b6401adcf7be141bd118a492657b635b5db135b`
- backend: `616b3dfa4b5072956edb0b1842481e99dd1d27e0ba2c8be967892331db0dee89`
- database: `44e9cc6e9bd522475f3226edfbd48f289ba74f29cd546f9ee596e4ecc642afda`

## Integration reconciliation

| Required path | Evidence | Status |
| --- | --- | --- |
| Flutter → Go → Python | Authenticated WebRTC/data-channel implementation, protocol preflight, earlier physical camera transport, current isolated AI/backend preflight | Computer-side pass; latest phone run open |
| Camera → anonymization → persistent image | Five real-image YuNet/person qualification cases; returned bytes persisted/read/deleted through PostgreSQL | Pass |
| Observation → embedding → pgvector | Pinned local multilingual E5 endpoint generated document vectors persisted by Go | Pass |
| Semantic query → record → spoken answer | Arabic query retrieved the English record at score 0.7724; answer/TTS policies are tested | Host pass; real phone audio open |
| Location → memory → recall | Fresh-coordinate validation, PostgreSQL round trip, location-aware answer and independent deletion | Host pass; physical GPS open |
| Arabic speech → Arabic answer → Arabic TTS | Recorded Whisper measurement plus language-policy/TTS/barge-in tests | Computer-side pass; acoustic phone acceptance open |
| Shared Flutter/dashboard gallery | Authenticated APIs, owner isolation, thumbnail/full media, independent delete controls and both UI test suites | Source/API pass; preserved live backend migration open |

## Performance evidence

These are host measurements, not TECNO measurements unless explicitly stated.

| Operation | Result |
| --- | --- |
| Sherpa English keyword inference | Start 23.37 ms median; Stop 21.21 ms; negative phrase 46.34 ms; 83.39 MiB process RSS |
| Whisper Small Q8_0 Arabic sample | 4,450.58 ms median; RTF 0.3515; 550.5 MiB peak RSS; WER 0.2143 on one FLEURS sample |
| YOLO11n labeled image loop | 65.2 ms median; 428.0 MiB peak RSS |
| Pothole specialist | 72.5 ms warm median; 411.0 MiB peak RSS |
| Road/sidewalk semantic model | 61.6 ms warm median; 426.8 MiB peak RSS |
| YOLOE explicit search | 6,244 ms first load; 47.6 ms warm median; 746.1 MiB peak RSS |
| Depth Anything V2 Small | 924.8 ms median; 734.4 MiB peak RSS |
| PaddleOCR | 924 ms Arabic median; 960–1,151 ms mixed; 2,203 ms English; 580.3 MiB peak RSS |
| Privacy processor | 63.8–110.4 ms warm over five real qualification images |
| Protected JPEG + PostgreSQL persistence | 11.57 ms median over five final-source runs (9.33–12.36 ms) |
| pgvector semantic search | 6.81 ms median over five final-source runs (6.25–9.55 ms) |

Wake-to-ready, end-of-speech-to-answer, real TTS interruption, Android CPU/RAM,
and 15-minute battery impact still require the physical checklist. No device
performance claim is made from the host numbers.

## Changed-file ledger

Relative to audited baseline `d1d902c`, Git reports 192 tracked paths: 129
added, 63 modified and none removed. Counts by area are:

| Area | Paths |
| --- | ---: |
| Mobile | 61 |
| AI service | 35 |
| Backend | 31 |
| Dashboard | 24 |
| Tools | 19 |
| Documentation | 11 |
| CI | 3 |
| Database | 2 |
| Root configuration/Compose/README/launcher | 6 |

The exact reproducible manifest is:

```powershell
git diff --name-status d1d902c..HEAD
```

Model assets, `.env`, private media, generated APK/build trees, datasets and
local virtual environments remain Git-ignored. No tracked file was removed in
this upgrade range.

## Checkpoint summary

- `727b1e9`: bilingual foreground voice pipeline.
- `5110e50`: accessible mobile navigation.
- `3ea8bb9`: local semantic memory pipeline.
- `8b2b71a`: protected-memory image validation.
- `b17d309`: opt-in location-tagged memories.
- `c2a7991`: shared protected-memory galleries.
- `c282239`: secure local dashboard sessions.
- `ceee39a`: dashboard privacy management.
- `e2a8558`: persistent mobile privacy preferences.
- `4346457`: unified application lifecycle.

Use `git log --oneline --reverse d1d902c..HEAD` for the complete checkpoint
chain.

## Known failures and open acceptance items

- The protected backend container is healthy but predates the authenticated
  dashboard API. Direct and dashboard-proxied `/api/v1/system` both return 404.
  `mmdb.ps1 status` reports the mismatch and `start` exits nonzero. The explicit
  `-RecreateApplication` migration was not run because protected container
  identities had to remain unchanged.
- The unlocked TECNO KF8 checklist has not been executed against the final APK.
  Arabic dialect/noise behavior, acoustic echo, interruption latency, real GPS,
  TalkBack gallery use, persisted-setting reconnect, and battery/RAM remain
  open.
- No current iOS device evidence exists.
- Production identity, TLS/TURN, signing and secret-manager configuration are
  unavailable.
- ElevenLabs/Gemini paid-provider calls remain unexecuted without approval and
  credentials; local fallbacks are the validated default.
- The YOLOE encoder and Cityscapes-derived semantic asset are research or
  non-commercial and require replacement or relicensing for commercial use.
- Windows Go has CGO disabled, so the Linux CI race gate is not reproduced
  locally.
- Flutter reports future Kotlin-plugin migration warnings for `flutter_tts`,
  `flutter_webrtc` and `record_android`.

## Acceptance decision

Do not label the entire application finished. Computer-side priorities 1–10
have implementation and substantial integration evidence, but the definition
of done still requires the physical protocol in
`TECNO_KF8_BEAST_MODE_ACCEPTANCE.md` and a controlled current backend/dashboard
migration followed by live proxy validation.
