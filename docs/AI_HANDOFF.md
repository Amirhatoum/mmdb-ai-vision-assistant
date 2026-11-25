# MMDB Vision — AI engineer handoff

Authoritative hand-over between the AI engineers (OpenAI Codex and Claude
Code). Read with [`FINAL_ACCEPTANCE_MATRIX.md`](FINAL_ACCEPTANCE_MATRIX.md).
Git history, source and test evidence take precedence over chat summaries.

## Current state — 2026-11-25 (Claude, release-stabilisation session)

| Item | Value |
| --- | --- |
| Active owner | Claude Code, worktree `MMDB-Claude`, branch `ai/claude-core` |
| Release scope | Owner brief of 2026-11-25: Arabic voice first; specialised hazard models removed; general YOLO only |
| Codex checkpoint incorporated | `210a68f` (`ai/codex-voice`), fast-forward |
| Integration branch | `beast-mode-upgrade` **not touched**; its worktree has separate uncommitted changes |
| Running Docker stack | See “Deployment” below — update this row whenever containers change |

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

1. **Human acoustic acceptance (blocker):** a person must speak the Arabic
   checklist on the TECNO. Nothing spoken by a human has been verified on the
   current build; room audio has only exercised wake re-arming.
2. Verify the refreshed AI/backend containers on device: Arabic local answers,
   Whisper latency, detection latency during speech.
3. Photo, memory and GPS scenarios need the owner's explicit consent toggles
   on the phone; not exercised this session.
4. Remaining Flutter preview stalls in profile mode: 0–3 gaps over 100 ms per
   4 s window; not yet investigated.
5. Developer guidance strings still mention `tools/start_mmdb_dev.ps1`.

## Safety record

No Docker volume, database row, model asset or protected image was deleted.
Throwaway containers used `--rm`, read-only mounts and alternate ports. One
hung build step (pip) was killed inside BuildKit; no service container was
affected. External downloads: FLEURS Arabic test audio (CC-BY-4.0) into the
scratch directory. An attempted `edge-tts` voice generator was removed
unused because it relies on an unofficial key.
