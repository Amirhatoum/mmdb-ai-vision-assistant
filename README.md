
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

    python -m uvicorn api_app:app --host 127.0.0.1 --port 8000

### Go Backend

From the backend directory:

    go run .

The Go server listens on port 8080.

### Flutter Mobile Application

From the mobile directory:

    flutter devices

Then launch with a backend address:

    flutter run -d DEVICE_ID --dart-define=MMDB_SIGNALING_URL=http://PC_IP:8080/webrtc/offer

Replace DEVICE_ID and PC_IP with actual values.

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

Still to implement:
- Multimedia memory persistence
- Semantic image search
- Evidence-grounded question answering
- Complete voice question-and-answer workflow
- Angular web dashboard
- Automated evaluation
- Full Docker deployment and CI/CD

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
