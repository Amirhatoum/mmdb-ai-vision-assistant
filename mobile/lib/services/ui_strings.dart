/// User-facing interface text for the primary assistant journey.
///
/// The interface follows the conversation language: Arabic selects Arabic
/// text and a right-to-left layout. Status messages produced elsewhere in
/// English are translated at display time; unknown messages are shown
/// unchanged rather than guessed.
class UiStrings {
  const UiStrings(this.arabic);

  factory UiStrings.forLanguage(String language) =>
      UiStrings(language.toLowerCase().startsWith('ar'));

  final bool arabic;

  String _t(String english, String arabicText) => arabic ? arabicText : english;

  String get cameraOn => _t('Camera on', 'الكاميرا تعمل');
  String get cameraOff => _t('Camera off', 'الكاميرا متوقفة');
  String get cameraIsOff => _t('Camera is off', 'الكاميرا متوقفة');
  String get connected => _t('Connected', 'متصل');
  String get reconnecting => _t('Reconnecting', 'إعادة الاتصال');
  String get disconnected => _t('Disconnected', 'غير متصل');

  String get startAssistant => _t('Start Assistant', 'ابدأ المساعد');
  String get stopAssistant => _t('Stop Assistant', 'أوقف المساعد');
  String get connecting => _t('Connecting...', 'جارٍ الاتصال...');
  String get stopping => _t('Stopping...', 'جارٍ الإيقاف...');
  String get stopReconnecting => _t('Stop reconnecting', 'أوقف إعادة الاتصال');
  String get startSemantics =>
      _t('Start Assistant and camera', 'تشغيل المساعد والكاميرا');
  String get stopSemantics => _t(
    'Stop Assistant and release camera resources',
    'إيقاف المساعد وتحرير الكاميرا',
  );

  String get ask => _t('Ask', 'اسأل');
  String get cancel => _t('Cancel', 'إلغاء');
  String get read => _t('Read', 'اقرأ');
  String get reading => _t('Reading', 'جارٍ القراءة');
  String get more => _t('More', 'المزيد');

  String get assistantTab => _t('Assistant', 'المساعد');
  String get memoriesTab => _t('My Memories', 'ذكرياتي');
  String get settingsTab => _t('Settings', 'الإعدادات');

  String get disclaimer => _t(
    'Assistive AI can be wrong. Continue using your usual mobility aids.',
    'قد يخطئ الذكاء الاصطناعي المساعد. استمر في استخدام وسائل التنقل المعتادة.',
  );
  String get noReadableText =>
      _t('No readable text found.', 'لم يتم العثور على نص مقروء.');
  String recognizedText(String text) =>
      _t('Recognized text: $text', 'النص المقروء: $text');
  String assistantAnswer(String text) =>
      _t('Assistant answer: $text', 'جواب المساعد: $text');

  static const Map<String, String> _microphone = {
    'Microphone listening for Start Assistant':
        'الميكروفون ينتظر عبارة ابدأ المساعد',
    'Microphone listening': 'الميكروفون يستمع',
    'Microphone idle': 'الميكروفون متوقف',
  };

  String microphone(String english) =>
      arabic ? (_microphone[english] ?? english) : english;

  static const Map<String, String> _status = {
    'Ready to start': 'جاهز للبدء',
    'Connecting...': 'جارٍ الاتصال...',
    'Live stream connected': 'البث المباشر متصل',
    'Live stream restored': 'تمت استعادة البث المباشر',
    'Finalizing restored connection...': 'جارٍ إكمال استعادة الاتصال...',
    'Restoring live connection...': 'جارٍ استعادة الاتصال المباشر...',
    'Connection interrupted': 'انقطع الاتصال',
    'Connection interrupted; recovery scheduled':
        'انقطع الاتصال؛ ستتم إعادة المحاولة',
    'Connection lost': 'فُقد الاتصال',
    'Reconnect attempt failed': 'فشلت محاولة إعادة الاتصال',
    'Unable to connect': 'تعذّر الاتصال',
    'Assistant stopped': 'تم إيقاف المساعد',
    'Stopping...': 'جارٍ الإيقاف...',
    'Paused — assistant stopped': 'إيقاف مؤقت — تم إيقاف المساعد',
    'Restart MMDB Vision': 'أعد تشغيل MMDB Vision',
    'Dashboard sharing disabled': 'تم إيقاف المشاركة مع لوحة التحكم',
  };

  static final RegExp _reconnectingIn = RegExp(
    r'^Reconnecting in (\d+)s \((\d+)/(\d+)\)$',
  );
  static final RegExp _restoring = RegExp(
    r'^Restoring connection \((\d+)/(\d+)\)\.\.\.$',
  );

  String status(String english) {
    if (!arabic) return english;
    final known = _status[english];
    if (known != null) return known;
    final reconnect = _reconnectingIn.firstMatch(english);
    if (reconnect != null) {
      return 'إعادة الاتصال خلال ${reconnect[1]} ث '
          '(${reconnect[2]}/${reconnect[3]})';
    }
    final restoring = _restoring.firstMatch(english);
    if (restoring != null) {
      return 'جارٍ استعادة الاتصال (${restoring[1]}/${restoring[2]})...';
    }
    return english;
  }
}
