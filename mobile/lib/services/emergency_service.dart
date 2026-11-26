import 'package:flutter/services.dart';

/// Lebanese Red Cross ambulance number.
const lebaneseRedCrossNumber = '140';

/// Opens the phone's own dialer or SMS composer. Nothing is ever dialled
/// or sent automatically: the app holds no CALL_PHONE or SEND_SMS
/// permission, so the user (or a helper) presses Call or Send. This keeps
/// emergency services from being called by mistake, including in tests.
class EmergencyService {
  EmergencyService({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('com.mmdbvision.mobile/emergency');

  final MethodChannel _channel;

  static final _phonePattern = RegExp(r'^\+?[0-9]{3,15}$');

  /// Strips spaces and dashes; returns null for anything that is not a
  /// plausible phone number.
  static String? normalizePhone(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\s\-()]'), '');
    return _phonePattern.hasMatch(cleaned) ? cleaned : null;
  }

  Future<bool> openDialer(String number) async {
    final phone = normalizePhone(number);
    if (phone == null) return false;
    return await _channel.invokeMethod<bool>('dial', {'number': phone}) ??
        false;
  }

  Future<bool> composeSms(String number, String message) async {
    final phone = normalizePhone(number);
    if (phone == null) return false;
    return await _channel.invokeMethod<bool>('composeSms', {
          'number': phone,
          'message': message,
        }) ??
        false;
  }

  /// The caregiver message, with an approximate map link when available.
  static String sosMessage({
    required String language,
    double? latitude,
    double? longitude,
  }) {
    final link = latitude == null || longitude == null
        ? null
        : 'https://maps.google.com/?q=${latitude.toStringAsFixed(5)},'
              '${longitude.toStringAsFixed(5)}';
    if (language.startsWith('ar')) {
      return 'رسالة طوارئ من MMDB Vision: بحاجة لمساعدة.'
          '${link == null ? ' الموقع غير متوفر.' : ' موقعي التقريبي: $link'}';
    }
    return 'MMDB Vision SOS: I need help.'
        '${link == null ? ' Location unavailable.' : ' My approximate location: $link'}';
  }
}
