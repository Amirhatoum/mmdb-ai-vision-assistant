import asyncio

import cv2
import numpy as np
from fastapi import Depends, FastAPI, File, HTTPException, UploadFile
from starlette.concurrency import run_in_threadpool
from ultralytics import YOLO

from security import require_service_token

app = FastAPI()
model = YOLO("yolo11n.pt")
_detection_slots = asyncio.Semaphore(1)


@app.get("/health")
def health():
    return {"status": "ok", "service": "Python AI Service"}


@app.post("/detect", dependencies=[Depends(require_service_token)])
async def detect(file: UploadFile = File(...)):
    if file.content_type != "image/jpeg":
        raise HTTPException(
            status_code=415,
            detail="Only JPEG images are supported"
        )

    image_bytes = await file.read()

    if not image_bytes or len(image_bytes) > 5 * 1024 * 1024:
        raise HTTPException(
            status_code=400,
            detail="Image must be between 1 byte and 5 MiB"
        )

    image_array = np.frombuffer(image_bytes, dtype=np.uint8)
    image = cv2.imdecode(image_array, cv2.IMREAD_COLOR)

    if image is None:
        raise HTTPException(
            status_code=400,
            detail="Invalid image"
        )

    async with _detection_slots:
        results = await run_in_threadpool(
            model.predict,
            source=image,
            verbose=False,
        )
    result = results[0]

    detections = []

    for box in result.boxes:
        class_id = int(box.cls[0])
        confidence = float(box.conf[0])
        object_name = result.names[class_id]

        detections.append({
            "name": object_name,
            "confidence": round(confidence, 2)
        })

    return {"objects": detections}
