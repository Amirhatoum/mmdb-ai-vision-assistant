import 'command_lexicon.dart';

/// The spoken answer to "may (caregiver) see your camera?": 'yes', 'no' or
/// null (not understood). "No" wins when both appear ("no, I don't accept"),
/// so a misheard answer never shares the camera.
String? consentVoiceChoice(String heard) {
  final text = ' ${heard.toLowerCase().replaceAll(RegExp(r'[.,!?؟،]'), ' ')} '
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll(RegExp(r'\s+'), ' ');
  const no = [
    ' no ',
    ' nope ',
    'not now',
    "don't",
    'do not',
    'decline',
    'refuse',
    ' لا ',
    ' لأ ',
    'لا شكرا',
    'مش هلق',
    'مش هلأ',
    'ما بدي',
    'مابدي',
    'بعدين',
    'ارفض',
    'رفض',
    'مش موافق',
    'ما بقبل',
    'مابقبل',
    'مش بقبل',
    'ما بوافق',
    'مش رح اقبل',
  ];
  const yes = [
    ' yes ',
    ' yeah ',
    ' yep ',
    'accept',
    ' sure ',
    ' ok ',
    'okay',
    ' نعم ',
    ' اي ',
    ' ايه ',
    ' ايوا ',
    ' ايوه ',
    ' اكيد ',
    'موافق',
    'وافق',
    'اقبل',
    'قبلت',
    ' تفضل ',
    ' ماشي ',
    // Lebanese "I accept" and Whisper's spellings of it and of «نعم»
    // heard on the TECNO: «أبقبل», «نام».
    'بقبل',
    'بوافق',
    ' نام ',
    ' ناعم ',
    ' نعام ',
  ];
  if (no.any(text.contains)) return 'no';
  if (yes.any(text.contains)) return 'yes';
  for (final word in text.trim().split(' ')) {
    if (lexiconMatch(word, const {'موافق', 'بوافق', 'accept'})) return 'yes';
  }
  return null;
}
