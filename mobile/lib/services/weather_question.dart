/// Mirrors the backend weather intent so the phone shares an approximate
/// location only with weather questions, never with other questions.
bool isWeatherQuestion(String question) {
  final text =
      ' ${question.toLowerCase().replaceAll(RegExp(r'[؟?،,.!]'), ' ')} ';
  const latin = [
    'weather',
    'temperature',
    'forecast',
    'raining',
    'rain today',
    'will it rain',
    'is it hot',
    'is it cold',
  ];
  const arabic = ['طقس', 'الجو', 'حرارة', 'شتي', 'بتشتي', 'مطر', 'تمطر', 'شوب'];
  // Whisper misspellings of طقس, matched as whole words only.
  const misheard = [
    'تقس',
    'التقس',
    'طئس',
    'الطئس',
    'طأس',
    'الطأس',
    'طقص',
    'الطقص',
  ];
  return latin.any((cue) => text.contains(' $cue')) ||
      arabic.any(text.contains) ||
      misheard.any((cue) => text.contains(' $cue '));
}

/// About 1 km precision: enough for a forecast, not a precise position.
double approximateCoordinate(double value) =>
    (value * 100).roundToDouble() / 100;
