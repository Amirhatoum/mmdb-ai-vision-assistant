# MMDB Vision: an AI that describes the world out loud

MMDB Vision is a voice assistant for blind and visually impaired people. The
phone streams its camera to a local server; the user asks a question out loud
(English or Lebanese Arabic) and hears a short spoken answer about what the
camera sees. It also warns about walls and obstacles ahead, remembers what it
saw ("where did I leave my keys?"), and lets a trusted caregiver help.

Multimedia Databases and Image Processing project, Fall 2026/2027, Group 9
(Ameer Hatoum). Academic prototype: it is not a certified navigation or safety
aid, and it never tells the user that something is "safe".

## What it does

| Area | What the user gets |
|---|---|
| Live video | The phone camera streams over WebRTC (VP8, 540x960) to the Go server, which decodes it and picks frames for analysis. |
| Useful frames only | Frames are kept when they are sharp, bright enough and new (scene change); blurred and repeated frames are dropped. |
| Seeing | YOLO object detection with direction and distance (monocular depth), open-vocabulary search for things like keys, wallet, door or stairs, and OCR for signs (PaddleOCR, Arabic and English). |
| Questions | Gemini (vision-language model) is the primary engine for visual questions: it gets the current frame plus the local detections and sign text as evidence, and answers in one short sentence. Faces are blurred before any picture leaves the server. Uncertain answers start with "I'm not sure" / «مش متأكد». Without cloud consent, or if Gemini is unavailable, the local detectors answer and say that the answer is limited. |
| Two languages | English and Lebanese Arabic for questions, answers, warnings, the dashboard and the phone. Natural Lebanese voices (ElevenLabs), phone voice as fallback. |
| Memory | Frames are stored in PostgreSQL with their objects, text, time, place and a multilingual text embedding (pgvector). "Where did I see the spoon?" finds the latest sighting by meaning; memories expire after 30 days. |
| Warnings without asking | "Careful, a wall ahead, about 1 meter", chairs, people, closed doors, objects too close to the camera. |
| Your voice only | A voiceprint on the phone: only the owner can start the assistant, ask questions or interrupt an answer. Other voices are ignored on the phone and never sent anywhere. |
| Caregivers | Linked caregiver accounts, shared location, a fall check ("are you okay?") that alerts caregivers, and live camera viewing only after the user says yes. |
| Dashboard | Live status, live camera (with consent, faces blurred), a timeline of stored frames, memory search, past questions and answers, Gemini usage, accounts and caregivers. Arabic and English. |

## How it works

### Who does what

| Component | Role |
|---|---|
| **Gemini 3.5 Flash Lite (VLM)** | **Primary visual answers**: grounded natural-language answers about the current frame |
| YOLO11n + Depth Anything V2 | Fast local detection, positions and distances: evidence for Gemini, proactive obstacle and wall warnings |
| YOLOE | Open-vocabulary search ("is there a dumbbell?", keys, wallet, door, stairs) |
| PaddleOCR | Arabic and English text and important signs (also given to Gemini as evidence) |
| PostgreSQL + pgvector | Memory: stored frames, objects, text, time, place, meaning search |
| Go server | Intent routing, orchestration, sessions, concurrency, safety rules, Gemini usage limits |
| ElevenLabs | One natural spoken answer per response in the selected (Lebanese) voice; Scribe speech-to-text |
| whisper.cpp | Local speech-to-text when ElevenLabs is off or fails, and for idle room sound |

Routing: time, weather, emergencies, memory questions, walking questions and
start/stop commands never go to Gemini. Visual and scene questions do, when
the user allowed cloud image questions. Safety rules around Gemini:

- A confirmed obstacle within 1 m ahead (detection plus depth) is said before
  Gemini's description, so the description never replaces a hazard.
- An answer that claims something is safe is rejected and the local answer is
  used; walking questions are answered locally and never say "safe".
- If Gemini fails, times out or the usage limit is reached, the local answer
  says out loud that it comes from the quick detector only.
- Gemini usage stays under the key's limits (`MMDB_VLM_PER_MINUTE`,
  `MMDB_VLM_PER_DAY`); general-knowledge questions count toward them too.
- Before any camera answer the frame is checked, not repaired: a very dark
  frame gets "it's too dark, try a light", a dim one is answered with "I may
  miss things", and a shaky one is swapped for a sharper frame from the next
  second, or the user is asked to hold the phone still
  (benchmarks: `docs/VISION_BENCHMARKS_2026-12-01.md`).

### Data flow

```
 Phone (Flutter, Android)                     Laptop (Docker Compose "mmdb-vision")
 ─────────────────────────                    ─────────────────────────────────────────────
 camera ──WebRTC VP8──────────────────────▶  backend (Go, :8080)
 voice: keyword spotter (start/stop,            ├─ frame selection, sessions, warnings
        on the phone), voiceprint check,        ├─ questions: local answer or Gemini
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
   frame (faces blurred) with the local detections to Gemini ("what is in
   front of me?"): the answer is often ready when the question is.
3. The recording is transcribed (ElevenLabs Scribe, or the local Whisper).
4. The question is routed: time, weather, memory, walking, reading, object
   search, or a visual question for Gemini or the local detectors.
5. Visual questions get Gemini's grounded answer (a confirmed close obstacle
   first); others get the local answer. One spoken answer, in one voice;
   urgent warnings can interrupt it.

## Technology

- **Phone:** Flutter / Dart (Android), flutter_webrtc, sherpa-onnx (keyword
  spotting with 108 start/stop phrases, 3D-Speaker CAM++ voiceprint),
  audioplayers, flutter_tts, geolocator.
- **Server:** Go, Pion WebRTC, FFmpeg (VP8 decoding), PostgreSQL 17 with
  pgvector and row-level security.
- **AI:** Python, FastAPI, Ultralytics YOLO11n, YOLOE open-vocabulary search,
  Depth Anything V2 (metric depth), YuNet faces, PaddleOCR PP-OCRv5,
  multilingual-e5-small embeddings, whisper.cpp (small Q8_0).
- **Cloud (optional, user-consented):** Gemini 3.5 Flash Lite (image
  questions), ElevenLabs (Lebanese voices, Scribe speech-to-text).
- **Dashboard:** React 19, TypeScript, Vite.

## Repository

```
ai-service/   Python AI service (vision, speech and reading lanes)
backend/      Go server: WebRTC, questions, memory, warnings, accounts, dashboard API
dashboard/    React dashboard
mobile/       Flutter app
db/           PostgreSQL init scripts and database tests
tools/        model downloads, phone launcher, keyword list generator, evaluation scripts
docs/         speech recognition benchmark, sign photo set for OCR evaluation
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
  the phone, no internet needed.
- **Ask:** "What is in front of me?", "What does the sign say?", "Where did I
  leave my keys?", "Where am I?", "What's the weather?", «شو في قدامي؟»,
  «وين حطيت المفاتيح؟».
- **Interrupt:** start talking (for example "stop assistant"). The answer is
  turned down for a second while the voice is checked, then stops for the
  owner and continues for anyone else.
- **Your voice:** record the voiceprint once in Settings (three short
  recordings).
- **Settings on the phone** (cloud features are off until switched on):
  "Allow on-demand cloud image questions" (Gemini), "Better speech
  recognition (ElevenLabs)", natural voice and voice choice (Lebanese voices
  for Arabic), memory (text, photos, location), obstacle warnings, fall check,
  dashboard live view.

## Privacy and safety

- Faces are blurred in stored photos, in the dashboard live view and before
  any picture is sent to Gemini; if face detection fails, nothing is sent.
  YuNet blurs at confidence 0.5 (`MMDB_FACE_SCORE_THRESHOLD`), chosen on
  WIDER FACE: it finds more faces than 0.75, MTCNN or MediaPipe.
  There is no face recognition.
- Cloud features (Gemini, ElevenLabs speech-to-text, natural voice) are off
  by default and need the user's switch; voiceprints stay on the phone.
- Memories expire after 30 days; every user sees only their own data
  (PostgreSQL row-level security).
- A caregiver can see the camera only after the user says yes (by voice or
  on screen); a fall alert never calls emergency services by itself.
- Answers never claim that a path or object is safe.
- Gemini usage stays under the key's limits (12 per minute, 450 per day by
  default); above them, or after a "too many requests" reply, the local
  detectors answer. The dashboard shows today's usage.

## Tests

```powershell
cd backend;   go test ./...
cd mobile;    flutter test
cd dashboard; npm test
cd ai-service; python -m unittest
.\mmdb.ps1 test        # everything, plus the isolated fallback integration
```

On 2026-12-01: backend all passing, phone 265 tests, dashboard 22 tests.

## Measured results (TECNO KF8, 2026-12-01)

- **Speech recognition** (20 assistant questions, Lebanese Arabic and
  English, clean and with room noise; see
  [docs/SPEECH_RECOGNITION_BENCHMARK_2026-12-01.md](docs/SPEECH_RECOGNITION_BENCHMARK_2026-12-01.md)):
  Arabic word error 29% (Scribe) vs 49% (Whisper), with noise 30% vs 72%;
  English 0% for both; about 1 s either way.
- **Answer time:** about 2.1 s from the end of the question to the start of
  the spoken answer (voice check, Scribe, Gemini answer prepared while the
  user spoke). Gemini on its own: 0.9 to 2 s.
- **Voice check:** the owner's questions scored 0.45 to 0.67, other voices
  -0.05 to 0.21 (threshold 0.35).
- **Warm start:** the first question after starting took 1.8 s to transcribe
  instead of 11.3 s once models were warmed up at start.

## Known limits

- Distances come from one camera and are estimates ("about 1 meter").
- Lebanese words with several spellings (هلق / هلأ) still trip both speech
  recognisers; very short interruptions (under about 0.8 s) cannot be voice
  checked and are ignored.
- Without the cloud switches, answers come from the local detectors and
  Arabic recognition uses the local Whisper, which is weaker.
- Tested on one Android phone (TECNO KF8) and one Windows laptop.
