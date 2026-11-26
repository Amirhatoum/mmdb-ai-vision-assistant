/// Spoken text for an important sign confirmed by the backend.
String? importantSignAnnouncement(String kind, String language) {
  final arabic = language.startsWith('ar');
  const english = {
    'emergency_exit': 'Emergency exit sign ahead.',
    'exit': 'Exit sign ahead.',
    'entrance': 'Entrance sign ahead.',
    'no_entry': 'No entry sign ahead.',
    'stop': 'Stop sign ahead.',
    'caution': 'Caution sign ahead.',
  };
  const lebanese = {
    'emergency_exit': 'في لافتة مخرج طوارئ قدامك.',
    'exit': 'في لافتة خروج قدامك.',
    'entrance': 'في لافتة مدخل قدامك.',
    'no_entry': 'في لافتة ممنوع الدخول قدامك.',
    'stop': 'في لافتة قف قدامك.',
    'caution': 'في لافتة تحذير قدامك، انتبه.',
  };
  return arabic ? lebanese[kind] : english[kind];
}

/// Allowed repeat intervals for the same sign, in seconds.
const importantSignRepeatChoices = [30, 60, 120, 300];
