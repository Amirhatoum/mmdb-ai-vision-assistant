# MMDB Vision: an AI that describes the world out loud

MMDB Vision is a voice assistant for blind and visually impaired people. The
phone streams its camera to a local server; the user asks a question out loud
(English or Lebanese Arabic) and hears a short spoken answer about what the
camera sees. It warns about walls and obstacles ahead without being asked,
remembers what it saw ("where did I leave my keys?"), reads text, checks on
the user after a fall, and lets a trusted caregiver help.

Multimedia Databases and Image Processing project, Fall 2026/2027, Group 9
(Ameer Hatoum). Academic prototype: it is not a certified navigation or safety
aid, and it never tells the user that something is "safe".

## What it does

| Area | What the user gets |
|---|---|
| Live video | The phone camera streams over WebRTC (VP8, 540x960) directly to the Go server, which decodes it with FFmpeg. |
| Seeing | YOLO11n object detection with direction and distance (Depth Anything V2 metric depth), open-vocabulary search for things like keys, wallet, door or stairs (YOLOE), and Arabic/English text (PaddleOCR). |
| Questions | Gemini is the primary engine for visual questions: it gets the current frame (faces blurred) plus the local detections and sign text as evidence and answers in one short sentence. Uncertain answers start with "I'm not sure" / «مش متأكد». Questions about a specific thing to read ("what's written on the door?", «شو مكتوب عالباب؟») also go to Gemini, so the answer is about that thing and not every word in view. Without cloud consent, or if Gemini fails, the local detectors answer and say so out loud. Optional text-only general questions (`MMDB_TEXT_QUESTIONS_ENABLED`, no image or location sent). |
| Good frames only | Before a camera answer the frame is checked: very dark → "it's too dark, try a light"; dim → the answer starts "It's dim, so I may miss things"; shaky → a sharper frame from the next second is used, or "hold the phone still". |
| Warnings without asking | Walls and closed doors from about 2 m, chairs, people and other obstacles within 2 m, and a camera that is covered or too close. Warnings never talk over the user's question or the assistant's answer: the newest one is held and said right after, in the same natural voice (dropped if the conversation goes on for more than 20 s). |
| Memory | Frames are stored in PostgreSQL with their objects, text, time, place and a multilingual embedding (pgvector). "Where did I see the mouse?" first checks this session (the last 15 minutes, including what Gemini said about the object, e.g. "on a paper, with a bottle nearby"), then searches the stored memories by meaning. Every confident Gemini answer is saved with the exact frame it was about (faces blurred), so a later question about it finds the right photo. Memories expire after 30 days. |
| Reading | "Read this" reads all the text in view aloud with PaddleOCR (Arabic or English); for OCR only, a dark or small frame is retried with contrast enhancement (CLAHE), enlarging and Otsu thresholding. The owner can interrupt the reading like any answer. |
| Two languages | English and Lebanese Arabic for questions, answers, warnings, the dashboard and the phone. Natural ElevenLabs voices (including Lebanese voices); the voice picked in Settings speaks every answer. |
| Your voice only | A voiceprint on the phone: only the owner can start the assistant, ask questions or interrupt. Other voices are ignored on the phone and never sent anywhere. |
| Fall check | Optional (Settings → Fall check). A drop with impact, or a fall to the floor, makes the assistant ask "are you okay?". "I'm okay" ends it; "help" or no answer within about 30 s alerts the linked caregivers. Emergency services are never called automatically. |
| Caregivers | Linked caregiver accounts, shared location, SOS, fall alerts, and live camera viewing only after the user says yes. |
| Dashboard | Arabic and English. The user's own account: overview (service status, detections, Gemini usage), live camera (faces blurred), a memory gallery with search by meaning and a photo viewer, past questions and answers, settings. A caregiver's account: the linked person's location, SOS and possible-fall alerts, voice calls (if the user allows), live camera only after the user says yes, the linked person's questions and the assistant's answers (read-only, only when the user shares memories), each with the face-blurred photo from that moment (only when the user also shares photos), shared memories, and linking by invitation code. |

## How it works

### Who does what

| Component | Role |
|---|---|
| **Gemini 3.5 Flash Lite (VLM)** | **Primary visual answers**: grounded natural-language answers about the current frame |
| YOLO11n + Depth Anything V2 | Fast local detection, positions and distances: evidence for Gemini, proactive obstacle and wall warnings |
| YOLOE | Open-vocabulary search ("is there a dumbbell?", keys, wallet, door, stairs) |
| PaddleOCR | Arabic and English text and important signs (also given to Gemini as evidence) |
| YuNet | Face detection for blurring (stored photos, live view, everything sent to Gemini) |
| PostgreSQL + pgvector | Memory: stored frames, objects, text, time, place, meaning search |
| Go server | Intent routing, orchestration, sessions, frame checks, warnings, safety rules, usage limits |
| ElevenLabs | Natural spoken answers (one voice per answer) and Scribe speech-to-text for questions, interruptions and prompt answers |
| whisper.cpp | Local speech-to-text: idle Arabic start phrases, rechecking a misheard start, and fallback when ElevenLabs is off or fails |
| sherpa-onnx (on the phone) | Start/stop keyword spotting (108 phrases) and the CAM++ voiceprint |

### Routing and safety rules

Time, weather, emergencies, memory questions, walking questions and
start/stop commands never go to Gemini. Visual and scene questions do, when
the user allowed cloud image questions.

- A confirmed obstacle within 1 m ahead (detection plus depth) is said before
  Gemini's description; the description never replaces a hazard.
- An answer that claims something is safe is rejected and the local answer is
  used; walking questions are answered locally and never say "safe".
- If Gemini fails, times out or the usage limit is reached, the answer says
  out loud that it comes from the quick detector only.
- Gemini usage stays under the key's limits (`MMDB_VLM_PER_MINUTE`,
  `MMDB_VLM_PER_DAY`, 12 and 450 by default); general-knowledge questions
  count too. ElevenLabs has a daily character cap
  (`MMDB_ELEVENLABS_DAILY_CHARACTER_LIMIT`); above it the phone voice speaks.
- Dark or shaky frames are checked, not "enhanced": the benchmark showed that
  brightening or sharpening barely helps detection, while asking for light or
  a steady phone does.

### Walls and obstacles

Every frame that changes the scene, and at least one frame every 0.7 s, goes
to detection and depth (the queue keeps only the newest frame). A wall is a
flat surface ahead: the depth model checks the whole view ahead and, from
farther away, only its upper part (with the phone at chest height the lower
part is floor in front of the wall). Two consistent readings confirm a wall
before it is announced, which avoids warnings from single noisy frames.

### Data flow

```
 Phone (Flutter, Android)                     Laptop (Docker Compose "mmdb-vision")
 ─────────────────────────                    ─────────────────────────────────────────────
 camera ──WebRTC VP8──────────────────────▶  backend (Go, :8080)
 voice: keyword spotter (start/stop,            ├─ frame checks, sessions, warnings
        on the phone), voiceprint check,        ├─ questions: Gemini or local answer
        question recorder                       ├─ memory (PostgreSQL + pgvector)
 question audio ──HTTPS──────────────────▶      ├─ speech-to-text: ElevenLabs Scribe or Whisper
 ◀── answer text + natural voice audio ──       └─ natural voice: ElevenLabs (cached phrases)
 ◀── detections, warnings (data channel)     ai-service  (vision lane: YOLO, depth, faces, YOLOE)
                                             ai-speech   (speech lane: whisper.cpp)
 Dashboard (React, :5173) ◀── HTTP ──────▶  ai-reading  (reading lane: OCR, embeddings, privacy blur)
                                             database    (PostgreSQL 17 + pgvector, row-level security)
                                             dashboard   (nginx serving the React build)
```

The three Python containers are the same image in different roles ("lanes"),
each on its own CPUs, so a busy camera never slows down speech recognition.

A question, step by step:

1. The phone hears speech and checks the voiceprint (about 0.25 s, on the
   phone). Not the owner: the clip is dropped.
2. While the user is still talking, the server already sends the current
   frame (faces blurred, only if it is not dark or shaky) with the local
   detections to Gemini: the answer is often ready when the question is.
3. The recording is transcribed (ElevenLabs Scribe, or the local Whisper).
4. The question is routed: time, weather, memory, walking, reading, object
   search, or a visual question.
5. The frame is checked (dark, dim, shaky), then Gemini answers (a confirmed
   close obstacle first) or the local detectors do. One spoken answer, in one
   voice; the owner can interrupt it, and warnings wait until it ends.

## Technology

- **Phone:** Flutter / Dart (Android), flutter_webrtc, sherpa-onnx (keyword
  spotting, 3D-Speaker CAM++ voiceprint), audioplayers, flutter_tts,
  geolocator, accelerometer fall check.
- **Server:** Go, Pion WebRTC, FFmpeg (VP8 decoding), PostgreSQL 17 with
  pgvector and row-level security.
- **AI:** Python, FastAPI, Ultralytics YOLO11n, YOLOE, Depth Anything V2
  (metric depth), YuNet, PaddleOCR PP-OCRv5, multilingual-e5-small
  embeddings, whisper.cpp (small Q8_0).
- **Cloud (optional, user-consented):** Gemini 3.5 Flash Lite (image
  questions), ElevenLabs (voices, Scribe speech-to-text).
- **Dashboard:** React 19, TypeScript, Vite.

## Repository

```
ai-service/   Python AI service (vision, speech and reading lanes)
backend/      Go server: WebRTC, questions, memory, warnings, accounts, dashboard API
dashboard/    React dashboard
mobile/       Flutter app
db/           PostgreSQL init scripts and database tests
tools/        model downloads, phone launcher, keyword list generator, evaluation scripts
docs/         speech and vision benchmarks, sign photo set for OCR evaluation,
              and a brief for building the presentation (PRESENTATION_PROMPT.md)
compose.yml   the Docker Compose stack
mmdb.ps1      start / stop / status / logs / test
```

## Setup (Windows)

Requirements: Docker Desktop, Flutter (stable), Android Studio (for the JDK
and `adb`), Python 3.12, Go 1.27, Node 24, and an Android phone (arm64) with
developer options and wireless debugging.

1. **Models** (downloaded once, never at runtime). Run the scripts in
   `tools/`, for example:

   ```powershell
   .\tools\download_whisper_cpp.ps1
   .\tools\download_sherpa_kws_model.ps1
   .\tools\download_yunet_model.ps1
   .\tools\download_paddleocr_models.ps1
   .\tools\download_depth_anything_v2_small.ps1
   .\tools\download_yoloe26_assets.ps1
   .\tools\download_embedding_model.ps1
   ```

   Then build the start/stop keyword list for the phone:

   ```powershell
   python tools\generate_command_phrases.py
   ```

   The voiceprint model (`3dspeaker_speech_campplus_sv_en_voxceleb_16k.onnx`,
   from the sherpa-onnx speaker-recognition models) goes in
   `mobile/assets/models/speaker-campplus/`. YOLO weights (`yolo11n.pt`) stay
   local in `ai-service/`.

2. **Settings.** On first start `mmdb.ps1` creates a Git-ignored `.env` from
   `.env.example` with random local secrets. To use the cloud features, add
   your own keys there (never commit them):

   ```text
   MMDB_VLM_ENABLED=true
   GEMINI_API_KEY=...
   MMDB_ELEVENLABS_ENABLED=true
   ELEVENLABS_API_KEY=...
   ```

   Useful limits: `MMDB_VLM_PER_MINUTE`, `MMDB_VLM_PER_DAY`,
   `MMDB_ELEVENLABS_DAILY_CHARACTER_LIMIT`, `MMDB_ELEVENLABS_STT_DAILY_SECONDS`,
   `MMDB_FACE_SCORE_THRESHOLD`.

3. **Start the server stack and the dashboard:**

   ```powershell
   .\mmdb.ps1 start -NoPhone
   ```

   Dashboard: http://127.0.0.1:5173

4. **Install and run the app on the phone** (wireless debugging address
   from the phone's developer options):

   ```powershell
   $env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
   .\tools\run_docker_flutter_dev.ps1 -DeviceId 192.168.1.20:41545
   ```

   The launcher builds and installs the app, gives it a short-lived token and
   keeps it renewed. `-SkipBuildInstall` restarts the installed app.

Other commands: `.\mmdb.ps1 status`, `.\mmdb.ps1 logs -Service backend -Follow`,
`.\mmdb.ps1 stop` (never removes the database or its volumes).

## Using the assistant

- **Start / stop:** "start assistant", "stop assistant" or one of 108 phrases
  in English and Arabic (for example «شغل المساعد», «طفي المساعد»). Spotted on
  the phone, no internet needed. If a "start" is misheard as "stop" while the
  assistant is off, the same audio is rechecked locally and it still starts.
- **Ask:** "What is in front of me?", "Can you read this?", "Where did we see
  the mouse?", "Where am I?", "What's the weather?", «شو في قدامي؟»,
  «وين حطيت المفاتيح؟».
- **Interrupt:** start talking while an answer or a text is being read, with
  a full short sentence («خلص، وقّف»). It is turned down for a second while
  the voice is checked, then stops for the owner and continues for anyone
  else. While the phone is playing an answer the voice check is less sure, so
  an interruption is sometimes ignored; saying "stop" after the answer
  always works.
- **Your voice:** record the voiceprint once in Settings (three short
  recordings).
- **Settings on the phone** (cloud features are off until switched on):
  "Allow on-demand cloud image questions" (Gemini), "Better speech
  recognition (ElevenLabs)", natural voice and voice choice (with a sample),
  memory (text, photos, location), obstacle warnings, fall check, dashboard
  live view.

## Privacy and safety

- Faces are blurred in stored photos, in the dashboard live view and before
  any picture is sent to Gemini; if face detection fails, nothing is sent.
  YuNet blurs at confidence 0.5 (`MMDB_FACE_SCORE_THRESHOLD`), chosen on
  WIDER FACE: it finds more faces than at 0.75, and more than MTCNN or
  MediaPipe. There is no face recognition.
- Cloud features (Gemini, ElevenLabs speech-to-text, natural voice) are off
  by default and need the user's switch; voiceprints stay on the phone, and
  sound heard while the assistant is off is only processed locally.
- Memories expire after 30 days; every user sees only their own data
  (PostgreSQL row-level security).
- A caregiver can see the camera only after the user says yes (by voice or
  on screen); a fall alert asks the user first and never calls emergency
  services by itself.
- Answers never claim that a path or object is safe.

## Tests

```powershell
cd backend;   go test ./...
cd mobile;    flutter test
cd dashboard; npm test
cd ai-service; python -m unittest
.\mmdb.ps1 test        # everything, plus the isolated fallback integration
```

On 2026-12-02: backend all passing, phone 267 tests, dashboard 23 tests,
AI service 78 tests.

## Measured results

On the TECNO KF8 phone and the project laptop, 2026-12-01/02.

- **Speech recognition** (20 assistant questions, Lebanese Arabic and
  English, clean and with room noise;
  [docs/SPEECH_RECOGNITION_BENCHMARK_2026-12-01.md](docs/SPEECH_RECOGNITION_BENCHMARK_2026-12-01.md)):
  Arabic word error 29% (Scribe) vs 49% (Whisper), with noise 30% vs 72%;
  English 0% for both; about 1 s either way.
- **Answer time:** about 2.1 s from the end of the question to the start of
  the spoken answer (voice check, Scribe, Gemini answer prepared while the
  user spoke). Gemini on its own: 0.9 to 2 s.
- **Voice check:** the owner's questions scored 0.45 to 0.67, other voices
  -0.05 to 0.21 (threshold 0.35).
- **Vision choices**
  ([docs/VISION_BENCHMARKS_2026-12-01.md](docs/VISION_BENCHMARKS_2026-12-01.md)):
  - Face blurring on 400 WIDER FACE photos: YuNet finds 78% of faces at
    confidence 0.5 (66% at 0.75) in 8–12 ms; MTCNN 66% in 144 ms; MediaPipe
    8–22% (made for close-up selfie faces).
  - Dark and blurry frames: the histogram detects darkness (AUC 0.99) but not
    blur (0.51); the Laplacian detects blur (AUC 0.94–1.0). Brightening or
    sharpening barely changes YOLO11n recall; motion blur costs the most
    (51% → 15%).
  - LiveKit would add about 42 ms per frame and a media server to our direct
    WebRTC link, with no gain for one phone and one laptop, so it is not used.
- **On the phone:** the fall check caught real drops and the "I need help"
  answer alerted the caregiver; walls were announced at 0.7–0.8 m before the
  upper-view check was added (the earlier 2 m warning still needs a walk
  test).

## Known limits

- Distances come from one camera and are estimates ("about 1 meter").
- Lebanese words with several spellings (هلق / هلأ) still trip both speech
  recognisers.
- Interrupting an answer is unreliable: very short interruptions (under about
  0.8 s) cannot be voice checked, and while an answer plays the owner's voice
  scored about 0.2–0.24 against the 0.35 needed (0.44–0.75 for normal
  questions), so many interruptions are ignored. Checking only the audio
  recorded after the answer was turned down was tried on the phone and did
  not help, so it was not added.
- Without the cloud switches, answers come from the local detectors and
  Arabic recognition uses the local Whisper, which is weaker.
- The fall check is experimental and not validated on real falls of a person.
- Tested on one Android phone (TECNO KF8) and one Windows laptop.
