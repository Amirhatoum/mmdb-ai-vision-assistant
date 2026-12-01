# Vision benchmarks — 2026-12-01

All runs on the laptop in throwaway containers built from the `mmdb-vision-ai-service`
image (4 CPU cores, no GPU). Test sets, scripts and raw JSON were kept outside the repo.

## 1. Face detectors for privacy blurring (WIDER FACE val)

400 randomly sampled WIDER FACE validation photos (seed 9), resized to 640 px (phone frame).
A face counts as found when IoU ≥ 0.4. "Dark" = 0.3× light, gamma 1.6, sensor noise.

| Detector | Recall (faces ≥ 24 px) | Precision | Photos with every face found | ms / frame |
|---|---|---|---|---|
| **YuNet @0.75 (current)** | 66.2 % | 98.4 % | 61.1 % | 11.7 |
| YuNet @0.5 | **77.7 %** | 83.9 % | **72.9 %** | 8.2 |
| MTCNN (facenet-pytorch) | 65.9 % | 98.0 % | 58.3 % | 144 (p95 446) |
| MediaPipe full-range | 21.8 % | 93.6 % | 38.0 % | 4.9 |
| MediaPipe short-range | 7.5 % | 75.6 % | 26.3 % | 1.8 |

In the dark: YuNet @0.75 drops to 53.5 %, MTCNN to 44.2 %. CLAHE before detection
recovers about 3 points for YuNet and 7 for MTCNN.

Conclusion: YuNet matches MTCNN's accuracy at 12× the speed. MediaPipe is built for
selfie-distance faces and misses most faces in street scenes. For blurring, a missed face
matters more than an extra blurred patch, which favours a 0.5 threshold.

## 2. Histogram vs Laplacian: detecting dark and blurry frames (COCO128)

128 COCO photos, each also darkened, very darkened, out of focus (Gaussian σ 3)
and motion-blurred (17 px). ROC AUC (1.0 = perfect separation from the clean photo):

| Measure | Dark | Very dark | Out of focus | Motion blur |
|---|---|---|---|---|
| Laplacian variance | 0.90 | 0.98 | **1.00** | **0.94** |
| Histogram mean brightness | **0.99** | **1.00** | 0.51 | 0.51 |
| Histogram dark fraction (<50) | 0.99 | 1.00 | 0.41 | 0.42 |
| Histogram entropy | 0.98 | 1.00 | 0.61 | 0.59 |

The histogram measures darkness but cannot see blur (a coin flip). The Laplacian sees blur;
it also drops in the dark, so a check needs both: the histogram first, then the Laplacian on lit frames.
The current threshold (Laplacian < 20) catches 100 % of out-of-focus frames but only 9 % of
motion-blurred ones (33 % at < 60).

## 3. Does fixing the frame help YOLO11n? (recall / precision, COCO128)

| Frame | none | histogram eq. | CLAHE | auto gamma | Laplacian sharpen | unsharp mask |
|---|---|---|---|---|---|---|
| clean | **51.1 / 78.1** | 48.5 / 77.5 | 48.9 / 79.1 | 50.3 / 78.0 | 32.0 / 70.7 | 47.0 / 78.3 |
| dark | **43.3 / 78.7** | 39.3 / 74.0 | 43.1 / 77.1 | 37.8 / 79.1 | 25.2 / 70.3 | 37.6 / 76.2 |
| very dark | 23.5 / 77.3 | 18.4 / 67.6 | **25.8 / 70.2** | 12.5 / 57.4 | 6.9 / 67.4 | 16.7 / 74.9 |
| out of focus | 32.9 / 74.5 | 30.1 / 73.5 | 32.1 / 72.5 | 33.4 / 76.2 | 35.4 / 73.9 | **35.5 / 74.2** |
| motion blur | **14.6 / 57.1** | 12.9 / 49.2 | 12.9 / 52.4 | 14.1 / 56.0 | 10.9 / 50.5 | 12.6 / 53.4 |

Cost: 1–3 ms per frame. Enhancement barely helps the detector: CLAHE +2 points only on
very dark frames, sharpening +3 points only on out-of-focus frames, and global histogram
equalisation and Laplacian sharpening make things worse. Motion blur costs the most
(51 → 15 %) and no filter recovers it. Choosing a sharper frame, or asking the user
to hold still or add light, works better than repairing the image.

## 4. LiveKit vs our direct WebRTC link

The app already streams the camera over WebRTC (flutter_webrtc → Pion in the Go backend,
direct, no media server). Test: LiveKit server 1.9.11 on the laptop, Python SDK publisher and
subscriber, 640×480 at 15 fps for 40 s, each frame stamped with its number.

| Setting | Frames received | Delay median | p95 | Size delivered |
|---|---|---|---|---|
| LiveKit default | 589 / 600 | 42 ms | 46 ms | 320×240 |
| LiveKit 2 Mbps cap | 597 / 600 | 45 ms | 50 ms | 320×240 → 480×360 |

LiveKit server: about 0.3 % CPU and 47 MB RAM. It adds about 40 ms (encode, forward and decode) and
by default sends smaller frames than our 640 px detector input unless the bitrate is raised.
It is useful for many viewers, TURN relay over mobile data and adaptive bitrate. For one
phone to one laptop it adds a hop and a server without improving detection.

## What changed in the app

- Face blurring: YuNet threshold 0.75 → 0.5 (`MMDB_FACE_SCORE_THRESHOLD`).
- Camera questions: the frame is checked with the histogram (dark) and the Laplacian
  relative to contrast (shaky, on lit frames only), at 160×120. Below level 25:
  "too dark, try a light". Below 50: the answer starts with "It's dim, so I may miss
  things". Shaky (relative sharpness < 12, which flags about 1 % of normal COCO photos):
  wait up to 0.9 s for a sharper frame, otherwise "hold the phone still". Dark or shaky
  frames are not sent to Gemini ahead of time.
