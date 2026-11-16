# Perception and OCR model operations

MMDB Vision never downloads a model during an API request or service startup.
Model files are private deployment artifacts and remain excluded from Git and
container images.

## General detector and profiles

The safe default is `yolo11n.pt`. Put an existing checkpoint in the configured
model directory and select only its file name:

```dotenv
MMDB_MODEL_DIR=./ai-service
YOLO_MODEL_FILE=yolo11n.pt
YOLO_DEVICE=cpu
MMDB_PERCEPTION_PROFILE=balanced
```

The locally evaluated artifacts were kept outside Git and identified as:

| Artifact | SHA-256 |
| --- | --- |
| `yolo11n.pt` | `0EBBC80D4A7680D14987A577CD21342B65ECFD94632BD9A8DA63AE6417644EE1` |
| `yolo26n.pt` | `9B09CC8BF347F0FC8A5F7657480587F25DB09B34BF33B0652110FB03A8AD4FEF` |

Verify any replacement checkpoint independently before benchmarking it.

Profiles are `low-resource` (416 px), `balanced` (640 px) and
`high-performance` (768 px). Optional depth is disabled in the low-resource
profile and never emits meters.

For direct local service startup, `YOLO_MODEL_PATH` may be an absolute path or
a path relative to `ai-service`. Compose mounts `MMDB_MODEL_DIR` at `/models`
read-only and sets the internal path automatically.

## Re-run the YOLO comparison

From `ai-service` in the project virtual environment:

```powershell
.\.venv\Scripts\python.exe .\benchmark_perception.py `
  --models .\yolo11n.pt .\yolo26n.pt `
  --images .\test.jpg `
  --warmups 1 --runs 8
```

The script refuses missing checkpoints instead of triggering an Ultralytics
download. Its detection list is diagnostic, not an accuracy score. A default
change requires labeled images and false-positive/false-negative review.

## Specialized detection

The following variables are empty by default:

```dotenv
MMDB_HAZARD_MODEL_PATH=
MMDB_TRAFFIC_SIGN_MODEL_PATH=
MMDB_SEGMENTATION_MODEL_PATH=
```

Only set a path after recording checkpoint source, license, dataset, exact
classes and held-out metrics. A general COCO detector does not acquire pothole,
drain, curb, stair or arbitrary traffic-sign classes by configuration.

For an approved Ultralytics-format dataset, train and validate without an
implicit base-model download:

```powershell
.\.venv\Scripts\python.exe .\train_specialized_detector.py `
  --base .\yolo26n.pt `
  --data C:\approved-data\hazards.yaml `
  --epochs 100 --image-size 640 --device cpu --name hazards-v1
```

Training output alone is not proof of fitness. Keep the old detector until the
new checkpoint passes class-by-class evaluation and end-to-end alert tests.

## Relative depth

Depth Anything V2 Small is the suitable first candidate because its repository
documents Apache-2.0 terms for the Small model; larger variants have different
restrictions. Install `requirements-depth.txt`, provision a complete local
Transformers model directory and set `MMDB_DEPTH_MODEL_PATH`. The app converts
the current frame to coarse `near`/`mid`/`far` ranks. These are scene-relative,
not calibrated meters and not permission to state that a path is safe.

## PaddleOCR candidate

EasyOCR remains selected until a representative comparison succeeds. To test
PaddleOCR:

1. Install `requirements-paddleocr.txt` plus a compatible PaddleOCR inference
   engine from the official compatibility instructions.
2. Provision local PP-OCRv5 text detection and
   `arabic_PP-OCRv5_mobile_rec` directories. The official model documentation
   lists Arabic and English among the latter's supported languages.
3. Configure:

```dotenv
MMDB_OCR_PROVIDER=paddleocr
MMDB_OCR_FALLBACK_ENABLED=true
PADDLEOCR_DETECTION_MODEL_DIR=C:\models\paddle\detection
PADDLEOCR_RECOGNITION_MODEL_DIR=C:\models\paddle\arabic-recognition
```

4. Compare both providers on labeled Arabic, English and mixed text, including
   signs, glare, low light and phone screens. Record character/word error rate,
   first-call latency, warm latency and memory. Keep EasyOCR if PaddleOCR cannot
   improve accuracy without unacceptable latency.

## Service diagnostics

`GET /health` exposes every configured model without user data. Authenticated
`GET /metrics/perception` returns request/failure counts and processing timing.
The `/detect` response includes the profile, components used, AI processing
time and `distanceUnit: relative-only`.

Missing required general weights make readiness fail clearly. Missing optional
weights disable only their module; they never produce simulated detections.
