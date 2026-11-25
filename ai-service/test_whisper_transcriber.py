import io
import json
import unittest
import wave

from whisper_transcriber import WhisperCppTranscriber


def make_wave(seconds: float = 0.5, sample_rate: int = 16000) -> bytes:
    output = io.BytesIO()
    with wave.open(output, "wb") as target:
        target.setnchannels(1)
        target.setsampwidth(2)
        target.setframerate(sample_rate)
        target.writeframes(b"\x00\x00" * round(seconds * sample_rate))
    return output.getvalue()


class WhisperCppTranscriberTests(unittest.TestCase):
    def test_validates_bounded_mobile_pcm_wave(self):
        self.assertEqual(WhisperCppTranscriber.validate_wave(make_wave()), 0.5)
        with self.assertRaisesRegex(ValueError, "16 kHz"):
            WhisperCppTranscriber.validate_wave(make_wave(sample_rate=8000))

    def test_reads_and_bounds_whisper_json(self):
        import tempfile
        from pathlib import Path

        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary) / "transcript.json"
            output.write_text(
                json.dumps(
                    {
                        "result": {"language": "ar"},
                        "transcription": [
                            {"text": " مرحبا  "},
                            {"text": " بكم "},
                        ],
                    },
                    ensure_ascii=False,
                ),
                encoding="utf-8",
            )
            self.assertEqual(
                WhisperCppTranscriber._read_output(output),
                ("مرحبا بكم", "ar"),
            )

    def test_wake_context_never_biases_decoding_with_activation_phrases(self):
        from pathlib import Path

        transcriber = WhisperCppTranscriber(binary="whisper-cli", model="model.bin")
        for language in ("ar", "en", "auto"):
            wake = transcriber.build_command(
                Path("in.wav"), Path("out"), language, "wake"
            )
            question = transcriber.build_command(
                Path("in.wav"), Path("out"), language, "question"
            )
            self.assertEqual(wake, question)
            self.assertNotIn("--prompt", wake)
            self.assertFalse(any("المساعد" in part for part in wake))

    def test_rejects_unknown_speech_context_before_inference(self):
        transcriber = WhisperCppTranscriber(binary="missing", model="missing")
        with self.assertRaisesRegex(ValueError, "context"):
            transcriber.transcribe(make_wave(), "ar", "background")


if __name__ == "__main__":
    unittest.main()
