"""Builds mobile/lib/services/command_phrases.dart and the keyword model's
keywords-mmdb.txt (run after tools/download_sherpa_kws_model.ps1): start/stop phrases in the
keyword model's own tokens (unigram Viterbi over bpe.model, verified against
the bundled keywords.txt examples)."""
import struct
import sys

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODEL = str(ROOT / "mobile" / "assets" / "models" / "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01")
OUT = str(ROOT / "mobile" / "lib" / "services" / "command_phrases.dart")


def varint(b, i):
    r = s = 0
    while True:
        c = b[i]; i += 1
        r |= (c & 0x7F) << s; s += 7
        if c < 0x80:
            return r, i


def fields(b):
    i = 0
    while i < len(b):
        key, i = varint(b, i)
        f, t = key >> 3, key & 7
        if t == 0:
            v, i = varint(b, i)
        elif t == 1:
            v = b[i:i + 8]; i += 8
        elif t == 2:
            n, i = varint(b, i); v = b[i:i + n]; i += n
        elif t == 5:
            v = b[i:i + 4]; i += 4
        else:
            raise ValueError(t)
        yield f, t, v


scores = {}
for f, t, v in fields(open(MODEL + "/bpe.model", 'rb').read()):
    if f == 1:
        piece, score = None, 0.0
        for f2, t2, v2 in fields(v):
            if f2 == 1:
                piece = v2.decode('utf-8')
            elif f2 == 2:
                score = struct.unpack('<f', v2)[0]
        scores[piece] = score
vocab = {line.split(' ')[0] for line in open(MODEL + "/tokens.txt", encoding='utf-8') if line.strip()}


def encode_word(w):
    text = '\u2581' + w
    n = len(text)
    best = [(-1e18, None)] * (n + 1)
    best[0] = (0.0, None)
    for end in range(1, n + 1):
        for start in range(max(0, end - 16), end):
            piece = text[start:end]
            if piece in scores and best[start][0] > -1e17:
                cand = best[start][0] + scores[piece]
                if cand > best[end][0]:
                    best[end] = (cand, start)
    out, end = [], n
    while end > 0:
        start = best[end][1]
        out.append(text[start:end]); end = start
    return out[::-1]


def tokens(phrase):
    out = []
    for w in phrase.upper().split():
        out += encode_word(w)
    missing = [p for p in out if p not in vocab]
    assert not missing, (phrase, missing)
    return ' '.join(out)


english_start = """START ASSISTANT|START THE ASSISTANT|START MY ASSISTANT|ASSISTANT START|START UP ASSISTANT
TURN ON ASSISTANT|TURN ON THE ASSISTANT|TURN THE ASSISTANT ON|ASSISTANT ON|ASSISTANT TURN ON
SWITCH ON ASSISTANT|SWITCH ON THE ASSISTANT|OPEN ASSISTANT|OPEN THE ASSISTANT|WAKE UP ASSISTANT
ASSISTANT WAKE UP|HEY ASSISTANT|HELLO ASSISTANT|OKAY ASSISTANT|BEGIN ASSISTANT
ACTIVATE ASSISTANT|ACTIVATE THE ASSISTANT|LAUNCH ASSISTANT|RUN ASSISTANT|ENABLE ASSISTANT
RESUME ASSISTANT|START CAMERA|START THE CAMERA|TURN ON CAMERA|TURN ON THE CAMERA
OPEN CAMERA|OPEN THE CAMERA|START VISION|START HELPING ME"""

english_stop = """STOP ASSISTANT|STOP THE ASSISTANT|STOP MY ASSISTANT|ASSISTANT STOP|ASSISTANT OFF
TURN OFF ASSISTANT|TURN OFF THE ASSISTANT|TURN THE ASSISTANT OFF|ASSISTANT TURN OFF|SWITCH OFF ASSISTANT
SWITCH OFF THE ASSISTANT|CLOSE ASSISTANT|CLOSE THE ASSISTANT|SHUT DOWN ASSISTANT|SHUT DOWN THE ASSISTANT
END ASSISTANT|QUIT ASSISTANT|EXIT ASSISTANT|PAUSE ASSISTANT|DISABLE ASSISTANT
DEACTIVATE ASSISTANT|GOODBYE ASSISTANT|BYE ASSISTANT|ASSISTANT GO TO SLEEP|STOP CAMERA
STOP THE CAMERA|TURN OFF CAMERA|TURN OFF THE CAMERA|CLOSE CAMERA|CLOSE THE CAMERA
STOP LISTENING|STOP VISION|STOP EVERYTHING|OFF ASSISTANT|OFF THE ASSISTANT|ASSISTANT TURN IT OFF"""

# Arabic, spelled as it sounds (the keyword model only knows English sounds).
# Several spellings per phrase so different accents land on one of them.
arabic_start = """SHAGHEL EL MUSAAED|SHAGGHEL EL MUSAAED|SHAGHLE EL MUSAAED|SHAGHEL AL MUSAED|SHAGEL EL MOSAED
BALLESH EL MUSAAED|BALESH AL MUSAED|BALLSH EL MOSAED|IBDA AL MUSAED|EBDA EL MUSAAED
EFTAH EL MUSAAED|IFTAH AL MUSAED|DAWWER EL MUSAAED|DAWER AL MUSAED|FAAEL EL MUSAAED
SHAGHEL EL CAMERA|EFTAH EL CAMERA|YALLA YA MUSAAED"""

arabic_stop = """TAFFI EL MUSAAED|TAFI AL MUSAED|TAFFEE EL MOSAED|TAFFIH EL MUSAAED|SAKKER EL MUSAAED
SAKER AL MUSAED|SAKKIR EL MOSAED|WAKKEF EL MUSAAED|WAKEF AL MUSAED|AWKEF AL MUSAED
OKEF EL MUSAAED|BATTEL EL MUSAAED|BATEL AL MUSAED|KHALAS YA MUSAAED|KHALAS EL MUSAAED
IQFEL AL MUSAED|AFFEL EL MUSAAED|TAFFI EL CAMERA|SAKKER EL CAMERA|WAKKEF EL CAMERA"""


def phrases(block):
    return [p.strip() for line in block.splitlines() for p in line.split('|') if p.strip()]


groups = [
    ('englishStartPhrases', 'START ASSISTANT', phrases(english_start), 'English ways to start.'),
    ('englishStopPhrases', 'STOP ASSISTANT', phrases(english_stop), 'English ways to stop.'),
    ('arabicStartPhrases', 'START ASSISTANT', phrases(arabic_start), 'Arabic start, spelled as it sounds (شغّل / بلّش / ابدأ / افتح / دوّر / فعّل المساعد).'),
    ('arabicStopPhrases', 'STOP ASSISTANT', phrases(arabic_stop), 'Arabic stop, spelled as it sounds (طفّي / سكّر / وقّف / أوقف / بطّل / خلص / اقفل المساعد).'),
]
seen = {}
lines = [
    '// GENERATED by gen_phrases (session scratchpad); edit the phrase lists',
    '// there and regenerate. Tokens are the keyword model\'s own pieces',
    '// (unigram Viterbi over its bpe.model); every token is in tokens.txt,',
    '// which test/command_phrases_test.dart checks again.',
    '',
]
count = 0
for name, result, items, doc in groups:
    lines.append(f'/// {doc}')
    lines.append(f'const {name} = <String, String>{{')
    for phrase in items:
        tok = tokens(phrase)
        if tok in seen:
            continue
        seen[tok] = phrase
        lines.append(f"  '{tok}': '{result}', // {phrase}")
        count += 1
    lines.append('};')
    lines.append('')
lines += [
    '/// Every start and stop phrase: listened for whenever the microphone is',
    '/// open (waiting for the wake word, during a question, and while an',
    '/// answer plays).',
    'const commandPhrases = <String, String>{',
    '  ...englishStartPhrases,',
    '  ...englishStopPhrases,',
    '  ...arabicStartPhrases,',
    '  ...arabicStopPhrases,',
    '};',
    '',
]
open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines))
open(MODEL + "/keywords-mmdb.txt", 'w', encoding='utf-8', newline='\n').write('\n'.join(seen) + '\n')
sys.stdout.reconfigure(encoding='utf-8')
print(count, 'phrases')
