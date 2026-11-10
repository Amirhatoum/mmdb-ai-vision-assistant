
# MMDB Vision

## AI That Describes the World Out Loud

MMDB Vision is a mobile AI assistant designed to help
blind and visually impaired users understand their
surroundings through live computer vision and speech.

This is an academic Multimedia Databases and
Image Processing project for Fall 2026/2027.

## Technology Stack

### Mobile Application
- Flutter and Dart
- Android and iOS project support
- flutter_webrtc for camera streaming
- Geolocator for consent-based GPS
- speech_to_text for speech recognition
- flutter_tts for spoken output

### Backend
- Go
- Pion WebRTC
- FFmpeg for VP8 video decoding
- HTTP and WebRTC data channels

### AI Processing
- Python
- FastAPI
- Ultralytics YOLO for object detection
- EasyOCR for English and Arabic
- OpenCV for image preprocessing

### Planned Infrastructure
- PostgreSQL and pgvector
- Private object storage
- Docker Compose
- GitHub Actions
- Angular dashboard

## System Architecture

1. Flutter captures live phone-camera video.
2. WebRTC transports the video to Go.
3. Go reconstructs incoming VP8 frames.
4. FFmpeg decodes the frames into raw pixels.
5. The frame selector filters unsuitable or
   redundant frames.
6. Selected frames are sent to Python YOLO.
7. On request, a decoded frame is sent to OCR.
8. Results return to Flutter through WebRTC.
9. Flutter displays results and can speak OCR text.

## Main Components

### Flutter
Directory: mobile/

Responsible for camera access, user interaction,
GPS, speech features and displaying AI results.

### Go Backend
Directory: backend/

Responsible for signaling, WebRTC sessions,
video decoding, frame selection and AI requests.

### Python AI Service
Directory: ai-service/

Responsible for object detection, OCR and image
preprocessing.

## Development Setup

### Python AI Service

Activate the Python virtual environment and run:

    $env:AI_SERVICE_TOKEN="a-separate-random-token-at-least-32-characters"
    python -m uvicorn api_app:app --host 127.0.0.1 --port 8000

### Go Backend

From the backend directory:

    $env:AI_SERVICE_TOKEN="the-same-ai-service-token"
    $env:MMDB_JWT_SECRET="your-local-secret-at-least-32-characters"
    go run .

The Go server listens on port 8080.

### Flutter Mobile Application

From the mobile directory:

    flutter devices

Generate a short-lived development token using the same secret configured in
`.env`, then launch with a backend address:

    $env:MMDB_JWT_SECRET="your-local-secret-at-least-32-characters"
    $token = python ..\tools\generate_dev_token.py --user-id USER_UUID
    flutter run -d DEVICE_ID --dart-define=MMDB_SIGNALING_URL=http://PC_IP:8080/webrtc/offer --dart-define=MMDB_ACCESS_TOKEN=$token

Replace DEVICE_ID and PC_IP with actual values.

Production builds require HTTPS signaling. Configure `MMDB_ICE_URLS`,
`MMDB_ICE_USERNAME` and `MMDB_ICE_CREDENTIAL` with a managed STUN/TURN service
for connectivity outside the local network. Access tokens must be issued by a
trusted authentication service; the development script is not an identity
provider.

## Security and database isolation

- Mobile-to-backend requests require an HS256 JWT with a UUID `sub`, expiry,
  configured issuer and audience.
- Backend-to-AI requests use a separate `AI_SERVICE_TOKEN`.
- PostgreSQL application queries must connect as `mmdb_app`, begin a
  transaction, and run `SELECT set_config('app.current_user_id', $1, true)`
  with the validated JWT subject before reading or writing memories.
- Forced row-level security prevents `mmdb_app` from reading, inserting,
  updating or deleting another user's rows.
- Do not use the PostgreSQL owner account for application queries.

## Current Implementation Status

Implemented or previously verified:
- Flutter camera capture
- WebRTC signaling and video transport
- Go VP8 processing
- FFmpeg decoding
- Frame selection
- YOLO detection
- Detection messages returned to Flutter
- OCR model initialization
- OCR image preprocessing

Implemented but requiring device or integration testing:
- Live video OCR
- Flutter speech output
- Flutter speech recognition service
- Physical Android application deployment
- GPS location feature

Still to implement or provision externally:
- Multimedia memory persistence
- Semantic image search
- Evidence-grounded question answering
- Complete voice question-and-answer workflow
- Angular web dashboard
- Automated evaluation
- Production identity-provider integration
- TLS reverse proxy and managed STUN/TURN credentials
- Deployment target, monitoring and backup infrastructure

## Privacy and Accessibility

- No face recognition.
- Never identify people from facial appearance.
- Use consent-based camera and location access.
- Do not permanently save unredacted faces.
- Keep retained visual data to a minimum.
- Provide deletion and retention controls.
- Do not describe a scene as guaranteed safe.
- Admit uncertainty when visual evidence is weak.
- The assistant does not replace a white cane,
  guide dog, or other mobility aid.

## Project Deliverables

- Source code in Git
- Technical documentation
- Architecture and technology presentation
- Speed and accuracy testing
- Search quality evaluation
- User feedback
- Live demonstration
- Team responsibilities

## Development Status

Academic prototype. Not a certified navigation
or safety system.
