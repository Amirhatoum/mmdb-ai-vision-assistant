/// One sign confirmed by the backend.
class ImportantSign {
  final String kind;
  final String? detail; // room number
  final String? direction; // left, right, ahead

  const ImportantSign(this.kind, {this.detail, this.direction});

  static final _safeDetail = RegExp(r'^[0-9]{1,4}[A-Za-z]?$');

  /// Parses a `vision.sign` message, ignoring malformed fields.
  static ImportantSign? fromMessage(Map<String, dynamic> message) {
    final kind = message['kind'];
    if (kind is! String || kind.isEmpty || kind.length > 32) return null;
    final detail = message['detail'];
    final direction = message['direction'];
    return ImportantSign(
      kind,
      detail: detail is String && _safeDetail.hasMatch(detail) ? detail : null,
      direction:
          direction is String &&
              const {'left', 'right', 'ahead'}.contains(direction)
          ? direction
          : null,
    );
  }
}

/// Spoken text for an important sign confirmed by the backend.
String? importantSignAnnouncement(
  String kind,
  String language, {
  String? detail,
  String? direction,
}) {
  final arabic = language.startsWith('ar');
  const english = {
    'emergency_exit': 'Emergency exit sign ahead',
    'exit': 'Exit sign ahead',
    'entrance': 'Entrance sign ahead',
    'no_entry': 'No entry sign ahead',
    'no_pedestrians': 'No pedestrians sign ahead. Be careful',
    'stop': 'Stop sign ahead',
    'caution': 'Caution sign ahead',
  };
  const lebanese = {
    'emergency_exit': 'في لافتة مخرج طوارئ قدامك',
    'exit': 'في لافتة خروج قدامك',
    'entrance': 'في لافتة مدخل قدامك',
    'no_entry': 'في لافتة ممنوع الدخول قدامك',
    'no_pedestrians': 'في لافتة ممنوع مرور المشاة قدامك، انتبه',
    'stop': 'في لافتة قف قدامك',
    'caution': 'في لافتة تحذير قدامك، انتبه',
  };
  String? base;
  if (kind == 'room') {
    if (detail == null) return null;
    base = arabic
        ? 'في لافتة غرفة رقم $detail قدامك'
        : 'Room $detail sign ahead';
  } else {
    base = arabic ? lebanese[kind] : english[kind];
  }
  if (base == null) return null;
  final pointing = switch (direction) {
    'left' => arabic ? '، السهم لليسار' : ', pointing left',
    'right' => arabic ? '، السهم لليمين' : ', pointing right',
    'ahead' => arabic ? '، السهم لقدّام' : ', pointing ahead',
    _ => '',
  };
  return '$base$pointing.';
}

/// Allowed repeat intervals for the same sign, in seconds.
const importantSignRepeatChoices = [30, 60, 120, 300];
