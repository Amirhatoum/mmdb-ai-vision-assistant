"""Evaluate PaddleOCR on labelled sign images.

Two sources, both scored the same way:

* ``--photos DIR``: real photographs with ``labels.csv`` (file,text,kind),
  the format for sign photos the owner supplies (see
  docs/sign_photos/README.md).
* ``--synthetic``: rendered signs (Arabic, English, mixed, room numbers,
  directions and non-signs) under clean, small, dark, tilted, blurred and
  cluttered conditions. Synthetic results are a lower bound on difficulty
  for print quality but are NOT a substitute for real photographs.

Run inside the ai-service container (it has PaddleOCR and Arabic shaping):

  docker cp tools/evaluate_sign_ocr.py mmdb-vision-ai-service-1:/tmp/
  docker cp C:/Windows/Fonts/tahoma.ttf mmdb-vision-ai-service-1:/tmp/
  docker exec mmdb-vision-ai-service-1 python /tmp/evaluate_sign_ocr.py \
      --synthetic --font /tmp/tahoma.ttf --output /tmp/sign_ocr.json

The JSON is then classified by the backend sign rules:

  MMDB_SIGN_EVAL=path/to/sign_ocr.json go test -run TestSignEvaluation -v
"""

from __future__ import annotations

import argparse
import csv
import io
import json
import random
import statistics
import sys
import time
import unicodedata
from pathlib import Path

sys.path.insert(0, "/app")

SIGNS = [
    ("EXIT", "exit"),
    ("EMERGENCY EXIT", "emergency_exit"),
    ("ENTRANCE", "entrance"),
    ("NO ENTRY", "no_entry"),
    ("STOP", "stop"),
    ("CAUTION", "caution"),
    ("خروج", "exit"),
    ("مخرج", "exit"),
    ("مخرج طوارئ", "emergency_exit"),
    ("دخول", "entrance"),
    ("مدخل", "entrance"),
    ("ممنوع الدخول", "no_entry"),
    ("قف", "stop"),
    ("انتبه", "caution"),
    ("تحذير", "caution"),
    ("EXIT خروج", "exit"),
    ("NO ENTRY ممنوع الدخول", "no_entry"),
    ("NO PEDESTRIANS", "no_pedestrians"),
    ("ممنوع مرور المشاة", "no_pedestrians"),
    ("EXIT →", "exit"),
    ("← مخرج", "exit"),
    ("Room 204", "room"),
    ("غرفة 105", "room"),
    ("غرفة ٢٠٤", "room"),
    ("مكتب ١٢", "room"),
    ("قاعة 3", "room"),
    ("انتباه أرض مبللة", "caution"),
    ("خروج →", "exit"),
    ("STOP قف", "stop"),
    ("Toilets", ""),
    ("المصعد", ""),
    ("Coffee", ""),
    ("موقف سيارات", ""),
]
CONDITIONS = ["clean", "small", "dark", "tilt", "blur", "clutter"]
COLORS = {
    "exit": ("#15803d", "white"),
    "emergency_exit": ("#15803d", "white"),
    "entrance": ("#1d4ed8", "white"),
    "no_entry": ("#b91c1c", "white"),
    "stop": ("#b91c1c", "white"),
    "caution": ("#facc15", "black"),
    "no_pedestrians": ("#b91c1c", "white"),
    "room": ("#1e293b", "white"),
    "": ("white", "black"),
}


def shaped(text: str) -> str:
    import arabic_reshaper
    from bidi.algorithm import get_display

    if any("\u0600" <= ch <= "\u06ff" for ch in text):
        return get_display(arabic_reshaper.reshape(text))
    return text


def render(text: str, kind: str, condition: str, font_path: str, rng: random.Random):
    from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont

    scene = Image.new("RGB", (1280, 720), (rng.randint(150, 210),) * 3)
    draw = ImageDraw.Draw(scene)
    if condition == "clutter":
        for _ in range(40):
            x, y = rng.randint(0, 1280), rng.randint(0, 720)
            color = tuple(rng.randint(30, 230) for _ in range(3))
            if rng.random() < 0.5:
                draw.rectangle((x, y, x + rng.randint(20, 220), y + rng.randint(20, 160)), fill=color)
            else:
                draw.ellipse((x, y, x + rng.randint(20, 160), y + rng.randint(20, 160)), fill=color)
    size = 34 if condition == "small" else 96
    font = ImageFont.truetype(font_path, size)
    label = shaped(text)
    box = draw.textbbox((0, 0), label, font=font)
    width, height = box[2] - box[0] + size, box[3] - box[1] + size
    background, foreground = COLORS[kind]
    sign = Image.new("RGB", (width, height), background)
    sign_draw = ImageDraw.Draw(sign)
    sign_draw.text((width / 2, height / 2), label, font=font, fill=foreground, anchor="mm")
    if condition == "tilt":
        sign = sign.rotate(rng.choice([-14, 12]), expand=True, fillcolor=scene.getpixel((0, 0)))
    x = rng.randint(40, max(41, 1280 - sign.width - 40))
    y = rng.randint(40, max(41, 720 - sign.height - 40))
    scene.paste(sign, (x, y))
    if condition == "dark":
        scene = ImageEnhance.Brightness(scene).enhance(0.3)
        noise = Image.effect_noise((1280, 720), 22).convert("RGB")
        scene = Image.blend(scene, noise, 0.12)
    if condition == "blur":
        scene = scene.filter(ImageFilter.GaussianBlur(2.5))
    output = io.BytesIO()
    scene.save(output, format="JPEG", quality=85)
    return output.getvalue()


def normalized(text: str) -> str:
    text = unicodedata.normalize("NFKC", text).lower()
    text = "".join(ch for ch in text if not ("\u064b" <= ch <= "\u065f"))
    for source, target in (("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ة", "ه"), ("ى", "ي")):
        text = text.replace(source, target)
    return " ".join("".join(ch if ch.isalnum() else " " for ch in text).split())


def edit_distance(a, b) -> int:
    previous = list(range(len(b) + 1))
    for i, item_a in enumerate(a, 1):
        current = [i]
        for j, item_b in enumerate(b, 1):
            current.append(min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (item_a != item_b)))
        previous = current
    return previous[-1]


def score(expected: str, actual: str) -> dict:
    e, a = normalized(expected), normalized(actual)
    # Only the sign's own text is labelled; extra readings are counted
    # separately as false readings rather than inflating the error rates.
    words_e, words_a = e.split(), a.split()
    found = [w for w in words_a if w in words_e]
    cer = edit_distance(e, " ".join(found) if found else a) / max(1, len(e))
    wer = edit_distance(words_e, found if found else words_a) / max(1, len(words_e))
    false_words = [w for w in words_a if w not in words_e]
    return {"cer": min(cer, 1.0), "wer": min(wer, 1.0), "falseWords": false_words}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--synthetic", action="store_true")
    parser.add_argument("--photos", type=Path)
    parser.add_argument("--font", default="/tmp/tahoma.ttf")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    from ocr_processor import recognize_text

    samples = []
    if args.synthetic:
        rng = random.Random(7)
        for text, kind in SIGNS:
            for condition in CONDITIONS:
                samples.append(("synthetic", f"{text}|{condition}", text, kind, condition,
                                render(text, kind, condition, args.font, rng)))
    if args.photos:
        with (args.photos / "labels.csv").open(encoding="utf-8") as handle:
            for row in csv.DictReader(handle):
                path = args.photos / row["file"]
                samples.append(("photo", row["file"], row["text"], row.get("kind", ""),
                                row.get("condition", "photo"), path.read_bytes()))

    results = []
    for source, name, text, kind, condition, payload in samples:
        started = time.perf_counter()
        try:
            recognized = recognize_text(payload)
            ocr_text = recognized.get("text", "")
        except Exception as exc:  # an OCR failure is scored as no reading
            print(f"OCR failed on {name}: {type(exc).__name__}", flush=True)
            ocr_text = ""
        latency = (time.perf_counter() - started) * 1000
        results.append({"source": source, "name": name, "label": text, "kind": kind,
                        "condition": condition, "ocr": ocr_text, "latencyMs": round(latency),
                        **score(text, ocr_text)})
        print(f"{condition:8} {text[:24]:24} -> {ocr_text[:40]!r}", flush=True)

    summary = {}
    for condition in sorted({r["condition"] for r in results}):
        group = [r for r in results if r["condition"] == condition]
        summary[condition] = {
            "n": len(group),
            "meanCER": round(statistics.mean(r["cer"] for r in group), 3),
            "meanWER": round(statistics.mean(r["wer"] for r in group), 3),
            "falseReadings": sum(1 for r in group if r["falseWords"]),
            "medianLatencyMs": round(statistics.median(r["latencyMs"] for r in group)),
        }
    args.output.write_text(json.dumps({"summary": summary, "results": results},
                                      ensure_ascii=False, indent=1), encoding="utf-8")
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
