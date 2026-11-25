import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/ui_strings.dart';

void main() {
  test('English interface is unchanged', () {
    const strings = UiStrings(false);
    expect(strings.startAssistant, 'Start Assistant');
    expect(strings.status('Live stream connected'), 'Live stream connected');
    expect(strings.microphone('Microphone idle'), 'Microphone idle');
  });

  test('Arabic interface translates fixed labels and known statuses', () {
    final strings = UiStrings.forLanguage('ar');
    expect(strings.startAssistant, 'ابدأ المساعد');
    expect(strings.stopAssistant, 'أوقف المساعد');
    expect(strings.status('Live stream connected'), 'البث المباشر متصل');
    expect(
      strings.microphone('Microphone listening for Start Assistant'),
      'الميكروفون ينتظر عبارة ابدأ المساعد',
    );
  });

  test('Arabic interface translates dynamic reconnect statuses', () {
    const strings = UiStrings(true);
    expect(
      strings.status('Reconnecting in 4s (2/4)'),
      'إعادة الاتصال خلال 4 ث (2/4)',
    );
    expect(
      strings.status('Restoring connection (3/4)...'),
      'جارٍ استعادة الاتصال (3/4)...',
    );
  });

  test('unknown statuses are shown unchanged rather than guessed', () {
    const strings = UiStrings(true);
    expect(
      strings.status('Some new backend message'),
      'Some new backend message',
    );
  });
}
