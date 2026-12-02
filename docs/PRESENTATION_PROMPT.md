# Prompt for the presentation (give everything below the line to the other AI)

---

You are making a PowerPoint presentation (about 14–16 slides, 12–15 minutes) for a
university project defence. Write the slides **and** speaker notes for each slide.
Use only the facts below; do not invent features, numbers or results. Where a
fact is marked "not yet validated", present it as work in progress.

## Context

- Course: Multimedia Databases and Image Processing, Fall 2026/2027.
- Group 9, presenter: Ameer Hatoum. Presentation: Wednesday 2 December 2026, 1:30 PM.
- Project: **MMDB Vision: an AI that describes the world out loud.** A voice
  assistant for blind and visually impaired people. The phone streams its camera
  to a local server; the user asks out loud (English or Lebanese Arabic) and hears
  a short spoken answer about what the camera sees. It also warns about walls and
  obstacles without being asked, remembers what it saw ("where did I leave my
  keys?"), reads text, checks on the user after a fall, and lets a trusted
  caregiver help.
- It is an academic prototype, not a certified safety aid, and it never tells the
  user that something is "safe".
- Tested on a TECNO KF8 Android phone and one Windows laptop.

## Style

- Clean, high-contrast, accessible design (the topic is accessibility): large
  fonts, few words per slide, one idea per slide, icons or simple diagrams.
- Bilingual touches are welcome (show one Arabic example question, e.g. «شو في قدامي؟»).
- **Gemini is the primary visual-answer engine**: show it as the centre of the
  "question" path in diagrams and notes. The local models provide evidence,
  warnings and fallback.
- Emphasise the two course themes: **multimedia database** (frames stored with
  objects, text, time, place and vector embeddings; search by meaning and time)
  and **image processing** (frame-quality checks, depth, detection, OCR, face blurring).

## Suggested slide outline

1. Title: MMDB Vision, Group 9, Ameer Hatoum, date.
2. The problem: blind users need to know what is in front of them, read text,
   avoid obstacles and find things, hands-free and in their own language.
3. What it does (feature overview, icons): ask, warnings, memory, reading, two
   languages, voiceprint, fall check, caregivers, dashboard.
4. Architecture diagram (phone → WebRTC → Go server → AI lanes → PostgreSQL;
   Gemini and ElevenLabs as optional cloud).
5. A question step by step (5 steps, with the 2.1 s answer time).
6. Technologies: phone.
7. Technologies: server and streaming.
8. Technologies: vision and image processing.
9. Technologies: speech and voice.
10. Technologies: language models (Gemini as VLM and as general LLM).
11. Multimedia database: what is stored and how it is searched.
12. Privacy and safety by design.
13. Benchmarks that drove our choices (faces, histogram vs Laplacian, image
    enhancement, LiveKit, speech recognition).
14. Results and known limits.
15. Live demo plan.
16. Conclusion and future work.

## Every technology, and how it complements the project

For each one, give the slide a "what it is → what it does for the user" framing.

### Phone (Flutter app, Android)

- **Flutter / Dart:** one codebase for the whole phone app: voice loop, camera,
  settings, caregiver features. Fully bilingual (English and Arabic).
- **flutter_webrtc:** streams the live camera (VP8, 540×960) to the server with
  low delay, and receives detections and warnings back on a WebRTC data channel.
- **sherpa-onnx keyword spotting (on the phone, offline):** listens for 108
  start/stop phrases in English and Arabic («شغل المساعد», «طفي المساعد»). No
  internet and no cloud while the assistant is idle. If "start" is misheard as
  "stop" while idle, the same audio is rechecked locally with Whisper so it still
  starts.
- **3D-Speaker CAM++ voiceprint (via sherpa-onnx, on the phone):** only the owner
  can start the assistant, ask or interrupt. About 0.25 s per check. Measured: the
  owner scored 0.45–0.67, other voices −0.05 to 0.21, threshold 0.35. Other
  voices are dropped on the phone and never sent anywhere.
- **record / audioplayers:** record questions; play natural voice answers.
- **flutter_tts (the phone's own voice):** speaks urgent warnings instantly (wall,
  door, obstacle within 1.5 m), even mid-conversation, and is the fallback when the
  natural voice is off or over its daily limit.
- **geolocator:** location for memories ("where was I?"), weather and caregiver
  location sharing (only with consent).
- **Accelerometer fall check (native Android sensor):** a drop with impact or a fall
  to the floor makes the assistant ask "are you okay?"; "I'm okay" ends it; "help"
  or no answer in about 30 s alerts the linked caregivers. Never calls emergency
  services. Experimental: it caught real phone drops, but it is not validated on
  real falls of a person.

### Streaming and server

- **WebRTC with Pion (Go):** direct phone-to-laptop video, no media server. Benchmarked
  against **LiveKit**: LiveKit added about 42–45 ms per frame and by default sent
  smaller frames (320×240) than our 640 px detector input. It helps with many viewers
  or relaying over mobile data, but for one phone and one laptop it adds a hop for no
  gain, so it is not used.
- **FFmpeg:** decodes the VP8 video into frames for analysis.
- **Go backend:** the brain. It handles:
  - sessions;
  - the frame selector: every scene change plus at least one frame every 0.7 s, with
    a queue that keeps only the newest frame so warnings are never late;
  - intent routing: time, weather, emergency, memory, walking, reading, object
    search, visual and general questions;
  - safety rules, usage limits, accounts and the dashboard API.
- **Safety rules in the router:**
  - A confirmed obstacle within 1 m is said before any description.
  - Answers claiming "safe" are rejected.
  - Walking questions are answered locally.
  - If Gemini fails, the user hears that the answer comes from the quick detector only.
- **bcrypt (cost 12) accounts with tokens:** real user and caregiver accounts.
- **Docker Compose:** the whole server stack starts with one command
  (`mmdb.ps1 start`). The three Python containers run the same image in different
  "lanes" (vision, speech, reading), each on its own CPUs, so a busy camera never
  slows down speech recognition.
- **Python + FastAPI:** serves the AI models to the Go server.

### Vision and image processing (local, on the laptop)

- **YOLO11n (Ultralytics):** fast object detection (80 everyday classes) with
  direction (left/ahead/right). It is evidence for Gemini and drives proactive
  obstacle warnings.
- **Depth Anything V2 (small, metric depth):** distance in metres from a single
  camera ("about 1 metre"). Walls are detected as a flat surface ahead.
  - From farther away, only the upper part of the view is checked: with the phone
    at chest height, the lower part is floor.
  - Two consistent readings confirm a wall before it is announced, which avoids
    false alarms.
  - Walls were announced at 0.7–0.8 m; the new upper-view check aims at about 2 m
    (not yet validated in a walk test).
- **YOLOE (open vocabulary):** finds things YOLO was not trained on: keys,
  wallet, door, stairs, "is there a dumbbell?".
- **PaddleOCR PP-OCRv5:** reads Arabic and English text and signs ("read this").
  The text is also given to Gemini as evidence. The owner can interrupt the reading.
  **This is the one place where the image is enhanced before analysis:**
  - Dark or low-contrast frames (mean brightness < 85 or contrast < 42) get CLAHE on
    the lightness channel (LAB colour space).
  - Small frames are enlarged with bicubic interpolation.
  - If nothing is read, an Otsu black/white threshold pass is tried, which helps with
    white-on-black signs, glare and phone screens.
- **YuNet face detection → blurring:** faces are blurred in stored photos, in the
  dashboard live view and before any image goes to Gemini. If face detection fails,
  nothing is sent. There is no face recognition.
  - Benchmark on 400 WIDER FACE photos: YuNet at confidence 0.5 found 78% of faces
    (66% at 0.75) in 8–12 ms per frame.
  - MTCNN found 66% at 144 ms; MediaPipe found 8–22% (it is made for close-up
    selfies). So YuNet at 0.5 was chosen.
- **Frame-quality check (histogram + Laplacian, classic image processing):**
  - Before a camera answer, the frame is checked at 160×120. The histogram (mean
    brightness) detects darkness (AUC 0.99) but cannot see blur (0.51). The
    Laplacian variance, relative to contrast, detects blur (AUC 0.94–1.0). So the
    histogram is used first, then the Laplacian on lit frames.
  - Very dark → "it's too dark, try a light". Dim → "It's dim, so I may miss
    things". Shaky → wait up to 0.9 s for a sharper frame, otherwise "hold the
    phone still".
  - We also tested **enhancing** frames (histogram equalisation, CLAHE, gamma,
    sharpening, unsharp mask) before YOLO11n. It barely helps, and sometimes hurts:
    CLAHE +2 points only on very dark frames; motion blur drops recall from 51% to
    15% and no filter recovers it. So for object detection and camera answers, the
    app does not repair frames: it checks them, then picks a sharper frame or asks
    for light or a steady phone. Enhancement is kept only for reading text (CLAHE,
    enlarging, Otsu threshold; see PaddleOCR), where it helps the letters stand out.

### Language models (cloud, optional, user-consented)

- **Gemini 3.5 Flash Lite as a VLM (image + question): the primary visual
  answer engine.**
  - It gets the current frame (faces blurred) plus the local detections and sign
    text as evidence, and answers in one short spoken sentence. Uncertain answers
    start with "I'm not sure" / «مش متأكد».
  - **Prefetch:** while the user is still talking, the frame is already sent, so the
    answer is often ready when the question ends. Gemini alone takes 0.9–2 s; the
    full answer arrives about 2.1 s after the question ends.
  - Its descriptions are remembered for 15 minutes, so "where was the mouse?" can be
    answered with "on the table, next to a bottle".
  - Limits: 12 calls per minute and 450 per day. If Gemini is off or fails, the local
    detectors answer and say so.
- **Gemini as a text-only LLM:** general-knowledge questions ("who wrote
  Hamlet?"). Only the question and the last few turns are sent, never an image or
  location. It refuses live facts (news, prices) instead of guessing.
- Key message: **the VLM is essential, the plain LLM is optional.** Everything else
  (detection, depth, warnings, faces, OCR and its image enhancement, frame checks, keywords, voiceprint,
  memory search) runs locally without an LLM.

### Speech and voice

- **ElevenLabs text-to-speech (eleven_flash_v2_5):** natural voices, including
  Lebanese Arabic voices. The voice chosen in Settings (with a sample) speaks every
  answer. Daily character cap; above it the phone voice takes over.
- **ElevenLabs Scribe speech-to-text:** transcribes questions (only when the
  assistant is active and cloud speech is allowed). Benchmark on 20 questions:
  Arabic word error 29% vs Whisper's 49%; with room noise 30% vs 72%; English 0% for
  both; about 1 s either way.
- **whisper.cpp (small, Q8_0), local:** offline speech-to-text, used for idle
  Arabic start phrases, rechecking a misheard "start", and as the fallback when
  ElevenLabs is off or fails. Sound heard while the assistant is off is only ever
  processed locally.

### Multimedia database

- **PostgreSQL 17 + pgvector:** each stored frame is a multimedia record with its
  photo (faces blurred), detected objects, OCR text, time, place and a meaning
  vector. Queries combine:
  - similarity search ("where did I see my keys?"),
  - time ("what did I see this morning?"),
  - place.
- **multilingual-e5-small embeddings (local):** turn object lists, text and
  descriptions into vectors, so Arabic and English questions find the same memories.
- **Row-level security:** every user sees only their own data.
- **Privacy:** memories expire after 30 days, and photo storage needs consent.
- Memory lookup order: the current session first (last 15 minutes, including
  Gemini's description of the object), then the stored memories by meaning.

### Other services

- **Open-Meteo:** live weather ("what's the weather?").
- **OpenStreetMap Nominatim:** turns coordinates into a place name for memories
  ("at home", street names).
- **OpenStreetMap tiles:** map in the dashboard.

### Dashboard

- **React 19 + TypeScript + Vite, served by nginx.** Arabic and English. What a
  person sees depends on the account they sign in with:
  - **The user's own account:**
    - Overview: service status, active sessions, current detections, AI frame
      time and Gemini usage today.
    - Live vision: the camera, faces blurred.
    - Memories: a gallery of stored frames (grid or list) with search by meaning
      ("where did I see my keys?"), filters and a photo viewer.
    - Conversations: past questions and answers.
    - System settings and Account.
  - **A caregiver's account:**
    - People: the linked person's location on a map, SOS and possible-fall alerts, voice calls (if the user allows), the live camera
      only after the user says yes, the memories the user shares, and the user's
      questions and answers. These are read-only and appear only when the user
      shares memories.
    - Link a person, with an invitation code.
    - Account.

## Privacy and safety (one slide)

- Cloud features (Gemini, ElevenLabs) are off by default and need the user's switch.
- Faces are blurred before anything leaves the laptop or is stored, and there is no
  face recognition.
- The voiceprint and idle listening stay on the phone.
- A caregiver sees the camera only after the user says yes.
- Fall alerts ask the user first and never call emergency services automatically.
- Answers never say "safe".

## Results to show

- Answer time about 2.1 s; Gemini 0.9–2 s.
- Speech recognition: Arabic 29% (Scribe) vs 49% (Whisper), English 0%.
- Voiceprint: owner 0.45–0.67 vs others ≤0.21 (threshold 0.35).
- Faces: YuNet 78% recall at 8–12 ms vs MTCNN 66% at 144 ms vs MediaPipe ≤22%.
- Dark detection: histogram AUC 0.99. Blur detection: Laplacian AUC 0.94–1.0.
- LiveKit: +42 ms per frame, not adopted.
- Tests: backend all passing, phone 267, dashboard 23, AI service 78.
- On the phone: the fall check caught real drops and alerted the caregiver.

## Known limits (be honest on the slide)

- Distances from one camera are estimates.
- Lebanese words with several spellings still confuse speech recognition.
- Interruptions shorter than about 0.8 s cannot be voice-checked.
- Without the cloud switches, answers are simpler and Arabic recognition is weaker.
- The fall check is experimental.
- The 2 m wall warning still needs a walk test.
- Tested on one phone and one laptop.

## Future work

- An on-device small VLM as an offline fallback.
- Walk-test and calibrate the 2 m wall warning.
- Validate the fall check with more data.
- Test on more phones.
- Use a TURN relay or LiveKit for use outside the home network.

## Demo plan (slide 15 and notes)

1. Say "start assistant" (or «شغل المساعد»): the assistant starts offline.
2. "What is in front of me?": Gemini answers in the natural voice.
3. «شو في قدامي؟»: Arabic answer.
4. "Read this" on a sign, then interrupt it by speaking.
5. Walk toward a chair: an instant warning.
6. "Where did we see the mouse?": answered from memory.
7. Show the dashboard, signed in as the user: Overview (Gemini usage), Memories (search
   and photo viewer), Conversations. Then, as the caregiver: People (map and shared
   memories).

Output: the slide text and speaker notes per slide, plus a short description of the
diagram or image for each visual slide.
