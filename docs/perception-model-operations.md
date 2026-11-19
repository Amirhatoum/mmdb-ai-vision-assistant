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

## Specialized perception

Three narrowly scoped, checksum-pinned specialists are enabled by default.
They add observations, not navigation clearance:

```dotenv
MMDB_HAZARD_MODEL_PATH=/models/models/hazards/pothole-yolo11n.pt
MMDB_TRAFFIC_SIGN_MODEL_PATH=/models/models/traffic-signs/streetsignsense-yolo12n.pt
MMDB_SEGMENTATION_MODEL_PATH=/models/models/yolo26-semantic/yolo26n-sem.pt
```

Acquire the checkpoints and the small reproducible validation samples with:

```powershell
.\tools\download_pothole_model.ps1
.\tools\download_pothole_validation.ps1
.\tools\download_traffic_sign_model.ps1
.\tools\download_traffic_sign_validation.ps1
.\tools\download_yolo26_semantic.ps1
```

All downloaders pin a repository revision, exact byte count and SHA-256. The
weights and validation images are Git ignored. Missing or invalid optional
weights disable only that specialist; no request triggers a download.

### Potholes

`SPatel02/pothole-detection-yolo11` revision
`d27578943968889c970a0c08d5c96e852c8dde98` supplies the one-class YOLO11n
checkpoint. It is AGPL-3.0, 5,445,722 bytes, and has SHA-256
`96452CE9BBB16EB84723E755321AA23B23955744C9DE3260F331FEB55F106D1E`.
Its publisher reports 0.792 mAP50 and 0.503 mAP50-95 on a 67-image test split,
while also warning about small/distant misses, traffic-cone false positives,
and unevaluated night/rain conditions.

The local cross-dataset gate used the first ten pinned test images from
`Ryukijano/Pothole-detection-Yolov8` revision
`7191ceeb92bbf46359794d7ba23a884043da96e1`. At the balanced profile's 0.35
confidence and IoU 0.5, it matched 11 of 23 boxes: precision 0.7333, recall
0.4783 and F1 0.5789, with 72.5 ms warm median CPU latency and 411.0 MiB peak
process RSS. This is useful for conservative advisory observations but far too
weak for a clear-path or guaranteed-hazard claim. Reproduce it with:

```powershell
docker run --rm --entrypoint python `
  -v "${PWD}/ai-service:/workspace" -v "${PWD}/datasets:/datasets:ro" `
  -w /workspace mmdb-vision-ai-service benchmark_specialized_detector.py `
  --model models/hazards/pothole-yolo11n.pt `
  --dataset /datasets/pothole-validation --confidence 0.35 --iou 0.5
```

The larger Apache-2.0 `peterhdd/pothole-detection-yolov8` candidate was also
acquired and measured on the same sample, but failed the local comparison at
0.4737 precision, 0.3913 recall and 0.4286 F1. Its redundant checkpoint was
removed after the selected YOLO11n asset passed checksum and inference.

This specialist recognizes only potholes. Drains, curbs, stairs, drop-offs,
uneven paving and other hazards remain unsupported classes; the system must
not rename ordinary COCO boxes as those hazards.

### Traffic signs

`AlessandroFerrante/StreetSignSenseY12n` revision
`01ea831ba91825bbc8c725ef7bb730e15de34fe4` is a 63-class European/international
traffic-sign model trained on StreetSignSet. The checkpoint and dataset are
CC-BY-4.0. The 5,583,123-byte checkpoint has SHA-256
`04EF39E2BEFA4E566CC99C394F58A9FF6B32C457869F5641E73E9AE8E41690C5`.
The pinned publisher log's final epoch reports precision 0.8700, recall 0.7960,
mAP50 0.8689 and mAP50-95 0.7592.

The exact raw class inventory is:

- priority: `give_way`, `stop`, `priority_road`;
- prohibitory: speed-over `5`, `10`, `20`, `30`, `40`, `50`, `60`, `70`,
  `80`, `90`, `100`, `110`, `120`, `130`; `no_entry`, `no_parking`,
  `no_stopping`, `overtake_car`, `overtake_trucks`, `trucks`, `turn_left`,
  `turn_right`, `weight_over_3.5t`, `weight_over_7.5t`, `u_turn`;
- information: `bus_station`, `crosswalk`, `highway`, `one_way`, `parking`,
  `taxi_parking`;
- warning: `children`, `construction`, `crosswalk`, `cyclists`, `left_curve`,
  `right_curve`, `domestic_animals`, `other_dangers`, `poor_road_surface`,
  `roundabout`, `sharp_left_curve`, `sharp_right_curve`, `slippery_road`,
  `hump`, `traffic_light`, `tram`, `two_way_traffic`, `wild_animals`;
- mandatory: `bike_lane`, `go_left`, `go_left_right`, `go_right`,
  `go_straight`, `go_straight_left`, `go_straight_right`, `pass_left`,
  `pass_left_right`, `pass_right`, `roundabout`.

The checkpoint prefixes those groups with `prio_`, `forb_`, `info_`, `warn_`
and `mand_`; the API converts them to bounded human-readable labels.

Real held-out StreetSignSet test images produced the expected roadwork sign at
0.921 confidence, information crossing sign at 0.940, and warning crossing
sign at 0.922. A five-run non-sign CPU smoke had 45.0 ms median latency and
400.2 MiB peak RSS. The model also produced one 0.682 false positive in the
crossing scene. More importantly, an out-of-domain Wikimedia roadwork-sign
photo was misclassified as a 30 km/h sign at 0.610, and a clean crossing
diagram was missed. Those negative results are retained because the model must
not be presented as a universal sign recognizer. Geography, sign design,
weather, night conditions, occlusion and small signs all require additional
local evaluation. The roadwork photo is by PantheraLeo1359531 under CC BY 4.0;
the crossing diagram is by DarisTheRoadSign under CC0 1.0. Their Commons file
pages are the attribution and source links embedded by the validation script.

### Road and sidewalk semantics

The official Ultralytics v8.4.0 `yolo26n-sem.pt` asset is 3,487,283 bytes with
SHA-256
`F3F293CCA764DE1F93044030D8D5612DE9C5FFBF37C9C8EA1B69418B73038999`.
Ultralytics reports 78.3 mIoU on Cityscapes validation at 1024x2048. The
Cityscapes-trained weights are restricted to non-commercial research,
teaching and evaluation, in addition to the applicable Ultralytics licensing;
commercial use needs different rights.

On `ai-service/test.jpg`, real CPU inference produced a 922x564 semantic map,
8.16% road coverage and 21.64% center-path road coverage. Five warm runs had a
61.6 ms median and 426.8 MiB peak RSS. Balanced mode schedules it every third
selected frame. The API exposes road/sidewalk coverage but deliberately emits
`confidenceAvailable: false`: the argmax class map is not a calibrated region
confidence and coverage is not proof that a route is walkable or clear.

## YOLOE-26 explicit object search

YOLOE-26n is isolated from the continuous warning loop. It runs only when the
assistant recognizes a bounded command such as `find my keys`, `where is the
door`, or a supported Arabic equivalent. The backend sends one current JPEG
and one English category to the authenticated local `/vision/search` endpoint.
At most one request executes at a time. A failed or empty match explicitly
states that the object may be out of view, occluded, too small, or missed.

Acquire and verify the official Ultralytics v8.4.0 assets:

```powershell
.\tools\download_yoloe26_assets.ps1
```

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `yoloe-26n-seg.pt` | 11,710,443 | `1741C1F8DA3CEA47E2C01829C334A50DC0B9BBD05E685B90A3CE84FAE32C8C1B` |
| `mobileclip2_b.ts` | 253,794,476 | `35D7F213E4D75F38514E4656AD3CB91158BD33E3805D8AC349F23B186F66982F` |

The runtime rechecks both exact sizes and hashes before loading. It injects the
configured encoder path directly, so inference never downloads a checkpoint.
The tokenizer comes from the Ultralytics CLIP fork pinned by commit in
`requirements-yoloe.txt`. Ultralytics code, YOLOE weights and that fork use
AGPL-3.0 with Ultralytics' separate enterprise-license option. The
`mobileclip2_b.ts` encoder derives from Apple MobileCLIP2-B and is separately
limited by Apple's Machine Learning Research Model License to non-commercial
research and academic development. This academic project may evaluate it, but
a commercial product must replace it or obtain suitable rights.

Compose paths default to:

```dotenv
MMDB_YOLOE_MODEL_PATH=/models/models/yoloe-26/yoloe-26n-seg.pt
MMDB_YOLOE_TEXT_ENCODER_PATH=/models/models/yoloe-26/mobileclip2_b.ts
```

Re-run the measured CPU path after acquisition:

```powershell
docker run --rm --user root --entrypoint sh `
  -v "${PWD}/ai-service:/workspace" -w /workspace mmdb-vision-ai-service `
  -c "python -m pip install --no-cache-dir -r requirements-yoloe.txt && python benchmark_yoloe.py --model models/yoloe-26/yoloe-26n-seg.pt --encoder models/yoloe-26/mobileclip2_b.ts --image test.jpg --term chair --warmups 1 --runs 5"
```

The 2026-11-19 CPU run returned one chair at 0.852 confidence through the real
authenticated endpoint. Initial load plus first request took 6,244 ms; five
warm direct searches had 47.6 ms median latency and 746.1 MiB peak process RSS.
The endpoint is serialized and remains outside the continuous warning loop.

Text prompts work best as ordinary category names. Rare concepts, tiny or
occluded objects, and prompt wording can reduce accuracy, so this feature is a
search aid rather than a source of navigation clearance.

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
