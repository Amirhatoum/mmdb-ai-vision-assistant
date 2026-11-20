# Proactive scene announcements

## Before and after audit

| Feature | Before | Evidence before | After |
|---|---|---|---|
| Dog ahead | Partial | `ai-service/main.py:detect` used YOLO11n, but discarded `box.xyxy`. `backend/ai_pipeline.go:Detection` and `mobile/lib/services/webrtc_service.dart:VisionDetection` carried only label and confidence. `CameraScreen._receiveDetections` only updated UI. | YOLO11n now returns a normalized box and source. Go preserves the box and frame timestamp. Flutter derives left/center/right from the image coordinate only, confirms two frames, rejects stale data and speaks without making a distance claim. Screen-contained detections are suppressed; a recent VLM `depiction` result is also suppressed. |
| Door state | Missing | No Gemini, Qwen or other VLM provider/interface existed. YOLO11n has no door-state classifier. | The opt-in Gemini provider returns only `open`, `closed`, `partially_open`, `unclear` or `no_door`, with short visible evidence. Flutter announces definite states after confirmation and permits a confirmed state change to speak during the previous state's cooldown. It never maps closed to locked. |
| Blocked path | Missing | YOLO labels were displayed individually; there was no path geometry or obstruction decision and no unsolicited TTS. | The structured provider distinguishes `blocked`, `not_blocked` and `unclear`. Only confirmed `blocked` speaks “A barrier appears to block the path ahead.” `not_blocked` is never converted into a safety or crossing instruction. Clearly legible closure-sign text is transported as evidence but is not treated as verified road status or proactively spoken. |
| Proactive speech | Missing | `SpeechService.speak` was used for explicit OCR/test speech only. | `SceneAlertCoordinator` owns freshness, confirmation, cooldown, deduplication, language, mute, pending work and cancellation. OCR/test speech opens an explicit-response section so routine alerts cannot interrupt it. |

## Runtime flow

1. `CameraScreen._startAssistant` captures one rear-camera stream with Flutter WebRTC.
2. `processVideoTrack` and `VideoDecoder.readFrames` reconstruct and decode VP8 once.
3. `FrameSelector.Select` bounds expensive inference frequency and keeps periodic refreshes.
4. `AIPipeline` sends selected decoded frames to `main.detect`; YOLO11n returns labels, scores and normalized boxes.
5. When `MMDB_SCENE_ANALYSIS_ENABLED=true`, `ScenePipeline` independently accepts at most one selected decoded frame every `MMDB_SCENE_INTERVAL_SECONDS`, keeps a one-frame queue, and calls `scene_routes.analyze_camera_scene`. Gemini returns enum-constrained JSON. Camera streaming, YOLO and OCR continue if it fails.
6. `VisionSession.publishDetections` and `publishSceneObservation` send timestamps and observations over the existing `detections` WebRTC data channel.
7. `WebRTCService` validates JSON, enum values, lengths, normalized box geometry and timestamps.
8. `SceneAlertCoordinator` requires recent observations and two distinct timestamps. It deduplicates through feature cooldowns, allows a confirmed door state change, and invokes `SpeechService.speak` in English or Arabic.
9. Stop or app disposal advances both session and speech generations, clears pending alerts and stops active routine TTS. A transient disconnect suppresses stale actions and attempts bounded 1/2/4/8-second reconnection; exhaustion releases the camera. Go cancels the scene HTTP request through the WebRTC session context.

No direction is produced without a valid box. No physical distance is inferred from box size. No raw image, location, key or provider response body is logged.

## Configuration defaults

| Setting | Default | Meaning |
|---|---:|---|
| `MMDB_SCENE_ANALYSIS_ENABLED` | `false` | Explicit privacy/cost opt-in for external door/path/context analysis. |
| `MMDB_SCENE_INTERVAL_SECONDS` | `5` | Minimum external scene-request interval; accepted range is 3–60 seconds. |
| `GEMINI_MODEL` | `gemini-2.5-flash-lite` | Backend-only provider model name. |
| `GEMINI_API_KEY` | empty | Backend-only key. Required only when external analysis is enabled. |
| Alert maximum age | 8 seconds | Older observations cannot speak. |
| Future clock tolerance | 10 seconds | Tolerates ordinary phone/server skew while rejecting implausible timestamps. |
| Confirmation count/window | 2 observations / 12 seconds | Distinct frames required for dogs, doors, barriers, priority obstacles, validated hazards and supported traffic signs. |
| Dog YOLO threshold | 0.55 | Model score gate; not interpreted as a physical-distance estimate. |
| Dog / door / barrier cooldown | 30 / 20 / 30 seconds | Repeated-state anti-chatter limits. Confirmed door state changes bypass the old-state cooldown. |
| Specialist hazard threshold / cooldown | 0.45 / 12 seconds | Only the validated `pothole` class may speak; every other hazard label is silent. |
| Traffic-sign threshold / cooldown | 0.85 / 45 seconds | Only the six explicitly supported pedestrian-relevant sign labels may speak. |

The thresholds are test-covered defaults, not field-calibrated safety thresholds. VLM output has no numeric confidence because language-model confidence is not treated as a calibrated probability.

Gemini is optional and can have free-tier or paid-tier quotas; review the provider's current pricing, image retention and account settings before setting the key. Qwen3-VL-2B-Instruct was not installed: the available RTX 3050 Laptop GPU reports 4 GiB VRAM, while the official BF16 model repository is about 4.27 GB before runtime memory and adds Transformers/acceleration dependencies. Quantized Qwen remains a future offline experiment, not a validated drop-in replacement. Its published model license is Apache-2.0.

## Automated validation

- Flutter tests cover box/timestamp parsing, anti-spam cooldown, stale rejection, open-to-closed transition, unclear abstention, Stop/disconnect rejection, English/Arabic validated pothole wording, unsupported-hazard silence, supported-sign thresholds, explicit Read/Ask coordination and screen-contained dog suppression.
- Go tests reject unsupported `safe` path and `locked` door states.
- Python tests validate enum abstention, bounded structured parsing, backend header key handling and missing-key degradation without network access.
- Existing OCR tests still require the project's OpenCV/EasyOCR dependencies.

Automated tests validate control flow, not visual accuracy, provider latency or physical-device behavior.

## Physical Infinix Android checklist

Prepare a well-lit private test area with another person available. Do not use this prototype to decide whether to cross a road or whether a route is safe.

- Dog: real dog left/center/right; absent dog; dog on a TV/phone/poster. Record whether two-frame confirmation prevents brief false alerts and whether depictions are suppressed or phrased uncertainly.
- Door: fully open, fully closed, partly ajar, glass door, doorway without a door, and heavy glare. Verify glass/ambiguous cases abstain instead of guessing. Confirm “closed” is never “locked.”
- Path: barrier spanning the walking path, the same barrier beside the path, ordinary furniture at the edge, and a clear view. Verify only the across-path case produces the preferred barrier wording.
- Closure sign: use a controlled printed “ROAD CLOSED” sign. Confirm displayed evidence is sign text, not a claim about official road status.
- Robustness: poor lighting, deliberate camera motion, rapid direction changes, Wi-Fi loss and Gemini disabled/unavailable. Preview, local YOLO, Stop and OCR should remain responsive.
- Speech: English and Arabic; mute/unmute; press Read while a routine alert would become eligible; Stop during an in-flight provider request. No late or interrupting routine speech should occur.
- Measurements to record: phone model/Android version, test distance as ground truth (the app must not estimate it), lighting, network, provider/model, alert correctness, end-to-end latency and false announcements.

## Run on a physical Android phone (Windows PowerShell)

The supported local-first workflow uses the existing Python environment and
model assets, does not require Docker or PostgreSQL, and configures ADB reverse
automatically:

```powershell
.\tools\start_mmdb_dev.ps1 -DeviceId "DEVICE_SERIAL_OR_WIRELESS_ID"
```

Omit `-DeviceId` when exactly one physical Android device is available. Scene
analysis remains disabled unless the developer separately provides a valid
Gemini credential and explicitly opts in through process configuration.

Compose is a separate deployed-stack workflow. Use the guarded `--no-build`
procedure in the root README only after checking storage and provisioning the
private configuration. Never pass a development access token through a Dart
define or Gradle argument.

Grant camera permission; grant microphone and speech permission only when
testing spoken questions. Install English and Arabic TTS voices in Android
settings as needed.

Logs show counts, timing and safe error summaries only; they should not contain raw images, location, keys or personal content.
