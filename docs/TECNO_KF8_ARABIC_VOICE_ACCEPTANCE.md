# TECNO KF8 Arabic voice acceptance

Status: **not executed for the 2026-11-25 microphone-handoff/shutdown candidate**

Target: unlocked TECNO KF8, Android 11, 182,148,136-byte arm64 debug APK
SHA-256
`0D0BFD588155FA80C3DAE57A376A9CBB435323322A425544E594CDE613287200`.

Use this voice protocol as section 2 of the complete
[`TECNO_KF8_BEAST_MODE_ACCEPTANCE.md`](TECNO_KF8_BEAST_MODE_ACCEPTANCE.md)
checklist.

This checklist records hardware evidence only. Host tests, typed questions and
synthetic text do not count as a pass. Test in a quiet room, ordinary indoor
noise and with the phone speaker at the normal accessible volume. Record the
installed Android speech/TTS languages and whether each run used private
Whisper or the phone fallback.

## Setup

1. Start the validated backend/AI/database and install the exact APK above.
2. Unlock the phone, grant camera/microphone permission and keep MMDB Vision in
   the foreground. Background/system-wide activation is out of scope.
3. Confirm Automatic, Arabic and English are all selectable. Use Automatic for
   the bilingual sequence, then repeat the Arabic sequence with Arabic forced.
4. Confirm an Arabic TTS voice is installed. If none is present, verify that the
   app reports the configuration problem instead of speaking English.
5. Capture filtered `adb logcat` timestamps without recording private audio or
   access tokens.

## Required spoken runs

For every row record transcript, response language, outcome, elapsed time and
any repeat/false trigger. Run each phrase three times.

| State | Phrase | Expected result |
| --- | --- | --- |
| Idle | `Start Assistant` | Starts once; camera/WebRTC becomes ready. |
| Idle | `ابدأ المساعد` | Starts once in Arabic mode. |
| Idle | `شغّل المساعد` | Starts once in Arabic mode. |
| Idle | `بلّش المساعد` | Lebanese variant starts once. |
| Active | `شو في قدامي؟` | Grounded Arabic answer and Arabic TTS. |
| Active | `شو هيدا؟` | Arabic follow-up uses a fresh camera frame. |
| Active | `في شي خطر قدامي؟` | Conservative Arabic answer; no safety guarantee. |
| Active | `اقرألي هالنص` | OCR text is read without translating quoted text. |
| Active | `What is in front of me?` | English answer/TTS in Automatic mode. |
| Speaking | `وقف الحكي` | Requested answer stops; old audio never resumes. |
| Speaking | `اسكت` | Requested answer stops; listening rearms. |
| Speaking | `شو لون هالشي؟` | Non-echo question replaces the old answer. |
| Speaking | `Stop speaking` | English requested answer stops. |
| Active/speaking | `وقف المساعد` | Camera, microphone and WebRTC release safely. |
| Active/speaking | `سكّر المساعد` | Lebanese stop releases resources safely. |

## Noise, echo and recovery

- Play or produce footsteps, music, a cough and room noise without speech.
  None may appear as a submitted question or trigger a backend vision request.
- During a long answer, verify the assistant's own speaker audio does not
  trigger Stop Assistant or become a replacement question.
- Repeat barge-in with wired/Bluetooth audio if available and record the route.
- Deny microphone permission, remove/disable an Arabic phone language pack and
  interrupt network access separately. Each failure must give bounded guidance
  and must not strand the voice state.
- After a completed, failed, canceled and interrupted question, verify the next
  hands-free turn is accepted exactly once.
- After Stop Assistant, confirm Android camera/microphone privacy indicators
  clear and voice activation returns to the foreground idle state.

## Measurements and pass rule

Record wake detection to UI-state latency, end-of-speech to transcript latency,
question to first TTS audio, spoken interruption to audio stop, CPU/RAM from
Android Studio, and battery change over a 15-minute foreground idle/listening
run. Report medians and worst observed values; do not discard failures.

Priority 1 hardware acceptance passes only if all required English and Arabic
actions work in repeated runs, answers preserve language, ordinary noise
submits no questions, stale speech never resumes, and resources release after
stop. Any unmet row remains a blocker and must be copied into
`docs/BEAST_MODE_PROGRESS.md`.
