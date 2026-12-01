/// Word matching for spoken commands that tolerates Whisper's small
/// mistakes, so a new mishearing ("طف المساعة" for "طفّي المساعد",
/// "assistance" for "assistant") does not break a command again.
///
/// A word matches a lexicon entry when it is equal, or when both have at
/// least [_fuzzyMinimumLength] letters, start with the same letter and
/// differ by one edit (insert, delete or replace one letter). Short words
/// must match exactly: "في" or "بس" one letter away from a command would
/// otherwise trigger it.
library;

const _fuzzyMinimumLength = 4;

/// Levenshtein distance, stopping early above [limit].
int editDistance(String a, String b, {int limit = 2}) {
  if ((a.length - b.length).abs() > limit) return limit + 1;
  var previous = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final current = List<int>.filled(b.length + 1, 0);
    current[0] = i;
    var rowMinimum = current[0];
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      current[j] = [
        previous[j] + 1,
        current[j - 1] + 1,
        previous[j - 1] + cost,
      ].reduce((x, y) => x < y ? x : y);
      if (current[j] < rowMinimum) rowMinimum = current[j];
    }
    if (rowMinimum > limit) return limit + 1;
    previous = current;
  }
  return previous[b.length];
}

/// [word] is in [lexicon], exactly or within one edit (see above).
bool lexiconMatch(String word, Set<String> lexicon) {
  if (lexicon.contains(word)) return true;
  if (word.length < _fuzzyMinimumLength) return false;
  for (final entry in lexicon) {
    if (entry.length < _fuzzyMinimumLength - 1 || entry[0] != word[0]) continue;
    if (editDistance(word, entry, limit: 1) <= 1) return true;
  }
  return false;
}

const _arabicPrefixes = [
  'وبال',
  'بال',
  'وال',
  'فال',
  'لل',
  'ال',
  'يا',
  'و',
  'ف',
  'ل',
];
const _assistantCores = {'مساعد', 'مساعده', 'مساعدي', 'مساعدنا', 'مساعدتي'};
const _englishAssistant = {'assistant', 'assistants', 'assistance'};

/// "المساعد", "يا مساعد", "المساعة", "مساعده", "assistance", ...
bool isAssistantWord(String word) {
  if (_englishAssistant.contains(word) ||
      editDistance(word, 'assistant', limit: 2) <= 2 && word.startsWith('as')) {
    return true;
  }
  for (final prefix in ['', ..._arabicPrefixes]) {
    if (!word.startsWith(prefix)) continue;
    final core = word.substring(prefix.length);
    if (core.length < 4) continue;
    if (_assistantCores.contains(core)) return true;
    if (core.startsWith('مس') &&
        _assistantCores.any(
          (entry) => editDistance(core, entry, limit: 1) <= 1,
        )) {
      return true;
    }
  }
  return false;
}
