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

Acquire the two pinned checkpoints, COCO smoke-test subsets and the official
OpenCV pedestrian video sample:

```powershell
.\tools\download_yolo_benchmark_assets.ps1
```

Then run the labeled multi-image comparison:

```powershell
$all = Get-ChildItem .\datasets\coco128\images\train2017\*.jpg | Sort-Object Name
$images = 0..15 | ForEach-Object { $all[$_ * 8].FullName }
.\ai-service\.venv\Scripts\python.exe .\ai-service\benchmark_perception.py `
  --models .\ai-service\yolo11n.pt .\ai-service\yolo26n.pt `
  --images $images --labeled-dataset .\datasets\coco128 `
  --warmups 1 --runs 3
```

The 2026-11-18 host result was:

| Metric | YOLO11n | YOLO26n |
| --- | ---: | ---: |
| 16-image median PyTorch latency (48 samples) | 65.2 ms | 72.2 ms |
| 16-image mean latency | 63.6 ms | 73.9 ms |
| Process RSS peak | 428.0 MiB | 454.5 MiB |
| COCO128 precision | 0.6677 | 0.7312 |
| COCO128 recall | 0.5982 | 0.5547 |
| COCO128 mAP50 | 0.6748 | 0.6513 |
| COCO128 mAP50-95 | 0.5076 | 0.4870 |

COCO128 reuses a tiny train2017 subset as validation, so these are regression
and compatibility measurements, not production accuracy estimates. YOLO26n
also passed a 16-frame uniformly sampled check over OpenCV's 795-frame
`vtest.avi`: 67.6 ms median versus YOLO11n's 70.0 ms; its process RSS peak was
439.6 MiB versus 427.8 MiB. Run that path with `--video
.\datasets\vtest.avi --video-frames 16`.

Both checkpoints load and run correctly, so YOLO26n is available by setting
`YOLO_MODEL_FILE=yolo26n.pt`. The default remains YOLO11n because YOLO26n did
not pass this local labeled accuracy/recall and image-latency gate. The official
full-COCO YOLO26 results are stronger, but they do not override a failed local
application-runtime gate. The script refuses missing checkpoints rather than
triggering an implicit model download.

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

Depth Anything V2 Small is enabled in the balanced and high-performance
profiles. The official Hugging Face repository identifies the Small checkpoint
as Apache-2.0; larger variants have different restrictions. Download and verify
the exact pinned assets without putting weights in Git:

```powershell
.\tools\download_depth_anything_v2_small.ps1
```

The deployment path is
`ai-service/models/depth-anything-v2-small`; Compose exposes it as
`/models/models/depth-anything-v2-small`. The checkpoint SHA-256 is
`3152477CE0D8D6978D76B995120DE97CB5B928701FD0F817769F59E249A16B70`.
Install `requirements-depth.txt` for direct host execution. The container image
installs the same optional runtime during its build.

Re-run the measured host benchmark with:

```powershell
.\ai-service\.venv\Scripts\python.exe .\ai-service\benchmark_depth.py `
  --model .\ai-service\models\depth-anything-v2-small `
  --image .\ai-service\test.jpg --warmups 1 --runs 5
```

On the development i7-1260P CPU, the 922x564 sample produced a 922x564 map at
924.8 ms median (907.7-955.3 ms) with a 734.4 MiB process RSS peak. That measured
cost is why balanced mode runs depth only every third selected frame and the
low-resource profile disables it. The app converts the current frame to coarse
`near`/`mid`/`far` ranks. These are scene-relative, not calibrated meters and
not permission to state that a path is safe.

## PaddleOCR

PaddleOCR 3.7.0 with PaddlePaddle CPU 3.3.1 is the validated default. It uses
the official PP-OCRv5 mobile detector, Arabic recognizer and English-optimized
recognizer. The Arabic model's official language table includes both Arabic
and English; the second recognizer improves Latin-only results. EasyOCR remains
the automatic rollback.

Download and verify all three official archives:

```powershell
.\tools\download_paddleocr_models.ps1
```

For host execution, install `requirements-paddleocr.txt`, then configure:

```dotenv
MMDB_OCR_PROVIDER=paddleocr
MMDB_OCR_FALLBACK_ENABLED=true
PADDLEOCR_DETECTION_MODEL_DIR=models/paddleocr/PP-OCRv5_mobile_det_infer
PADDLEOCR_RECOGNITION_MODEL_DIR=models/paddleocr/arabic_PP-OCRv5_mobile_rec_infer
PADDLEOCR_ENGLISH_RECOGNITION_MODEL_DIR=models/paddleocr/en_PP-OCRv5_mobile_rec_infer
```

Compose supplies the corresponding `/models/models/paddleocr/...` paths. On
Windows, Paddle's oneDNN path could not execute these model attributes, so the
adapter deliberately uses the supported non-MKLDNN CPU runner. It also imports
Torch before Paddle to avoid a Windows DLL-order conflict; Linux does not show
that conflict.

The 2026-11-18 host validation used fallback disabled and returned:

| Input | Actual text/result | Warm latency |
| --- | --- | ---: |
| Rendered English sign | exact `STOP EXIT 24` | 2,203 ms median |
| Rendered English document | all four lines exact | 3,704 ms observed |
| Public real Arabic-script line | two high-confidence script fragments | 924 ms median |
| Rendered Arabic/English mixed line | exact Arabic and `MMDB EXIT 24` in reading order | 960-1,151 ms |

The English path is slower because it evaluates the Arabic-capable result and
then the English-optimized reader. Peak process RSS was 580.3 MiB. The first
English request, including both model loads, took 9.3 seconds—below the backend
20-second and Flutter 25-second request limits. An isolated FastAPI instance
then returned HTTP 200 for the mixed image in 1,104 ms and reported the Paddle
provider ready. The rendered multi-word Arabic sign exposed fragmentation and
one extra character, so the model is not represented as perfect; EasyOCR stays
enabled as an operational failure fallback.

Reproduce the benchmark with `benchmark_ocr.py`; deterministic labeled images
come from `tools/generate_ocr_validation_images.py`. OCR images remain local and
Git ignored.

## Service diagnostics

`GET /health` exposes every configured model without user data. Authenticated
`GET /metrics/perception` returns request/failure counts and processing timing.
The `/detect` response includes the profile, components used, AI processing
time and `distanceUnit: relative-only`.

Missing required general weights make readiness fail clearly. Missing optional
weights disable only their module; they never produce simulated detections.
