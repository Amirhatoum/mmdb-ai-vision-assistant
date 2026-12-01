import 'package:shared_preferences/shared_preferences.dart';

class AssistantPreferences {
  const AssistantPreferences({
    this.speechLanguage = 'en',
    this.memoryEnabled = false,
    this.semanticMemoryConsent = false,
    this.protectedMediaConsent = false,
    this.locationMemoryConsent = false,
    this.dashboardLiveConsent = false,
    this.cloudImageConsent = false,
    this.naturalVoiceEnabled = false,
    this.handsFreeEnabled = true,
    this.signAnnouncementsEnabled = true,
    this.signRepeatSeconds = 60,
    this.caregiverPhone = '',
    this.fallCheckEnabled = false,
    this.obstacleWarningsEnabled = true,
    this.cloudArabicSpeech = false,
  });

  final String speechLanguage;
  final bool memoryEnabled;
  final bool semanticMemoryConsent;
  final bool protectedMediaConsent;
  final bool locationMemoryConsent;
  final bool dashboardLiveConsent;
  final bool cloudImageConsent;
  final bool naturalVoiceEnabled;
  final bool handsFreeEnabled;
  final bool signAnnouncementsEnabled;
  final int signRepeatSeconds;

  /// Trusted caregiver's phone number for SOS; empty until the user sets it.
  final String caregiverPhone;

  /// Experimental suspected-fall check; off unless the user turns it on.
  final bool fallCheckEnabled;

  /// Spoken "careful, a chair ahead" warnings from depth; on by default.
  final bool obstacleWarningsEnabled;

  /// Arabic questions transcribed by ElevenLabs instead of the local
  /// Whisper; off unless the user turns it on (the audio leaves the server).
  final bool cloudArabicSpeech;

  AssistantPreferences normalized() {
    final language = const {'auto', 'ar', 'en'}.contains(speechLanguage)
        ? speechLanguage
        : 'en';
    return AssistantPreferences(
      speechLanguage: language,
      memoryEnabled: memoryEnabled,
      semanticMemoryConsent: memoryEnabled && semanticMemoryConsent,
      protectedMediaConsent: memoryEnabled && protectedMediaConsent,
      locationMemoryConsent: memoryEnabled && locationMemoryConsent,
      dashboardLiveConsent: dashboardLiveConsent,
      cloudImageConsent: cloudImageConsent,
      naturalVoiceEnabled: naturalVoiceEnabled,
      handsFreeEnabled: handsFreeEnabled,
      signAnnouncementsEnabled: signAnnouncementsEnabled,
      signRepeatSeconds: const [30, 60, 120, 300].contains(signRepeatSeconds)
          ? signRepeatSeconds
          : 60,
      caregiverPhone: caregiverPhone.trim().length <= 20
          ? caregiverPhone.trim()
          : '',
      fallCheckEnabled: fallCheckEnabled,
      obstacleWarningsEnabled: obstacleWarningsEnabled,
      cloudArabicSpeech: cloudArabicSpeech,
    );
  }
}

abstract interface class AssistantPreferenceStore {
  Future<bool?> getBool(String key);
  Future<String?> getString(String key);
  Future<void> setBool(String key, bool value);
  Future<void> setString(String key, String value);
}

class SharedAssistantPreferenceStore implements AssistantPreferenceStore {
  SharedAssistantPreferenceStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _preferences;

  @override
  Future<bool?> getBool(String key) => _preferences.getBool(key);

  @override
  Future<String?> getString(String key) => _preferences.getString(key);

  @override
  Future<void> setBool(String key, bool value) =>
      _preferences.setBool(key, value);

  @override
  Future<void> setString(String key, String value) =>
      _preferences.setString(key, value);
}

class AssistantPreferencesService {
  AssistantPreferencesService([this._store]);

  static const _prefix = 'mmdb.assistant.preferences.v1.';
  static const _speechLanguage = '${_prefix}speechLanguage';
  static const _memoryEnabled = '${_prefix}memoryEnabled';
  static const _semanticMemoryConsent = '${_prefix}semanticMemoryConsent';
  static const _protectedMediaConsent = '${_prefix}protectedMediaConsent';
  static const _locationMemoryConsent = '${_prefix}locationMemoryConsent';
  static const _dashboardLiveConsent = '${_prefix}dashboardLiveConsent';
  static const _cloudImageConsent = '${_prefix}cloudImageConsent';
  static const _naturalVoiceEnabled = '${_prefix}naturalVoiceEnabled';
  static const _handsFreeEnabled = '${_prefix}handsFreeEnabled';
  static const _signAnnouncements = '${_prefix}signAnnouncementsEnabled';
  static const _signRepeatSeconds = '${_prefix}signRepeatSeconds';
  static const _caregiverPhone = '${_prefix}caregiverPhone';
  static const _fallCheck = '${_prefix}fallCheckEnabled';
  static const _obstacleWarnings = '${_prefix}obstacleWarningsEnabled';
  static const _cloudArabicSpeech = '${_prefix}cloudArabicSpeech';

  AssistantPreferenceStore? _store;
  Future<void> _pendingSave = Future<void>.value();

  AssistantPreferenceStore get _activeStore =>
      _store ??= SharedAssistantPreferenceStore();

  Future<AssistantPreferences> load() async {
    final values = await Future.wait<Object?>([
      _activeStore.getString(_speechLanguage),
      _activeStore.getBool(_memoryEnabled),
      _activeStore.getBool(_semanticMemoryConsent),
      _activeStore.getBool(_protectedMediaConsent),
      _activeStore.getBool(_locationMemoryConsent),
      _activeStore.getBool(_dashboardLiveConsent),
      _activeStore.getBool(_cloudImageConsent),
      _activeStore.getBool(_naturalVoiceEnabled),
      _activeStore.getBool(_handsFreeEnabled),
      _activeStore.getBool(_signAnnouncements),
      _activeStore.getString(_signRepeatSeconds),
      _activeStore.getString(_caregiverPhone),
      _activeStore.getBool(_fallCheck),
      _activeStore.getBool(_obstacleWarnings),
      _activeStore.getBool(_cloudArabicSpeech),
    ]);
    return AssistantPreferences(
      speechLanguage: values[0] as String? ?? 'en',
      memoryEnabled: values[1] as bool? ?? false,
      semanticMemoryConsent: values[2] as bool? ?? false,
      protectedMediaConsent: values[3] as bool? ?? false,
      locationMemoryConsent: values[4] as bool? ?? false,
      dashboardLiveConsent: values[5] as bool? ?? false,
      cloudImageConsent: values[6] as bool? ?? false,
      naturalVoiceEnabled: values[7] as bool? ?? false,
      handsFreeEnabled: values[8] as bool? ?? true,
      signAnnouncementsEnabled: values[9] as bool? ?? true,
      signRepeatSeconds: int.tryParse(values[10] as String? ?? '') ?? 60,
      caregiverPhone: values[11] as String? ?? '',
      fallCheckEnabled: values[12] as bool? ?? false,
      obstacleWarningsEnabled: values[13] as bool? ?? true,
      cloudArabicSpeech: values[14] as bool? ?? false,
    ).normalized();
  }

  Future<void> save(AssistantPreferences preferences) {
    final value = preferences.normalized();
    final operation = _pendingSave.then((_) => _write(value));
    _pendingSave = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _write(AssistantPreferences value) async {
    await Future.wait<void>([
      _activeStore.setString(_speechLanguage, value.speechLanguage),
      _activeStore.setBool(_memoryEnabled, value.memoryEnabled),
      _activeStore.setBool(_semanticMemoryConsent, value.semanticMemoryConsent),
      _activeStore.setBool(_protectedMediaConsent, value.protectedMediaConsent),
      _activeStore.setBool(_locationMemoryConsent, value.locationMemoryConsent),
      _activeStore.setBool(_dashboardLiveConsent, value.dashboardLiveConsent),
      _activeStore.setBool(_cloudImageConsent, value.cloudImageConsent),
      _activeStore.setBool(_naturalVoiceEnabled, value.naturalVoiceEnabled),
      _activeStore.setBool(_handsFreeEnabled, value.handsFreeEnabled),
      _activeStore.setBool(_signAnnouncements, value.signAnnouncementsEnabled),
      _activeStore.setString(
        _signRepeatSeconds,
        value.signRepeatSeconds.toString(),
      ),
      _activeStore.setString(_caregiverPhone, value.caregiverPhone),
      _activeStore.setBool(_fallCheck, value.fallCheckEnabled),
      _activeStore.setBool(_obstacleWarnings, value.obstacleWarningsEnabled),
      _activeStore.setBool(_cloudArabicSpeech, value.cloudArabicSpeech),
    ]);
  }
}
