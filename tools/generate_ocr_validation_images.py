"""Generate deterministic English and mixed-script OCR validation fixtures."""

from __future__ import annotations

import argparse
from pathlib import Path

import arabic_reshaper
from bidi.algorithm import get_display
from PIL import Image, ImageDraw, ImageFont


def font(path: Path, size: int) -> ImageFont.FreeTypeFont:
    if not path.is_file():
        raise FileNotFoundError(f"Font does not exist: {path}")
    return ImageFont.truetype(str(path), size)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--font", type=Path, required=True)
    parser.add_argument("--arabic-sample", type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)

    heading = font(args.font, 96)
    body = font(args.font, 52)

    sign = Image.new("RGB", (1000, 520), "white")
    draw = ImageDraw.Draw(sign)
    draw.rounded_rectangle((40, 40, 960, 480), radius=45, fill="#b91c1c")
    draw.text((500, 110), "STOP", font=heading, fill="white", anchor="ma")
    draw.text((500, 300), "EXIT 24", font=heading, fill="white", anchor="ma")
    sign.save(args.output / "english_sign.png")

    document = Image.new("RGB", (1200, 700), "white")
    draw = ImageDraw.Draw(document)
    draw.text((70, 60), "MMDB VISION", font=heading, fill="black")
    draw.text((70, 210), "Accessible navigation assistant", font=body, fill="black")
    draw.text((70, 310), "Emergency exit: Gate 24", font=body, fill="black")
    draw.text((70, 410), "Read signs and documents", font=body, fill="black")
    document.save(args.output / "english_document.png")

    arabic_sign = Image.new("RGB", (1200, 560), "white")
    draw = ImageDraw.Draw(arabic_sign)
    draw.rounded_rectangle((40, 40, 1160, 520), radius=45, fill="#14532d")
    for y, text in (
        (120, "مرحبا بكم في بيروت"),
        (330, "مخرج ٢٤"),
    ):
        visual = get_display(arabic_reshaper.reshape(text))
        draw.text((600, y), visual, font=heading, fill="white", anchor="ma")
    arabic_sign.save(args.output / "arabic_sign.png")

    if args.arabic_sample:
        if not args.arabic_sample.is_file():
            raise FileNotFoundError(
                f"Arabic sample does not exist: {args.arabic_sample}"
            )
        with Image.open(args.arabic_sample) as source:
            arabic = source.convert("RGB")
        mixed = Image.new("RGB", (max(1200, arabic.width + 80), 700), "white")
        visual = get_display(arabic_reshaper.reshape("مرحبا بكم في بيروت"))
        draw = ImageDraw.Draw(mixed)
        draw.text(
            (mixed.width // 2, 100),
            visual,
            font=heading,
            fill="black",
            anchor="ma",
        )
        draw.text(
            (mixed.width // 2, 430),
            "MMDB EXIT 24",
            font=heading,
            fill="black",
            anchor="ma",
        )
        mixed.save(args.output / "mixed_arabic_english.png")


if __name__ == "__main__":
    main()
