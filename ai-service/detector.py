import json

from ultralytics import YOLO

model = YOLO("yolo11n.pt")

results = model.predict(source="test.jpg", save=False)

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

print(json.dumps(detections, indent=2))