import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';

/// Short earcons that tell a blind user the assistant started or stopped,
/// followed by the same message spoken in Arabic and English.
///
/// The tones are synthesised in memory (no asset files): a rising
/// three-note chime for "started" and a falling two-note chime for "stopped",
/// so the two are distinguishable without hearing the words.

enum AssistantCueKind { started, stopped }

class AssistantCuePhrases {
  final String arabic;
  final String english;

  const AssistantCuePhrases(this.arabic, this.english);

  static AssistantCuePhrases of(AssistantCueKind kind) =>
      kind == AssistantCueKind.started
      ? const AssistantCuePhrases('المساعد اشتغل.', 'Assistant started.')
      : const AssistantCuePhrases('المساعد وقف.', 'Assistant stopped.');

  /// Both phrases, the interface language first.
  List<({String text, String language})> ordered(String interfaceLanguage) {
    final arabicFirst = interfaceLanguage != 'en';
    final ar = (text: arabic, language: 'ar');
    final en = (text: english, language: 'en');
    return arabicFirst ? [ar, en] : [en, ar];
  }
}

/// Notes in Hz and their lengths in milliseconds.
List<(double, int)> assistantCueNotes(AssistantCueKind kind) =>
    kind == AssistantCueKind.started
    ? const [(523.25, 110), (659.25, 110), (783.99, 190)] // C5 E5 G5
    : const [(783.99, 140), (523.25, 220)]; // G5 C5

/// 16-bit mono PCM WAV with short fades so the notes do not click.
Uint8List assistantCueWav(AssistantCueKind kind, {int sampleRate = 22050}) {
  final samples = <int>[];
  for (final (frequency, milliseconds) in assistantCueNotes(kind)) {
    final count = sampleRate * milliseconds ~/ 1000;
    final fade = math.min(count ~/ 4, sampleRate * 12 ~/ 1000);
    for (var index = 0; index < count; index++) {
      var envelope = 1.0;
      if (index < fade) envelope = index / fade;
      if (index > count - fade) envelope = (count - index) / fade;
      final value =
          math.sin(2 * math.pi * frequency * index / sampleRate) *
          envelope *
          0.45;
      samples.add((value * 32767).round());
    }
    samples.addAll(List.filled(sampleRate * 25 ~/ 1000, 0));
  }
  final dataBytes = samples.length * 2;
  final bytes = ByteData(44 + dataBytes);
  void ascii(int offset, String text) {
    for (var index = 0; index < text.length; index++) {
      bytes.setUint8(offset + index, text.codeUnitAt(index));
    }
  }

  ascii(0, 'RIFF');
  bytes.setUint32(4, 36 + dataBytes, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, 1, Endian.little);
  bytes.setUint32(24, sampleRate, Endian.little);
  bytes.setUint32(28, sampleRate * 2, Endian.little);
  bytes.setUint16(32, 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  bytes.setUint32(40, dataBytes, Endian.little);
  for (var index = 0; index < samples.length; index++) {
    bytes.setInt16(44 + index * 2, samples[index], Endian.little);
  }
  return bytes.buffer.asUint8List();
}

class AssistantCuePlayer {
  AudioPlayer? _player;

  /// Plays the tone and returns when it has finished (bounded at 2 s).
  Future<void> play(AssistantCueKind kind) async {
    try {
      final player = _player ??= AudioPlayer();
      await player.stop();
      final done = player.onPlayerComplete.first;
      await player.play(
        BytesSource(assistantCueWav(kind), mimeType: 'audio/wav'),
      );
      await done.timeout(const Duration(seconds: 2), onTimeout: () {});
    } catch (_) {
      // The spoken phrase that follows still tells the user.
    }
  }

  Future<void> dispose() async {
    final player = _player;
    _player = null;
    await player?.dispose();
  }
}
