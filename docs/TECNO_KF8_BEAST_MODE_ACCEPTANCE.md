# TECNO KF8 Beast Mode acceptance

Status: **not executed for the final 2026-11-22 APK**

Target: unlocked TECNO KF8, Android 11, arm64 debug APK:

- Size: 157,536,816 bytes.
- SHA-256:
  `5FF13E5CDF3785FB92EFDAA53FAA2374FACC88DDD7C48F5E115C6EE7D51F339B`.

This is the physical acceptance record. Host tests, typed commands, simulated
coordinates, prerecorded speech, and backend responses do not count as a
device pass. Record `PASS`, `FAIL`, or `NOT RUN` for every row; retain failures
and measured worst cases.

## Evidence header

| Field | Record |
| --- | --- |
| Date/time and operator |  |
| Device serial/model |  |
| Android build |  |
| APK SHA-256 verified |  |
| Backend Git checkpoint |  |
| Wi-Fi/network |  |
| Installed Arabic STT/TTS languages |  |
| Audio route (speaker/wired/Bluetooth) |  |
| TalkBack version |  |

Do not record access tokens, private images, raw microphone audio, or precise
location in the committed result.

## 1. Controlled setup

1. Run `.\mmdb.ps1 status`. Do not continue unless all services are healthy and
   the authenticated dashboard API reports `ready`.
2. If the protected backend is reported incompatible, obtain authorization for
   the documented application-only migration before running
   `.\mmdb.ps1 start -NoPhone -RecreateApplication`.
3. Connect and authorize the unlocked phone, then run
   `.\mmdb.ps1 start -DeviceId <serial>`.
4. Verify the APK hash, installation success, ADB reverse, app-private
   credential provisioning, and that no token appears in the terminal/logcat.
5. Grant camera/microphone only when prompted. Keep MMDB Vision foregrounded;
   system-wide background activation is not claimed.

## 2. Voice, language and interruption

Execute every row in `TECNO_KF8_ARABIC_VOICE_ACCEPTANCE.md` three times in a
quiet room and three times with ordinary indoor noise. Repeat Automatic mode
and forced Arabic. Record the transcript, response language, speech engine,
false triggers, retries and elapsed time.

Acceptance requires English/MSA/Lebanese start and stop, natural Arabic
questions with Arabic audible answers, English switching in Automatic mode,
OCR without unwanted translation, Stop Speaking, replacement questions,
Stop Assistant resource release, and no question submission from footsteps,
music, coughing or the assistant's own voice.

## 3. Accessibility and navigation

| Test | Expected | Result |
| --- | --- | --- |
| TalkBack from cold launch | App name and primary Start control are announced without a touch trap |  |
| Assistant / My Memories / Settings | All destinations are reachable and state remains coherent |  |
| 200% system text | Primary controls remain readable and operable without clipping |  |
| Start/Stop/Ask/Read targets | Large labeled targets work with TalkBack |  |
| Live status and errors | Important changes announce once; no raw server/plugin text is spoken |  |
| Memory cards/images | Description, date, privacy, location and delete actions have meaningful labels |  |

## 4. Saved privacy and memory settings

1. Clear app data, launch once, open Settings and verify observation metadata,
   semantic embeddings, protected snapshots, location tagging, cloud image
   questions and dashboard live sharing are off.
2. While disconnected, enable observation metadata, semantic embeddings,
   protected snapshots and dashboard sharing. Reopen Settings and verify the
   choices remain visible.
3. Connect. Verify each choice is acknowledged or receives a specific
   dependency/configuration explanation; no switch may fail silently.
4. Stop/restart the assistant and force-stop/relaunch the app. Verify the saved
   choices reapply only after authenticated connection.
5. Disable observation metadata and verify semantic/protected/location
   dependent choices fail closed.
6. Disable dashboard sharing during an active view. The dashboard must stop
   receiving frames; if revocation cannot be confirmed, the phone session must
   close.

## 5. Semantic memory and bilingual recall

| Step | Expected | Result |
| --- | --- | --- |
| Enable observation + semantic memory | Effective provider/status is visible |  |
| Place a distinctive permitted object and say “Remember this view” | One fresh observation is acknowledged |  |
| Ask in English where/when it appeared | Grounded saved result, not current-frame guess |  |
| Ask the equivalent naturally in Arabic | Same owner record is retrieved and answer is Arabic |  |
| Restart app/backend session and ask again | Memory remains durable |  |
| Search unrelated object | Clear no-match response; no fabricated record |  |
| Say “Forget this memory,” then cancel | Record remains |  |
| Repeat and confirm | Record and associated private information are removed |  |

## 6. Protected image and face privacy

Use only a consenting adult or a non-private test image. Never test identity or
face recognition.

1. With protected snapshots off, save a memory and verify no image is present.
2. Enable protected snapshots and save a view containing the consenting person.
3. Open the phone gallery and dashboard. Verify only the anonymized image is
   accessible; no original/unredacted frame is exposed or downloadable.
4. Check a visible face, angled/partial face and person whose face is difficult
   to see. Record missed redactions as failures—best effort is not a guarantee.
5. Force a privacy dependency failure if safely available. Metadata may save,
   but no image bytes/reference may persist.
6. Delete only the image and verify metadata/location remain. Then delete the
   complete memory and verify it disappears from phone and dashboard.

## 7. Opt-in GPS memory

| Step | Expected | Result |
| --- | --- | --- |
| Location tagging off | Saving does not request/upload location |  |
| Enable and deny permission | Actionable guidance; setting fails closed |  |
| Enable and grant while location service is off | Guidance links to device setting |  |
| Enable with service on, then explicitly save | One fresh fix is attached; no background polling |  |
| Recall the saved item | Only its stored coordinates/accuracy are described |  |
| Wait/reuse stale fix attempt | Fix older than 30 seconds is rejected |  |
| Delete only location | Observation/image remain, coordinates disappear everywhere |  |

Do not commit or screenshot precise coordinates. Record only pass/fail and
coarse test conditions.

## 8. Shared mobile/dashboard management

1. Open `http://127.0.0.1:5173` and use the loopback HttpOnly development
   session; confirm no manual token is required in the normal workflow.
2. Verify the same owner memories, protected thumbnails/full images, semantic
   search results, locations and retention metadata appear on phone/dashboard.
3. Exercise image-only, location-only and whole-memory deletion and confirm
   both interfaces update.
4. Export and clear conversation history. Confirm memory data is unaffected.
5. Attempt a different/expired identity and verify all owner data is denied.
6. Enable live sharing and verify recent frames only while consent and the
   mobile session are active. Confirm frames are not retained by the dashboard.

## 9. Recovery, privacy indicators and lifecycle

| Failure/action | Expected | Result |
| --- | --- | --- |
| Disconnect network during active camera | Bounded 1/2/4/8-second recovery, then explicit camera-off state |  |
| Background the app | Camera, microphone, speech and WebRTC release |  |
| Complete/fail/cancel/interrupt a question | Listening rearms exactly when policy permits |  |
| Deny camera/microphone | Bounded accessible guidance; no retry loop |  |
| Stop Assistant | Android privacy indicators clear promptly |  |
| `mmdb.ps1 stop` after phone supervision ends | Only MMDB services stop; database/media volumes remain |  |
| `mmdb.ps1 restart` | Services return healthy without duplicate ports/services |  |

## 10. Device performance record

Measure at least five runs and report median, worst case and failures:

| Metric | Median | Worst | Failures/notes |
| --- | ---: | ---: | --- |
| Wake phrase to active UI |  |  |  |
| End of Arabic speech to transcript |  |  |  |
| Question end to first TTS audio |  |  |  |
| Interruption phrase to audio stop |  |  |  |
| Memory save acknowledgment |  |  |  |
| Semantic recall response |  |  |  |
| Protected image save |  |  |  |
| Foreground idle CPU/RAM |  |  |  |
| Active camera CPU/RAM |  |  |  |
| Battery change over 15 minutes foreground listening |  |  |  |

## Pass rule

Final physical acceptance requires every privacy/security row to pass, no
unredacted persisted image, no cross-owner access, reliable repeated Arabic
start/question/answer/interruption/stop, fresh opt-in GPS only, consistent
phone/dashboard state, and safe resource release. Any failed or unexecuted row
must remain in `BEAST_MODE_PROGRESS.md`; do not declare the app finished.
