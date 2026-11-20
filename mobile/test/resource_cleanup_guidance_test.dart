import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/resource_cleanup_guidance.dart';

void main() {
  test('English cleanup guidance states attempt and safe next action', () {
    final guidance = ResourceCleanupGuidance.forLanguage('en');

    expect(guidance.displayMessage, contains('release were still attempted'));
    expect(guidance.spokenMessage, contains('Close MMDB Vision'));
    expect(guidance.spokenMessage, contains('privacy indicator'));
  });

  test('Arabic cleanup guidance is localized and names privacy state', () {
    final guidance = ResourceCleanupGuidance.forLanguage('ar-LB');

    expect(guidance.displayMessage, contains('الكاميرا والميكروفون'));
    expect(guidance.spokenMessage, contains('مؤشر الخصوصية'));
    expect(guidance.spokenMessage, isNot(contains('Resource cleanup')));
  });
}
