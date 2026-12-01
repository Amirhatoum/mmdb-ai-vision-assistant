# Speech recognition benchmark: Whisper vs ElevenLabs Scribe (2026-12-01)

Why: on the TECNO KF8 the local Whisper (small, Q8_0) misheard Lebanese
Arabic ("أنا منيح" as "أرم لي") and twice got stuck repeating one word
("عشرة عشرة ...", 8.5 s for an 8.6 s clip).

## Method

- 20 typical assistant questions: 12 Lebanese Arabic, 8 English.
- Audio: spoken by two Lebanese ElevenLabs voices (Mimi, Fadi; alternating),
  converted to 16 kHz mono PCM WAV, 0.3 s lead-in. Each clip also with pink
  room noise mixed in (about 12 dB below the speech).
- Whisper: the app's own speech service exactly as used for questions
  (`/speech/transcribe`, small Q8_0, 6 threads, greedy, no fallback, fitted
  audio context), called from the backend container.
- Scribe: ElevenLabs `scribe_v1`, language given (ara / eng), called from the
  backend container.
- Error rates after normalisation (diacritics removed, alef/ta marbuta/ya
  unified, punctuation removed). Time = full request time.

Limits: synthetic voices are cleaner than a real person in a room, and 20
clips are a small set. Real phone audio is harder for both engines. Spelling
variants of the same Lebanese word (هلق / هلأ, عالأرض / على الأرض) count as
errors here although the meaning is right.

## Results

| Language | Audio | Engine | Word error | Char error | Exactly right | Median time | Max time |
|---|---|---|---|---|---|---|---|
| Arabic | clean | Whisper | 0.49 | 0.16 | 1/12 | 0.99 s | 1.14 s |
| Arabic | clean | **Scribe** | **0.29** | **0.10** | **5/12** | 0.94 s | 1.34 s |
| Arabic | noisy | Whisper | 0.72 | 0.36 | 0/12 | 1.02 s | 1.17 s |
| Arabic | noisy | **Scribe** | **0.30** | **0.11** | **4/12** | 1.12 s | 2.03 s |
| English | clean | Whisper | 0.00 | 0.00 | 8/8 | 0.91 s | 0.98 s |
| English | clean | Scribe | 0.00 | 0.00 | 8/8 | 0.74 s | 1.10 s |
| English | noisy | Whisper | 0.00 | 0.00 | 8/8 | 1.04 s | 1.10 s |
| English | noisy | Scribe | 0.00 | 0.00 | 8/8 | 0.77 s | 1.07 s |

Examples (clean Arabic):

| Said | Whisper | Scribe |
|---|---|---|
| وين حطيت المفاتيح؟ | وانحطيت المفتاح | وين حطيت المفاتيح؟ |
| في حدا قدامي؟ | في حضاء الدمي | فيه حدا قدامي؟ |
| وين شفت الصحن والملعقة؟ | وين شفت الصحن والملعق | وين شفت الصحن والملعقة؟ |
| كيف الطقس اليوم؟ | كيف تقسى اليوم؟ | كيف الطقس اليوم؟ |
| شو لون الكنباية يلي حدي؟ | شلون الكنبية يلي حدي؟ | شو لون الكنباية يلي حدي؟ |
| بقبل، فيك تشوف الكاميرا | بابل فيكة شوف الكاميرا | Bubble، فيك تشوف الـ camera |

## Decision

Scribe for questions in both languages when the user turns on
"Better speech recognition (ElevenLabs)" (off by default: the question audio
leaves the server). Arabic errors drop from 49% to 29% (clean) and from 72%
to 30% (noise) at the same speed; English is equal. Whisper stays as the
automatic fallback (any Scribe error or more than 6 s) and is the only engine
when the switch is off. Start/stop words, interruptions and idle room sound
are never sent to ElevenLabs. Daily cloud audio limit:
`MMDB_ELEVENLABS_STT_DAILY_SECONDS` (default 1200 s).

Whisper keeps two guards for when it is used: no temperature fallback (a
1.6 s clip took 14.6 s with retries) and the phone discards repetition loops.
