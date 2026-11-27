"""Wake, stop and voice statistics from a phone voice-trace log.

Record while testing:
    adb -s <device> logcat -v time -s flutter:I > voice_trace.log
Then:
    python tools/voice_trace_stats.py voice_trace.log

Reads the MMDB_VOICE lines the development build prints (no audio, only
events and the recognised text). Reports, per language:
  * wake attempts (utterances heard while idle), starts, misses;
  * stop commands routed and stop latency, from the end of the utterance
    (recorder stopped, about 1.2 s after the last word) to "assistant
    stopped", plus 1.2 s for the trailing-silence wait;
  * transcription time (median, p95);
  * which voice spoke: natural, natural failures, phone fallbacks.
False activations are starts with no start phrase in the transcript.
"""
import re
import statistics
import sys
from datetime import datetime

LINE = re.compile(r"^(\d\d-\d\d) (\d\d:\d\d:\d\d\.\d+).*MMDB_VOICE (.*)$")
SILENCE_WAIT_MS = 1200


def stamp(day, clock):
    return datetime.strptime(f"2026-{day} {clock}", "%Y-%m-%d %H:%M:%S.%f")


def pct(values, p):
    if not values:
        return None
    values = sorted(values)
    return values[min(len(values) - 1, round(p / 100 * (len(values) - 1)))]


def main(path):
    events = []
    for raw in open(path, encoding="utf-8", errors="replace"):
        match = LINE.match(raw.strip())
        if match:
            events.append((stamp(match.group(1), match.group(2)), match.group(3)))

    transcribe = {"wake": [], "question": []}
    wake = {"heard": 0, "start": 0, "texts": []}
    stops = []
    stop_routes = 0
    voices = {"natural": 0, "natural failed": 0, "phone": 0, "phone fallback": 0}
    last_end = None
    last_text = ""
    false_starts = []
    for when, event in events:
        if event.startswith("utterance end"):
            last_end = when
        elif event.startswith("transcribed"):
            ms = re.search(r"ms=(\d+)", event)
            context = re.search(r"context=(\w+)", event)
            text = re.search(r'text="(.*)"$', event)
            last_text = text.group(1) if text else ""
            if ms and context and context.group(1) in transcribe:
                transcribe[context.group(1)].append(int(ms.group(1)))
        elif event.startswith("wake heard"):
            wake["heard"] += 1
            if "action=startAssistant" in event:
                wake["start"] += 1
                if not re.search(r"مساعد|assistant|اسيستنت|اسستنت", last_text, re.I):
                    false_starts.append(last_text)
            else:
                wake["texts"].append(last_text)
        elif event.startswith("route action=stopAssistant"):
            stop_routes += 1
            stop_from = last_end
        elif event.startswith("assistant stopped") and stop_routes and last_end:
            stops.append((when - stop_from).total_seconds() * 1000 + SILENCE_WAIT_MS)
        elif event.startswith("voice natural failed"):
            voices["natural failed"] += 1
        elif event.startswith("voice natural"):
            voices["natural"] += 1
        elif event.startswith("voice phone fallback=true"):
            voices["phone fallback"] += 1
        elif event.startswith("voice phone"):
            voices["phone"] += 1

    print(f"events: {len(events)}")
    print(f"wake: {wake['heard']} utterances while idle, {wake['start']} starts, "
          f"{wake['heard'] - wake['start']} not recognised as start")
    for text in wake["texts"][-15:]:
        print(f"   not a start: {text!r}")
    print(f"false activations (start without a start phrase): {len(false_starts)} {false_starts[:5]}")
    for context, values in transcribe.items():
        if values:
            print(f"transcription {context}: n={len(values)} median={statistics.median(values):.0f} ms "
                  f"p95={pct(values, 95)} ms")
    if stops:
        print(f"stop: n={len(stops)} median={statistics.median(stops):.0f} ms p95={pct(stops, 95):.0f} ms "
              f"(from the last word, including {SILENCE_WAIT_MS} ms silence wait)")
    print("voices:", voices)


if __name__ == "__main__":
    main(sys.argv[1])
