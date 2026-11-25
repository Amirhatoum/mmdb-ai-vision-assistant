# MMDB Vision — AI engineer handoff

This file is the authoritative hand-over between the AI engineers working on
MMDB Vision (OpenAI Codex and Claude Code). Read it together with
[`FINAL_ACCEPTANCE_MATRIX.md`](FINAL_ACCEPTANCE_MATRIX.md). Git history,
source and test evidence take precedence over any chat summary.

## Current state — 2026-11-25, Claude session

| Item | Value |
| --- | --- |
| Active owner | Claude Code (worktree `MMDB-Claude`) |
| Branch | `ai/claude-core` |
| Latest validated commit | `2336bfc` — see `git log --oneline 31cf7c8..ai/claude-core` |
| Codex checkpoint incorporated | `210a68f` on `ai/codex-voice` (fast-forward, no conflicts) |
| Integration branch | `beast-mode-upgrade` **not touched**; its worktree has separate uncommitted changes that still need review |
| Latest device APK | built from `2336bfc`, arm64 debug, 182,162,129 bytes, SHA-256 `9F2DD8D154CDDD75E7D644A0C21C4666D571ECA4EDADE3E517171722FC4AB5FE` |
| Live Docker stack | untouched; AI/backend containers still run code **older than `210a68f`** |

### Commits since the shared baseline `31cf7c8`

| Commit | Author | Summary |
| --- | --- | --- |
| `210a68f` | Codex (committed by Claude after review) | Speech-context header Flutter → Go → Python; Whisper→phone wake retry; 12 s utterance cap; 8 s phone-fallback start timeout; Lebanese phrases |
| `afa7b63` | Claude | Removes the Whisper wake `--prompt` (it invented start phrases from noise) |
| `162fde1` | Claude | Depth input capped at 392 (`MMDB_DEPTH_INPUT_SIZE`); Compose `MMDB_AI_CPUS` knob |
| `26aaa4d` | Claude | Arabic no-speech/“not installed” messages classified correctly |
| `cfb8079` | Claude | Status announces “Microphone listening for Start Assistant” during idle wake |
| `2336bfc` | Claude | Bounded retry budget; Android `error_client`/`error_audio`/`error_server*` transient. Its message corrects the causal claim in `26aaa4d` |

## How Codex resumes safely

1. In `MMDB-Codex`, confirm `git status` is clean and the branch is
   `ai/codex-voice` at `210a68f` or later.
2. `git merge --ff-only ai/claude-core` (Claude's branch descends directly from
   `210a68f`). If Codex committed more work meanwhile, use a normal
   `git merge ai/claude-core` and resolve conflicts preserving both sides'
   tests; `camera_screen.dart` is the likeliest conflict.
3. Run the gates below. Do not force-push or reset either branch.

## Takeover review of Codex's uncommitted work

Codex left 15 modified tracked files and no untracked files. Claude reviewed
every hunk: no secrets, no generated artifacts (`artifacts/` holding the APK is
now Git-ignored), `git diff --check` clean. Independently re-run before
committing: `flutter analyze` + 139 tests, `go vet/build/test`, Ruff + 53
Python tests. Codex's reported numbers matched.

One Codex change was **reverted on evidence** (`afa7b63`). The wake context
passed a whisper.cpp `--prompt` listing start phrases. A probe in a throwaway
container from the AI image (pinned Small Q8_0) produced, from audio with no
speech: white noise → `افتح المساعد`, `شغّل المساعد`; clicks/tones →
`بلّش المساعد`; English → `Activate assistant.` That would start the camera on
footsteps or music in Arabic/automatic mode. On the Windows host the Arabic
prompt was also mangled to `?`. The header plumbing is kept; wake and question
turns now decode identically.

## Environment notes for this worktree

Model/runtime files are Git-ignored and shared, not copied:

- `mobile/assets` and `ai-service/models` are directory junctions to the
  `MMDB Project` copies (Codex uses symlinks to the same place).
- `ai-service/.venv` is a junction to `MMDB-Codex/ai-service/.venv`;
  `yolo11n.pt` and the YuNet ONNX are hard links to the `MMDB Project` copies.
- `.env` is a local Git-ignored copy of the live stack's `.env` so phone tokens
  match the running backend. Never commit or quote it.
- `dashboard/node_modules` is absent here; dashboard gates were run in
  `MMDB-Codex/dashboard` whose dashboard sources are identical to `2336bfc`.

## Test evidence at `2336bfc`

| Gate | Result |
| --- | --- |
| Flutter | `flutter analyze` clean; **150** tests pass |
| Python | Ruff clean; **55** tests pass |
| Go | `go vet`, `go build`, `go test -count=1` pass |
| Dashboard | TypeScript, **13** Vitest tests, Vite build pass (identical sources) |
| Compose | renders with and without `MMDB_AI_CPUS=8` |
| Isolated integration | `tools/test_core_fallback.ps1` on random free ports from `2336bfc`: passed; preflight compatible; no generated credentials in logs |

Not run: `mmdb.ps1 test` as a whole (equivalent gates were run individually),
the PostgreSQL integration suite, and Linux race tests.

## Physical-device evidence (TECNO KF8, wireless ADB `192.168.10.217:41991`)

App language preference on the device is **English**, hands-free on.
Everything below was driven by ADB taps and accessibility dumps; **no human
spoke to the phone** and the phone cannot hear this host's speakers.

Verified on device:

- Build from `2336bfc` installs and provisions via
  `tools/run_docker_flutter_dev.ps1 -DeviceId 192.168.10.217:41991`.
- Start Assistant → WebRTC connected, ~30 VP8 FPS received, FFmpeg ~2 FPS,
  detections sent to Flutter. Stop → camera `DISCONNECT` within ~1 s, data
  channel closed, wake listening re-armed.
- Idle status now reads “Microphone listening for Start Assistant” while
  Android `RecordActivityMonitor` shows the app recording; stable for 3.5 min.

Observed but not explained:

- 19:49 idle stall (English mode): one 14 s recording, one Whisper call, then
  wake never re-armed until relaunch. `2336bfc` addresses the most likely
  cause (unclassified Android recognizer codes on the Whisper→phone handoff)
  but it was **not reproduced** acoustically.
- Three ~50 s camera sessions began ~20 s after app launches (19:52, 19:53,
  19:55) with no tap from Claude. A controlled relaunch did not reproduce it;
  the notification shade opened at 19:54:59, suggesting a person at the phone.
  If the owner was not handling it, treat this as a possible English keyword
  false trigger and test with the phone in a quiet room.

## Performance findings (needs owner decision)

Measured in an isolated replica of the AI image (same 4-CPU limit, alternate
port, read-only mounts; live containers untouched):

- Depth Anything ran ~2.5 s on every third frame because 270×480 phone frames
  were upscaled to 518. 392 cut it to 587 ms median (max 806 ms) with 149/153
  near/mid/far ranks unchanged on 40 COCO128 images at phone resolution.
- During speech, Whisper (~3 CPUs) plus perception (~4.5 CPUs) exceed the
  4-CPU quota; the cgroup throttled 897/960 periods. Detection median 10.6 s,
  frames beyond the Go 10 s `/detect` timeout (also seen live: “context
  deadline exceeded”). A 2 s question took ~35–41 s.
- At `MMDB_AI_CPUS=8` + depth 392: detection median 319 ms, p95 1.9 s, max
  2.1 s, zero frames over 10 s. Questions still ~15 s under load.
- Lowering Whisper's OS priority was tried and **dropped** (no benefit under
  the realistic paced load).

**Pending authorization:** rebuild/recreate only `ai-service` and `backend`
from `2336bfc` with `MMDB_AI_CPUS=8` in `.env` (volumes and database untouched)
so the device uses the new AI/backend code and quota. Claude did not do this
because the live stack is protected.

## Outstanding defects and next actions

1. **Spoken acceptance (blocker):** a person must run
   `TECNO_KF8_ARABIC_VOICE_ACCEPTANCE.md`. Arabic wake now relies on
   unprompted Whisper plus the phone recognizer; Arabic recall is unknown.
2. **Question latency:** ~15 s even at 8 CPUs because whisper.cpp always
   encodes a 30 s window. Candidate: `-ac`/audio-context reduction or a
   smaller model for short clips — needs Arabic audio to evaluate WER; do not
   ship without it.
3. **Live stack refresh** (above) and then re-measure on device.
4. **Idle stall reproduction:** with a person present, switch to automatic
   language, say non-command phrases, and confirm wake re-arms each time.
5. Developer guidance strings still name `tools/start_mmdb_dev.ps1`
   (`auth_service.dart`, `development_config_service.dart`,
   `signaling_preflight_service.dart`); the official entry is `mmdb.ps1`.
6. Unchanged from earlier reports: protected-image/GPS/semantic phone runs,
   TalkBack, battery/CPU, iOS, production identity/TLS, research-only models.

## Safety record for this session

No Docker volume, database, model asset or protected image was deleted or
modified. Throwaway containers (`--rm`, read-only mounts, alternate ports) were
removed. `beast-mode-upgrade` and its worktree were not modified. No secret is
recorded here. The phone token supervisor started by Claude may still be
running; stop it with `Q`/Ctrl+C or `.\mmdb.ps1 stop` semantics as documented.
