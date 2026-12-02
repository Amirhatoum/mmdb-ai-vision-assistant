import '../theme/app_theme.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../services/alert_coordinator.dart';
import '../services/assistant_preferences_service.dart';
import '../services/best_effort_cleanup.dart';
import '../services/connection_recovery_guidance.dart';
import '../services/connection_recovery_policy.dart';
import '../services/hands_free_watchdog.dart';
import '../services/keyword_activation_service.dart';
import '../services/location_service.dart';
import '../services/place_name_service.dart';
import '../services/memory_gallery_service.dart';
import '../services/ocr_language.dart';
import '../services/operation_failure_guidance.dart';
import '../services/resource_cleanup_guidance.dart';
import '../services/speech_service.dart';
import '../services/startup_failure_guidance.dart';
import '../services/voice_input_failure_guidance.dart';
import '../services/ui_strings.dart';
import '../services/voice_command_processor.dart';
import '../services/voice_language_policy.dart';
import '../services/voice_retry_budget.dart';
import '../services/voice_turn_recovery.dart';
import '../services/emergency_service.dart';
import '../services/account_service.dart';
import '../services/barge_in_listener.dart' show pcm16LoudLevel;
import '../services/consent_answer.dart';
import '../services/offline_speech_recognizer.dart'
    show OfflineSpeechRecognizer;
import '../services/assistant_cue.dart';
import '../services/assistant_profile_service.dart';
import '../services/voiceprint_service.dart';
import '../services/caregiver_live_service.dart';
import '../services/fall_detector.dart';
import '../services/important_signs.dart';
import '../services/weather_question.dart';
import '../services/webrtc_service.dart';
import 'assistant_voice_settings.dart';
import 'caregivers_screen.dart';
import 'link_caregiver_screen.dart';
import 'memory_gallery_view.dart';

enum MMDBDestination { assistant, memories, settings }

class CameraScreen extends StatefulWidget {
  const CameraScreen({
    super.key,
    this.initialDestination = MMDBDestination.assistant,
    this.preferencesService,
  });

  final MMDBDestination initialDestination;
  final AssistantPreferencesService? preferencesService;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  static const detectionLifetime = Duration(seconds: 10);
  static const clockSkewTolerance = Duration(seconds: 10);
  static const _connectionRecoveryPolicy = ConnectionRecoveryPolicy();

  final WebRTCService webRTCService = WebRTCService();
  final LocationService locationService = LocationService();
  final MemoryGalleryService memoryGalleryService = MemoryGalleryService();
  final SpeechService speechService = SpeechService();
  final PlaceNameService _placeNames = PlaceNameService();
  final KeywordActivationService keywordActivationService =
      KeywordActivationService();
  late final AssistantPreferencesService assistantPreferencesService;
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  final TextEditingController _typedQuestionController =
      TextEditingController();
  late final SceneAlertCoordinator alertCoordinator;

  Timer? _freshnessTimer;
  Timer? _ocrTimeout;
  Timer? _handsFreeTimer;
  Timer? _locationHintTimer;
  Timer? _connectionRecoveryTimer;
  late final Future<void> _preferencesReady;

  bool _rendererReady = false;
  bool _isStarting = false;
  bool _isStopping = false;
  bool _assistantActive = false;
  bool _connectionReady = false;
  bool _connectionRecovering = false;
  bool _locationLoading = false;
  bool _ocrPending = false;
  bool _speakOCR = true;
  bool _alertsMuted = false;
  bool _speechMuted = false;
  bool _cloudImageConsent = false;
  bool _cloudArabicSpeech = false;
  bool _memoryEnabled = false;
  bool _semanticMemoryConsent = false;
  bool _protectedMediaConsent = false;
  bool _locationMemoryConsent = false;
  bool _memoryBusy = false;
  bool _dashboardLiveConsent = false;
  bool _dashboardLiveBusy = false;
  bool _handsFreeEnabled = true;
  bool _handsFreeArming = false;
  // True while idle wake activation owns (or is between turns of) the
  // microphone. It stays set across the short gaps between wake turns so the
  // accessibility live region does not flip between idle and listening.
  bool _wakeArmed = false;
  final VoiceRetryBudget _voiceRetryBudget = VoiceRetryBudget();
  // Languages for which the installed phone recognizer reported no language
  // pack. Idle wake then stays on Whisper alone instead of retrying a backup
  // that cannot work (observed on the TECNO KF8 for Arabic).
  final Set<String> _phoneWakeFallbackUnavailable = <String>{};
  bool _offlineWakeReady = false;
  bool _offlineWakeUnavailable = false;
  bool _naturalVoiceEnabled = false;
  bool _signAnnouncementsEnabled = true;
  bool _obstacleWarningsEnabled = true;
  int _signRepeatSeconds = 60;
  String _caregiverPhone = '';
  bool _fallCheckEnabled = false;
  bool _fallPromptOpen = false;
  bool _consentPromptOpen = false;

  /// While the fall check or the camera question is open, nothing else talks
  /// or listens: no questions, alerts or signs.
  bool get _exclusivePrompt => _fallPromptOpen || _consentPromptOpen;
  final FallMonitor _fallMonitor = FallMonitor();
  bool _sosOpen = false;
  final CaregiverLiveService _caregiverLive = CaregiverLiveService();
  CaregiverCallSession? _caregiverCall;
  bool _inCaregiverCall = false;
  bool _incomingCallOpen = false;
  bool _cameraRequestOpen = false;

  /// Caregivers currently watching the live camera (from the heartbeat).
  List<String> _cameraViewers = const [];
  final EmergencyService _emergencyService = EmergencyService();
  final AssistantCuePlayer _cuePlayer = AssistantCuePlayer();
  late final TextEditingController _caregiverPhoneController =
      TextEditingController();
  final HandsFreeWatchdog _handsFreeWatchdog = HandsFreeWatchdog();
  Timer? _handsFreeWatchdogTimer;
  bool _resourceCleanupFailed = false;
  bool _appInForeground = true;

  late MMDBDestination _destination;

  String _status = 'Ready to start';
  String? _errorMessage;
  String? _locationError;
  String? _ocrError;
  String? _ocrText;
  String? _ocrRequestId;
  String? _voiceError;
  String? _lastVoiceQuestion;
  String? _lastVoiceAnswer;
  String? _lastAnswerSource;
  String? _assistantNotice;
  String? _pendingMemoryDeleteId;
  DateTime? _pendingMemoryDeleteExpiresAt;
  String _memoryStatus = 'Observation metadata memory is on.';
  String _privacyStatus = 'Protected snapshot storage is off.';
  String _liveTranscript = '';
  String _voiceStatus = 'Ready for a spoken question';
  String _speechLanguage = 'en';
  String _lastInteractionLanguage = 'en';
  String _lastAnswerLanguage = 'en';
  VoiceInteractionState _voiceState = VoiceInteractionState.idle;

  VisionResult? _latestResult;
  SceneObservation? _latestScene;
  VisualMemoryConfiguration? _memoryConfiguration;
  VisualMemoryObservationSaved? _lastSavedMemory;
  VisualMemorySearchResult? _lastMemorySearch;
  DeviceLocation? _currentLocation;
  final List<AssistantContextTurn> _conversationContext = [];

  int _sessionId = 0;
  int _voiceTurnId = 0;
  int _connectionRecoveryAttempts = 0;
  int? _voiceExplicitResponseLease;
  int? _voiceExplicitResponseSession;
  int? _voiceExplicitResponseTurn;
  int? _ocrExplicitResponseLease;

  bool get _voiceListening =>
      _voiceState == VoiceInteractionState.listening ||
      _voiceState == VoiceInteractionState.transcribing;

  bool get _voiceUnderstanding =>
      _voiceState == VoiceInteractionState.understanding;

  bool get _voiceSpeaking => _voiceState == VoiceInteractionState.speaking;

  UiStrings get _ui => UiStrings.forLanguage(_effectiveInterfaceLanguage);

  /// Shown on the main screen only when hands-free listening has actually
  /// stopped, so the reason is not hidden behind the More panel.
  String? get _voiceStoppedMessage {
    final error = _voiceError;
    if (error == null || !_handsFreeEnabled || !_appInForeground) return null;
    final listening = _assistantActive
        ? _voiceListening || _voiceUnderstanding || _voiceSpeaking
        : _wakeArmed;
    if (listening || _isStarting || _isStopping) return null;
    if (_handsFreeTimer?.isActive ?? false) return null;
    return error;
  }

  String get _effectiveInterfaceLanguage =>
      _speechLanguage == 'auto' ? _lastInteractionLanguage : _speechLanguage;

  bool _isCurrentVoiceTurn(int session, int turn) {
    return mounted && session == _sessionId && turn == _voiceTurnId;
  }

  Future<bool> _beginVoiceExplicitResponse(int session, int turn) async {
    final lease = await alertCoordinator.beginExplicitResponse();
    if (!_isCurrentVoiceTurn(session, turn)) {
      alertCoordinator.endExplicitResponse(lease);
      return false;
    }
    _voiceExplicitResponseLease = lease;
    _voiceExplicitResponseSession = session;
    _voiceExplicitResponseTurn = turn;
    return true;
  }

  void _releaseVoiceExplicitResponse(int session, int turn) {
    if (_voiceExplicitResponseSession != session ||
        _voiceExplicitResponseTurn != turn) {
      return;
    }
    final lease = _voiceExplicitResponseLease;
    _voiceExplicitResponseLease = null;
    _voiceExplicitResponseSession = null;
    _voiceExplicitResponseTurn = null;
    if (lease != null) alertCoordinator.endExplicitResponse(lease);
  }

  int? _takeOCRExplicitResponseLease() {
    final lease = _ocrExplicitResponseLease;
    _ocrExplicitResponseLease = null;
    return lease;
  }

  void _releaseOCRExplicitResponse() {
    final lease = _takeOCRExplicitResponseLease();
    if (lease != null) alertCoordinator.endExplicitResponse(lease);
  }

  void _finishVoiceTurn(
    int session,
    int turn,
    VoiceTurnOutcome outcome, {
    bool releaseExplicitResponse = true,
    Duration rearmDelay = const Duration(milliseconds: 400),
  }) {
    if (!_isCurrentVoiceTurn(session, turn)) {
      voiceTrace('stale turn finished turn=$turn outcome=${outcome.name}');
      return;
    }
    voiceTrace('turn finished turn=$turn outcome=${outcome.name}');
    final directive = VoiceTurnRecoveryPolicy.forOutcome(outcome);
    setState(() {
      _voiceState = directive.state;
      _voiceStatus = directive.status;
    });
    if (releaseExplicitResponse) {
      _releaseVoiceExplicitResponse(session, turn);
    }
    if (directive.rearmHandsFree) {
      _scheduleHandsFreeListening(rearmDelay);
    }
  }

  AssistantPreferences get _currentAssistantPreferences => AssistantPreferences(
    speechLanguage: _speechLanguage,
    memoryEnabled: _memoryEnabled,
    semanticMemoryConsent: _semanticMemoryConsent,
    protectedMediaConsent: _protectedMediaConsent,
    locationMemoryConsent: _locationMemoryConsent,
    dashboardLiveConsent: _dashboardLiveConsent,
    cloudImageConsent: _cloudImageConsent,
    naturalVoiceEnabled: _naturalVoiceEnabled,
    handsFreeEnabled: _handsFreeEnabled,
    signAnnouncementsEnabled: _signAnnouncementsEnabled,
    obstacleWarningsEnabled: _obstacleWarningsEnabled,
    signRepeatSeconds: _signRepeatSeconds,
    caregiverPhone: _caregiverPhone,
    fallCheckEnabled: _fallCheckEnabled,
    cloudArabicSpeech: _cloudArabicSpeech,
  );

  Future<void> _loadAssistantPreferences() async {
    try {
      final preferences = await assistantPreferencesService.load();
      if (!mounted) return;
      setState(() {
        _speechLanguage = preferences.speechLanguage;
        _memoryEnabled = preferences.memoryEnabled;
        _semanticMemoryConsent = preferences.semanticMemoryConsent;
        _protectedMediaConsent = preferences.protectedMediaConsent;
        _locationMemoryConsent = preferences.locationMemoryConsent;
        _dashboardLiveConsent = preferences.dashboardLiveConsent;
        _cloudImageConsent = preferences.cloudImageConsent;
        _cloudArabicSpeech = preferences.cloudArabicSpeech;
        OfflineSpeechRecognizer.cloudArabicSpeech = _cloudArabicSpeech;
        _naturalVoiceEnabled = preferences.naturalVoiceEnabled;
        speechService.naturalVoicePreferred = _naturalVoiceEnabled;
        unawaited(_matchPhoneVoiceToNaturalVoice());
        unawaited(_loadVoiceprint());
        _handsFreeEnabled = preferences.handsFreeEnabled;
        _signAnnouncementsEnabled = preferences.signAnnouncementsEnabled;
        _obstacleWarningsEnabled = preferences.obstacleWarningsEnabled;
        alertCoordinator.distanceWarningsActive = _obstacleWarningsEnabled;
        _signRepeatSeconds = preferences.signRepeatSeconds;
        _caregiverPhone = preferences.caregiverPhone;
        _caregiverPhoneController.text = preferences.caregiverPhone;
        _fallCheckEnabled = preferences.fallCheckEnabled;
        _memoryStatus = preferences.memoryEnabled
            ? 'Saved memory preferences will apply when the assistant connects.'
            : 'Observation metadata memory is off.';
        _privacyStatus = preferences.protectedMediaConsent
            ? 'Protected snapshot storage is requested and will be verified when the assistant connects.'
            : 'Protected snapshot storage is off.';
      });
      alertCoordinator.setLanguage(_effectiveInterfaceLanguage);
      _applyFallCheck();
    } catch (_) {
      debugPrint(
        'Assistant preferences unavailable; privacy-safe defaults remain active.',
      );
    }
  }

  Future<void> _persistAssistantPreferences() async {
    try {
      await assistantPreferencesService.save(_currentAssistantPreferences);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _assistantNotice = 'This setting applies now but could not be saved for the next app launch.';
      });
    }
  }

  @override
  void initState() {
    super.initState();

    _destination = widget.initialDestination;
    WidgetsBinding.instance.addObserver(this);
    alertCoordinator = SceneAlertCoordinator(
      speaker: _speakAlertAndRearm,
      cancelSpeech: speechService.stopSpeaking,
    );
    assistantPreferencesService =
        widget.preferencesService ?? AssistantPreferencesService();
    _preferencesReady = _loadAssistantPreferences();
    _initializeRenderer();
    _caregiverLive.onIncomingCall = (call) => unawaited(_onIncomingCall(call));
    _caregiverLive.onCameraRequest = (request) =>
        unawaited(_onCameraRequest(request));
    _caregiverLive.onCameraSharingChanged = _onCameraSharingChanged;
    _caregiverLive.start();
    speechService.localCommandSpotter = (wav) =>
        keywordActivationService.spotInWav(wav);
    speechService.liveCommandListener =
        keywordActivationService.openLiveListener;
    speechService.onQuestionSpeechStarted = () {
      if (!mounted || !_assistantActive || _exclusivePrompt) return;
      final language = _speechLanguage == 'ar' || _speechLanguage == 'en'
          ? _speechLanguage
          : _lastInteractionLanguage;
      voiceTrace('prefetch picture language=$language');
      unawaited(
        webRTCService.sendAssistantPrefetch(
          language: language,
          allowCloud: _cloudImageConsent,
        ),
      );
    };
    if (AccountService.instance.openLinkAfterSignIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_caregiverLive.enabled) return;
        AccountService.instance.openLinkAfterSignIn = false;
        _openLinkCaregiver();
      });
    }

    _freshnessTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkDetectionFreshness(),
    );
    _handsFreeWatchdogTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _checkHandsFreeHealth(),
    );
  }

  /// Re-arms hands-free listening when no microphone owner is active although
  /// the screen expects one (see [HandsFreeWatchdog]).
  void _checkHandsFreeHealth() {
    if (!mounted) return;
    final repair = _handsFreeWatchdog.evaluate(
      HandsFreeSnapshot(
        handsFreeEnabled: _handsFreeEnabled,
        foreground: _appInForeground,
        muted: _speechMuted,
        cleanupFailed: _resourceCleanupFailed,
        starting: _isStarting,
        stopping: _isStopping,
        assistantActive: _assistantActive,
        connectionReady: _connectionReady,
        waitingForAnswer: _voiceUnderstanding,
        speaking: _voiceSpeaking,
        rearmPending: _handsFreeTimer?.isActive ?? false,
        arming: _handsFreeArming,
        microphoneBusy:
            speechService.recognitionInProgress ||
            keywordActivationService.isListening,
      ),
    );
    if (repair == HandsFreeRepair.none) return;
    voiceTrace('watchdog repair=${repair.name} state=${_voiceState.name}');
    if (repair == HandsFreeRepair.restartQuestionListening) {
      ++_voiceTurnId;
      setState(() {
        _voiceState = VoiceInteractionState.idle;
        _liveTranscript = '';
      });
    } else {
      setState(() => _wakeArmed = false);
    }
    _scheduleHandsFreeListening(const Duration(milliseconds: 100));
  }

  Future<void> _initializeRenderer() async {
    try {
      await _renderer.initialize();
      await _preferencesReady;

      if (!mounted) return;

      setState(() => _rendererReady = true);
      _scheduleHandsFreeListening(const Duration(milliseconds: 800));
    } catch (error) {
      if (!mounted) return;

      final guidance = OperationFailureGuidance.from(
        UserOperation.cameraPreview,
        error,
        language: _effectiveInterfaceLanguage,
      );
      setState(() {
        _errorMessage = guidance.displayMessage;
      });
    }
  }

  Future<void> _applyImportantSignSettings() async {
    try {
      await webRTCService.configureImportantSigns(
        enabled: _signAnnouncementsEnabled,
        repeatSeconds: _signRepeatSeconds,
      );
    } catch (_) {
      debugPrint('Important-sign settings could not be applied.');
    }
  }

  Future<void> _setSignAnnouncements({
    bool? enabled,
    int? repeatSeconds,
  }) async {
    setState(() {
      _signAnnouncementsEnabled = enabled ?? _signAnnouncementsEnabled;
      _signRepeatSeconds = repeatSeconds ?? _signRepeatSeconds;
    });
    unawaited(_persistAssistantPreferences());
    await _applyImportantSignSettings();
  }

  /// Signs are spoken only when no conversation is in progress: never over
  /// an answer, a question being spoken, or a pending reply.
  Future<void> _announceImportantSign(
    ImportantSign sign,
    int session, {
    int attempt = 0,
  }) async {
    final kind = sign.kind;
    if (!mounted ||
        session != _sessionId ||
        !_signAnnouncementsEnabled ||
        _speechMuted ||
        _isStopping ||
        _exclusivePrompt) {
      return;
    }
    if (_voiceSpeaking ||
        _voiceUnderstanding ||
        _voiceState == VoiceInteractionState.transcribing ||
        _liveTranscript.trim().isNotEmpty) {
      // Say it right after the current answer instead of dropping it; give
      // up after about 10 s, when the sign may no longer be in front.
      if (attempt >= 20) {
        voiceTrace('sign $kind dropped: conversation stayed busy');
        return;
      }
      if (attempt == 0) voiceTrace('sign $kind waiting for the answer');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return _announceImportantSign(sign, session, attempt: attempt + 1);
    }
    final language = _effectiveInterfaceLanguage;
    final text = importantSignAnnouncement(
      kind,
      language,
      detail: sign.detail,
      direction: sign.direction,
    );
    if (text == null) return;
    voiceTrace('sign $kind announced');
    await _speakAlertAndRearm(text, language);
  }

  /// Obstacle and too-close warnings. A close obstacle (within about 1.2 m)
  /// cuts into an answer that is playing; other warnings wait up to 2 s for
  /// the conversation and are dropped after that (the backend repeats an
  /// obstacle that gets closer).
  Future<void> _announceVisionAlert(
    VisionAlert alert,
    int session, {
    int attempt = 0,
    int? serial,
  }) async {
    if (!mounted ||
        session != _sessionId ||
        _speechMuted ||
        _isStopping ||
        _exclusivePrompt) {
      return;
    }
    if (!_obstacleWarningsEnabled && alert.kind != 'too_close') return;
    // Only the newest warning waits: older ones held during a conversation
    // are replaced, so the user does not hear a backlog afterwards.
    final mine = serial ?? ++_alertSerial;
    if (mine != _alertSerial) return;
    final questionJustAsked =
        _lastQuestionRoutedAt != null &&
        DateTime.now().difference(_lastQuestionRoutedAt!) <
            const Duration(seconds: 2);
    final conversationBusy =
        speechService.userSpeaking ||
        _voiceUnderstanding ||
        _voiceSpeaking ||
        _voiceState == VoiceInteractionState.transcribing ||
        _liveTranscript.trim().isNotEmpty ||
        questionJustAsked;
    // Depth warnings (walls, doors, close objects, a covered camera) never
    // talk over the user's question or the assistant's answer: on the TECNO
    // a wall warning cut into answers and closed a question turn, so the
    // question was lost. The newest warning is said right after, in the
    // same natural voice, if the conversation ends within 20 s.
    if (conversationBusy) {
      if (attempt == 0) {
        voiceTrace(
          'alert ${alert.kind} distance=${alert.distanceM ?? '-'} '
          'held: conversation',
        );
      }
      if (attempt >= 40) {
        voiceTrace(
          'alert ${alert.kind} distance=${alert.distanceM ?? '-'} '
          'dropped: conversation went on',
        );
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return _announceVisionAlert(
        alert,
        session,
        attempt: attempt + 1,
        serial: mine,
      );
    }
    final language = _effectiveInterfaceLanguage;
    voiceTrace(
      'alert ${alert.kind} distance=${alert.distanceM ?? '-'} '
      'after=${attempt * 500}ms',
    );
    await _speakAlertAndRearm(alert.textFor(language), language);
  }

  int _alertSerial = 0;
  DateTime? _lastQuestionRoutedAt;

  /// Every minute, while memory location is allowed, the approximate
  /// position goes to the session so automatic memories can say where they
  /// were saved. Nothing is sent when the permission is off.
  void _startLocationHints(int session) {
    _locationHintTimer?.cancel();
    Future<void> send() async {
      if (!mounted ||
          session != _sessionId ||
          !_memoryEnabled ||
          !_locationMemoryConsent) {
        return;
      }
      try {
        final location = await locationService.getApproximateLocation();
        if (!mounted || session != _sessionId) return;
        await webRTCService.sendLocationHint(
          MemoryLocationCapture(
            latitude: location.latitude,
            longitude: location.longitude,
            accuracyMeters: location.accuracyMeters,
            acquiredAt: location.recordedAt,
          ),
        );
      } catch (_) {
        // No position now; the next minute tries again.
      }
    }

    unawaited(send());
    _locationHintTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(send()),
    );
  }

  /// The phone voice (used when the natural voice is unavailable) gets the
  /// same gender as the natural voice, so it stays one male or one female
  /// assistant.
  Future<void> _matchPhoneVoiceToNaturalVoice() async {
    try {
      final service = AssistantProfileService();
      final profile = await service.loadProfile();
      final catalog = await service.loadVoices();
      final voice = effectiveNaturalVoice(profile, catalog.voices);
      speechService.phoneVoiceGender = voice?.gender;
      voiceTrace('phone voice gender=${voice?.gender ?? 'default'}');
    } catch (_) {
      // Not signed in or offline: the phone keeps its default voice.
    }
  }

  bool _voiceEnrolling = false;

  /// A voice this loud during an answer is the person holding the phone.
  static const double _ownerCloseVoiceDb = -45;

  /// With a saved voiceprint, only the owner's voice interrupts an answer.
  Future<void> _loadVoiceprint() async {
    await VoiceprintService.instance.load();
    _applySpeakerGate();
  }

  void _applySpeakerGate() {
    final voiceprint = VoiceprintService.instance;
    speechService.speakerGate = voiceprint.enrolled
        ? (pcm) async {
            // The person holding the phone speaks into it: much louder than
            // someone talking nearby. The voice match alone could not tell
            // them apart while an answer played (owner 0.08-0.25).
            final loud = pcm16LoudLevel(pcm);
            voiceTrace('bargein voice level=${loud.toStringAsFixed(1)}');
            if (loud >= _ownerCloseVoiceDb) return true;
            if (await voiceprint.isOwner(pcm)) return true;
            // "Stop", "wait", "khalas" or "stop assistant" always get
            // through: while an answer plays, the speaker's echo makes the
            // voice match unreliable (the owner scored 0.08-0.25 on the
            // TECNO, the same as other people).
            final command = await keywordActivationService.spotInWav(
              wavFromPcm16(pcm),
              extra: interruptPhrases,
            );
            if (command == null) return false;
            voiceTrace('bargein command "$command" let through');
            return true;
          }
        : null;
    // Only the owner's voice: with the answer lowered the voice match is
    // reliable, so nothing else (loudness, "stop" from someone else) lets
    // another person interrupt; and "start assistant" needs the owner's
    // voice too. Too short to judge counts as not the owner.
    Future<bool> ownerOnly(String what, Uint8List pcm) async {
      final score = await voiceprint.similarity(pcm);
      final owner = score != null && score >= VoiceprintService.threshold;
      voiceTrace(
        '$what voiceprint similarity=${score?.toStringAsFixed(2) ?? 'too short'} '
        'owner=$owner',
      );
      return owner;
    }

    speechService.ownerVoiceGate = voiceprint.enrolled
        ? (pcm) => ownerOnly('bargein', pcm)
        : null;
    keywordActivationService.startSpeakerGate = voiceprint.enrolled
        ? (pcm) => ownerOnly('start', pcm)
        : null;
    speechService.questionSpeakerGate = voiceprint.enrolled
        ? (pcm) => ownerOnly('question', pcm)
        : null;
    if (voiceprint.enrolled) unawaited(voiceprint.initialize());
    voiceTrace('voiceprint gate=${voiceprint.enrolled}');
    if (mounted) setState(() {});
  }

  /// Guided by voice: three short recordings make the owner's voiceprint.
  Future<void> _enrollVoice() async {
    if (_voiceEnrolling) return;
    final language = _effectiveInterfaceLanguage;
    final arabic = language == 'ar';
    setState(() => _voiceEnrolling = true);
    _handsFreeTimer?.cancel();
    ++_voiceTurnId;
    try {
      await speechService.stopSpeaking();
      await speechService.stopListening();
    } catch (_) {}
    final recordings = <Uint8List>[];
    try {
      for (var round = 0; round < 3; round++) {
        await _sayNow(
          round == 0
              ? (arabic
                    ? 'رح سجّل صوتك لحتى بس إنت تقدر تقطع الجواب. بعد الصفرة احكي جملة عادية لخمس ثواني، متل شو في قدامي أو كيف الطقس اليوم.'
                    : 'I will record your voice so only you can interrupt my answers. After the beep, speak a normal sentence for five seconds, like what is in front of me or how is the weather today.')
              : (arabic
                    ? 'مرة كمان، بعد الصفرة.'
                    : 'Once more, after the beep.'),
          language,
        );
        await _cuePlayer.play(AssistantCueKind.started);
        final recording = await VoiceprintService.instance.record(
          const Duration(seconds: 5),
        );
        if (recording != null) recordings.add(recording);
      }
      final usable = await VoiceprintService.instance.enroll(recordings);
      voiceTrace('voiceprint enrolled from $usable recordings');
      _applySpeakerGate();
      await _sayNow(
        usable > 0
            ? (arabic
                  ? 'حفظت صوتك. هلق بس صوتك بيقطع الجواب.'
                  : 'Your voice is saved. Now only your voice interrupts my answers.')
            : (arabic
                  ? 'ما قدرت سجّل صوتك. جرّب مرة تانية بمكان هادي.'
                  : 'I could not record your voice. Try again somewhere quiet.'),
        language,
      );
    } finally {
      if (mounted) setState(() => _voiceEnrolling = false);
      if (_assistantActive) {
        _scheduleHandsFreeListening(const Duration(seconds: 1));
      }
    }
  }

  Future<void> _deleteVoiceprint() async {
    await VoiceprintService.instance.delete();
    _applySpeakerGate();
  }

  Widget _buildVoiceprintSettings() {
    final arabic = _effectiveInterfaceLanguage == 'ar';
    final enrolled = VoiceprintService.instance.enrolled;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            arabic ? 'التعرّف على صوتي' : 'Recognise my voice',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            enrolled
                ? (arabic
                      ? 'صوتك محفوظ: بس صوتك بيقطع الجواب، وأصوات الناس حواليك ما بتقطعه. الصوت محفوظ عالتلفون بس.'
                      : 'Your voice is saved: only your voice interrupts an answer; people talking nearby do not. It stays on this phone only.')
                : (arabic
                      ? 'سجّل صوتك (تلات جمل قصيرة) لحتى ما حدا غيرك يقطع الجواب. الصوت بيبقى عالتلفون بس.'
                      : 'Record your voice (three short sentences) so nobody else can interrupt an answer. It stays on this phone only.'),
            style: const TextStyle(color: AppColors.muted, fontSize: 14),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _voiceEnrolling
                    ? null
                    : () => unawaited(_enrollVoice()),
                icon: const Icon(Icons.record_voice_over),
                label: Text(
                  _voiceEnrolling
                      ? (arabic ? 'عم سجّل…' : 'Recording…')
                      : enrolled
                      ? (arabic ? 'سجّل صوتي من جديد' : 'Record my voice again')
                      : (arabic ? 'سجّل صوتي' : 'Record my voice'),
                ),
              ),
              if (enrolled)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _voiceEnrolling
                      ? null
                      : () => unawaited(_deleteVoiceprint()),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(arabic ? 'امسح صوتي' : 'Delete my voice'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// [instant]: the phone's own voice, which starts at once; the natural
  /// voice needs a network round trip (about 0.5 s, half a meter at walking
  /// pace) before the first word.
  Future<void> _speakAlertAndRearm(
    String text,
    String language, {
    bool instant = false,
  }) async {
    _handsFreeTimer?.cancel();
    if (_voiceListening && mounted) {
      // speak() stops the question recogniser without a callback; close the
      // turn so the re-arm below is not skipped as "already listening".
      voiceTrace('alert interrupted listening turn');
      ++_voiceTurnId;
      setState(() {
        _voiceState = VoiceInteractionState.idle;
        _liveTranscript = '';
      });
    }
    await speechService.speak(
      text,
      language: language,
      cacheable: true,
      preferNatural: instant ? false : null,
    );
    _scheduleHandsFreeListening(const Duration(milliseconds: 500));
  }

  void _scheduleHandsFreeListening([
    Duration delay = const Duration(milliseconds: 400),
  ]) {
    _handsFreeTimer?.cancel();
    if (!mounted ||
        _exclusivePrompt ||
        _inCaregiverCall ||
        _incomingCallOpen ||
        !_appInForeground ||
        !_handsFreeEnabled ||
        _speechMuted ||
        _resourceCleanupFailed ||
        _isStopping ||
        (_assistantActive && !_connectionReady) ||
        _voiceUnderstanding ||
        _voiceSpeaking) {
      return;
    }
    _handsFreeTimer = Timer(delay, () {
      if (!mounted || !_handsFreeEnabled || _handsFreeArming) {
        voiceTrace('rearm skipped arming=$_handsFreeArming');
        return;
      }
      // Listening stops any speech: wait for a warning or sign to finish
      // (on the TECNO a wall warning was cut off by the next question turn).
      if (speechService.isSpeaking) {
        _scheduleHandsFreeListening(const Duration(milliseconds: 300));
        return;
      }
      voiceTrace(
        _assistantActive ? 'rearm question listening' : 'rearm wake listening',
      );
      if (_assistantActive) {
        unawaited(_startVoiceInput(automatic: true));
      } else if (!_isStarting) {
        unawaited(_startWakeWordListening());
      }
    });
  }

  Future<void> _startWakeWordListening() async {
    if (!_handsFreeEnabled ||
        _assistantActive ||
        _isStarting ||
        _isStopping ||
        _handsFreeArming ||
        keywordActivationService.isListening) {
      return;
    }
    // One microphone owner for idle wake: the on-phone keyword model hears
    // English "Start Assistant" instantly in every language setting, and in
    // Arabic/automatic mode short utterances from the same stream are
    // transcribed as Arabic and matched against the start phrases. Long
    // room conversation is never sent. Whisper-only listening remains the
    // fallback when the keyword model cannot run.
    if (_offlineWakeUnavailable) {
      await _listenForStartCommand();
      return;
    }
    final arabicCommands = _speechLanguage != 'en';

    _handsFreeArming = true;
    final session = _sessionId;
    keywordActivationService.idleStopMayBeStart = (wav) =>
        _idleStopMayBeStart(wav, session);
    try {
      await keywordActivationService.start(
        onKeyword: (keyword) async {
          if (!mounted || session != _sessionId || _assistantActive) return;
          if (keyword == 'START ASSISTANT') {
            _voiceRetryBudget.reset();
            setState(() {
              _voiceStatus = 'Start Assistant detected locally';
              _liveTranscript = '';
            });
            await _startAssistant();
          }
        },
        onUtterance: arabicCommands
            ? (wav) => _onIdleUtterance(wav, session)
            : null,
        onError: (error) {
          if (!mounted || session != _sessionId) return;
          final guidance = VoiceInputFailureGuidance.from(
            error,
            language: _effectiveInterfaceLanguage,
          );
          setState(() {
            _offlineWakeUnavailable = true;
            _offlineWakeReady = false;
            _voiceError =
                'Offline wake word unavailable; using the installed phone recognizer. ${guidance.displayMessage}';
          });
          _scheduleHandsFreeListening(const Duration(seconds: 1));
        },
      );
      voiceTrace('keyword wake armed');
      if (mounted && session == _sessionId) {
        setState(() {
          _offlineWakeReady = true;
          _wakeArmed = true;
          _voiceStatus = 'Say Start Assistant';
        });
      }
    } catch (_) {
      if (mounted && session == _sessionId) {
        setState(() {
          _offlineWakeUnavailable = true;
          _offlineWakeReady = false;
        });
        _scheduleHandsFreeListening(const Duration(seconds: 1));
      }
    } finally {
      _handsFreeArming = false;
    }
  }

  bool _idleTranscribing = false;

  /// "Stop assistant" heard while the assistant is off: the keyword model
  /// may have misheard "start assistant". The same seconds of audio are
  /// transcribed locally (never sent to the cloud while idle); a start
  /// phrase in the owner's voice starts the assistant.
  Future<bool> _idleStopMayBeStart(Uint8List wav, int session) async {
    if (!mounted || session != _sessionId || _assistantActive || _isStarting) {
      return false;
    }
    final started = DateTime.now();
    String? text;
    try {
      text = await speechService.transcribeCommand(wav, language: 'en');
    } catch (_) {
      return false;
    }
    final action = text == null
        ? null
        : VoiceCommandProcessor.controlCommand(text);
    voiceTrace(
      'idle stop rechecked ms=${DateTime.now().difference(started).inMilliseconds} '
      'action=${action?.name ?? 'none'} text="${text ?? ''}"',
    );
    if (action != VoiceCommandAction.startAssistant) return false;
    final gate = keywordActivationService.startSpeakerGate;
    if (gate != null &&
        wav.length > 44 &&
        !await gate(Uint8List.sublistView(wav, 44))) {
      voiceTrace('idle start ignored: not the owner voice');
      return false;
    }
    return mounted &&
        session == _sessionId &&
        !_assistantActive &&
        !_isStarting;
  }

  /// A short utterance heard while idle (Arabic/automatic mode): ask the
  /// recogniser for Arabic text and start only on a start phrase.
  Future<void> _onIdleUtterance(Uint8List wav, int session) async {
    if (_idleTranscribing ||
        !mounted ||
        session != _sessionId ||
        _assistantActive ||
        _isStarting) {
      return;
    }
    _idleTranscribing = true;
    final started = DateTime.now();
    try {
      final text = await speechService.transcribeCommand(wav, language: 'ar');
      final action = text == null
          ? null
          : VoiceCommandProcessor.controlCommand(text);
      voiceTrace(
        'idle utterance ms=${DateTime.now().difference(started).inMilliseconds} '
        'action=${action?.name ?? 'none'} text="${text ?? ''}"',
      );
      final startGate = keywordActivationService.startSpeakerGate;
      if (action == VoiceCommandAction.startAssistant &&
          startGate != null &&
          wav.length > 44 &&
          !await startGate(Uint8List.sublistView(wav, 44))) {
        voiceTrace('idle start ignored: not the owner voice');
        return;
      }
      if (action == VoiceCommandAction.startAssistant &&
          mounted &&
          session == _sessionId &&
          !_assistantActive &&
          !_isStarting) {
        _voiceRetryBudget.reset();
        setState(() {
          _voiceStatus = 'Starting assistant...';
          _liveTranscript = '';
        });
        await keywordActivationService.stop();
        await _startAssistant();
      }
    } catch (_) {
      // Recogniser unavailable for this utterance; keep listening.
    } finally {
      _idleTranscribing = false;
    }
  }

  Future<void> _listenForStartCommand({
    bool phoneOnly = false,
    String? recognitionLanguage,
  }) async {
    if (!_handsFreeEnabled ||
        _assistantActive ||
        _isStarting ||
        _isStopping ||
        _handsFreeArming) {
      return;
    }
    _handsFreeArming = true;
    final session = _sessionId;
    final language = recognitionLanguage ?? _speechLanguage;
    var terminalFailure = false;
    try {
      await speechService.listen(
        language: language,
        context: 'wake',
        phoneOnly: phoneOnly,
        onTranscript: (transcript, _) {
          if (!mounted || session != _sessionId || _assistantActive) return;
          setState(() {
            _liveTranscript = transcript;
            _voiceStatus = language == 'ar'
                ? 'أصغي لعبارة ابدأ المساعد...'
                : language == 'auto'
                ? 'Listening for Start Assistant or ابدأ المساعد...'
                : 'Listening for Start Assistant...';
          });
        },
        onQuestion: (question) async {
          if (!mounted || session != _sessionId || _assistantActive) return;
          _voiceRetryBudget.reset();
          final command = VoiceCommandProcessor.process(
            question: question,
            language: language,
          );
          voiceTrace('wake heard action=${command.action.name}');
          if (command.action == VoiceCommandAction.startAssistant) {
            setState(() {
              _voiceStatus = 'Starting assistant...';
              _liveTranscript = '';
            });
            await _startAssistant();
          } else if (!phoneOnly &&
              !_phoneWakeFallbackUnavailable.contains(
                VoiceLanguagePolicy.responseLanguage(
                  preference: _speechLanguage,
                  utterance: question,
                  fallback: _lastInteractionLanguage,
                ),
              )) {
            final detectedLanguage = VoiceLanguagePolicy.responseLanguage(
              preference: _speechLanguage,
              utterance: question,
              fallback: _lastInteractionLanguage,
            );
            setState(() {
              _voiceStatus = detectedLanguage == 'ar'
                  ? 'لم أتعرف على أمر البدء. أحاول بخدمة الهاتف...'
                  : 'Start command not recognized; trying the phone recognizer...';
            });
            await _listenForStartCommand(
              phoneOnly: true,
              recognitionLanguage: detectedLanguage,
            );
          } else {
            _scheduleHandsFreeListening(const Duration(milliseconds: 500));
          }
        },
        onError: (message) {
          if (!mounted || session != _sessionId) return;
          final guidance = VoiceInputFailureGuidance.from(
            message,
            language: _effectiveInterfaceLanguage,
          );
          if (phoneOnly &&
              guidance.kind == VoiceInputFailureKind.languageUnavailable) {
            _phoneWakeFallbackUnavailable.add(language);
          }
          // The phone recognizer is only a second opinion for idle wake; its
          // failures must not end Whisper wake listening.
          final retry = _voiceRetryBudget.allowRetry(
            retryable: guidance.retryable || phoneOnly,
          );
          if (!retry) terminalFailure = true;
          setState(() {
            _voiceStatus = language == 'ar'
                ? 'قل ابدأ المساعد أو استخدم زر البدء'
                : 'Say Start Assistant or use the start button';
            _voiceError = guidance.displayMessage;
            if (!retry) _wakeArmed = false;
          });
          if (retry) {
            _scheduleHandsFreeListening(const Duration(seconds: 2));
          }
        },
      );
      if (mounted &&
          session == _sessionId &&
          !_assistantActive &&
          !terminalFailure &&
          !_wakeArmed) {
        setState(() => _wakeArmed = true);
      }
    } catch (error) {
      if (mounted && session == _sessionId) {
        final guidance = VoiceInputFailureGuidance.from(
          error,
          language: _effectiveInterfaceLanguage,
        );
        final retry = _voiceRetryBudget.allowRetry(
          retryable: guidance.retryable,
        );
        setState(() {
          _voiceError = guidance.displayMessage;
          if (!retry) _wakeArmed = false;
        });
        if (retry) {
          _scheduleHandsFreeListening(const Duration(seconds: 2));
        }
      }
    } finally {
      _handsFreeArming = false;
    }
  }

  void _checkDetectionFreshness() {
    if (!mounted || (_latestResult == null && _latestScene == null)) return;

    final now = DateTime.now().toUtc();
    bool isStale(DateTime capturedAt) {
      final age = now.difference(capturedAt);
      return age > detectionLifetime || age < -clockSkewTolerance;
    }

    final resultIsStale =
        _latestResult != null && isStale(_latestResult!.capturedAt);
    final sceneIsStale =
        _latestScene != null && isStale(_latestScene!.capturedAt);

    if (resultIsStale || sceneIsStale) {
      setState(() {
        if (resultIsStale) _latestResult = null;
        if (sceneIsStale) _latestScene = null;
      });
    } else {
      // Refresh the visible frame-age counter while detections remain fresh.
      setState(() {});
    }
  }

  void _receiveDetections(VisionResult result, int session) {
    if (!mounted ||
        session != _sessionId ||
        !_assistantActive ||
        !_connectionReady) {
      return;
    }

    final age = DateTime.now().toUtc().difference(result.capturedAt);

    if (age > detectionLifetime || age < -clockSkewTolerance) {
      return;
    }

    if (_latestResult != null &&
        !result.capturedAt.isAfter(_latestResult!.capturedAt)) {
      return;
    }

    setState(() => _latestResult = result);
    alertCoordinator.processDetections(result);
  }

  void _receiveSceneObservation(SceneObservation result, int session) {
    if (!mounted ||
        session != _sessionId ||
        !_assistantActive ||
        !_connectionReady) {
      return;
    }

    final age = DateTime.now().toUtc().difference(result.capturedAt);
    if (age > detectionLifetime || age < -clockSkewTolerance) return;
    if (_latestScene != null &&
        !result.capturedAt.isAfter(_latestScene!.capturedAt)) {
      return;
    }

    setState(() => _latestScene = result);
    alertCoordinator.processScene(result);
  }

  void _receiveSavedMemory(
    VisualMemoryObservationSaved observation,
    int session,
  ) {
    if (!mounted || session != _sessionId) return;
    setState(() {
      _lastSavedMemory = observation;
      _memoryStatus = observation.mediaProtected
          ? 'Saved observation metadata and a privacy-protected image (${observation.storage}).'
          : 'Saved observation metadata (${observation.storage}); no image was stored.';
      if (_protectedMediaConsent) {
        _privacyStatus = observation.mediaProtected
            ? 'The latest saved image was anonymized before storage.'
            : 'No image was stored. A fresh frame or privacy processing may have been unavailable.';
      }
    });
  }

  Future<void> _getLocation() async {
    if (_locationLoading) return;

    setState(() {
      _locationLoading = true;
      _locationError = null;
    });

    try {
      final location = await locationService.getCurrentLocation();

      if (!mounted) return;

      setState(() => _currentLocation = location);
    } catch (error) {
      if (!mounted) return;

      final guidance = OperationFailureGuidance.from(
        UserOperation.location,
        error,
        language: _speechLanguage,
      );
      setState(() => _locationError = guidance.displayMessage);
    } finally {
      if (mounted) {
        setState(() => _locationLoading = false);
      }
    }
  }

  /// Weather needs a rough position. Asking for it here shows the system
  /// permission prompt the first time; a refusal or timeout simply sends
  /// none and the assistant says it needs location.
  Future<({double latitude, double longitude})?>
  _approximateLocationForWeather() async {
    try {
      final location = await locationService.getApproximateLocation().timeout(
        const Duration(seconds: 12),
      );
      return (
        latitude: approximateCoordinate(location.latitude),
        longitude: approximateCoordinate(location.longitude),
      );
    } catch (_) {
      return null;
    }
  }

  void _clearLocation() {
    setState(() {
      _currentLocation = null;
      _locationError = null;
    });
  }

  Future<MemoryLocationCapture?> _captureLocationForMemory() async {
    if (!_locationMemoryConsent) return null;
    try {
      final location = await locationService.getCurrentLocation();
      if (!mounted) return null;
      setState(() {
        _currentLocation = location;
        _locationError = null;
      });
      return MemoryLocationCapture(
        latitude: location.latitude,
        longitude: location.longitude,
        accuracyMeters: location.accuracyMeters,
        acquiredAt: location.recordedAt,
      );
    } catch (error) {
      if (!mounted) return null;
      final guidance = OperationFailureGuidance.from(
        UserOperation.location,
        error,
        language: _effectiveInterfaceLanguage,
      );
      setState(() => _locationError = guidance.displayMessage);
      return null;
    }
  }

  Future<void> _setLocationMemoryConsent(bool enabled) async {
    if (_memoryBusy || _locationLoading) return;
    if (!enabled) {
      setState(() => _locationMemoryConsent = false);
      await _configureMemoryPreferences();
      return;
    }
    setState(() {
      _locationLoading = true;
      _locationError = null;
    });
    try {
      final location = await locationService.getCurrentLocation();
      if (!mounted) return;
      setState(() {
        _currentLocation = location;
        _locationMemoryConsent = true;
      });
      await _configureMemoryPreferences();
    } catch (error) {
      if (!mounted) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.location,
        error,
        language: _effectiveInterfaceLanguage,
      );
      setState(() {
        _locationMemoryConsent = false;
        _locationError = guidance.displayMessage;
      });
      await _persistAssistantPreferences();
    } finally {
      if (mounted) setState(() => _locationLoading = false);
    }
  }

  Future<void> _startVoiceInput({bool automatic = false}) async {
    if (!_assistantActive ||
        !_connectionReady ||
        (_voiceListening && speechService.recognitionInProgress) ||
        _voiceUnderstanding) {
      voiceTrace(
        'question listen skipped state=${_voiceState.name} '
        'recognising=${speechService.recognitionInProgress}',
      );
      return;
    }

    final session = _sessionId;
    final turn = ++_voiceTurnId;
    if (!automatic) {
      if (!await _beginVoiceExplicitResponse(session, turn)) return;
    }
    if (!mounted ||
        session != _sessionId ||
        turn != _voiceTurnId ||
        !_assistantActive ||
        !_connectionReady) {
      if (!automatic) {
        _finishVoiceTurn(session, turn, VoiceTurnOutcome.interrupted);
      }
      return;
    }

    setState(() {
      _voiceState = VoiceInteractionState.listening;
      _voiceStatus = 'Listening...';
      _voiceError = null;
      _liveTranscript = '';
      _lastVoiceQuestion = null;
    });

    try {
      await speechService.listen(
        language: _speechLanguage,
        onTranscript: (transcript, isFinal) {
          if (!mounted || session != _sessionId || turn != _voiceTurnId) {
            return;
          }
          setState(() {
            _liveTranscript = transcript;
            _voiceState = isFinal
                ? VoiceInteractionState.understanding
                : VoiceInteractionState.transcribing;
            _voiceStatus = isFinal
                ? 'Understanding question...'
                : 'Transcribing...';
          });
        },
        onStatus: (status) {
          if (!mounted || session != _sessionId || turn != _voiceTurnId) {
            return;
          }
          setState(() {
            if (status == 'understanding') {
              _voiceState = VoiceInteractionState.understanding;
              _voiceStatus = 'Understanding question...';
            } else if (status == 'transcribing') {
              _voiceState = VoiceInteractionState.transcribing;
              _voiceStatus = 'Transcribing...';
            } else if (_liveTranscript.isEmpty) {
              _voiceState = VoiceInteractionState.listening;
              _voiceStatus = 'Listening...';
            }
          });
        },
        onError: (message) => automatic
            ? _handleAutomaticVoiceError(message, session, turn)
            : _handleVoiceError(message, session, turn),
        onQuestion: (question) {
          _voiceRetryBudget.reset();
          unawaited(() async {
            if (automatic) {
              if (!await _beginVoiceExplicitResponse(session, turn)) return;
            }
            await _handleVoiceQuestion(question, session, turn);
          }());
        },
      );
    } catch (error) {
      if (automatic) {
        _handleAutomaticVoiceError(error, session, turn);
      } else {
        _handleVoiceError(error, session, turn);
      }
    }
  }

  void _handleAutomaticVoiceError(Object message, int session, int turn) {
    if (!mounted || session != _sessionId || turn != _voiceTurnId) return;
    final guidance = VoiceInputFailureGuidance.from(
      message,
      language: _effectiveInterfaceLanguage,
    );
    setState(() => _voiceError = guidance.displayMessage);
    _finishVoiceTurn(
      session,
      turn,
      _voiceRetryBudget.allowRetry(retryable: guidance.retryable)
          ? VoiceTurnOutcome.retryableFailure
          : VoiceTurnOutcome.terminalInputFailure,
      rearmDelay: const Duration(seconds: 2),
    );
  }

  void _handleVoiceError(Object message, int session, int turn) {
    if (!mounted || session != _sessionId || turn != _voiceTurnId) return;
    final guidance = VoiceInputFailureGuidance.from(
      message,
      language: _effectiveInterfaceLanguage,
    );
    setState(() {
      _voiceState = VoiceInteractionState.error;
      _voiceStatus = 'Voice input unavailable — type your question below';
      _voiceError = guidance.displayMessage;
    });
    unawaited(
      _announceVoiceError(
        guidance.spokenMessage,
        session,
        turn,
        retryable: _voiceRetryBudget.allowRetry(retryable: guidance.retryable),
      ),
    );
  }

  Future<void> _announceVoiceError(
    String message,
    int session,
    int turn, {
    required bool retryable,
  }) async {
    try {
      await speechService.stopListening();
      await speechService.speak(
        message,
        language: _effectiveInterfaceLanguage,
        cacheable: true,
      );
    } catch (error) {
      debugPrint('Could not speak voice-input guidance.');
    } finally {
      _finishVoiceTurn(
        session,
        turn,
        retryable
            ? VoiceTurnOutcome.retryableFailure
            : VoiceTurnOutcome.terminalInputFailure,
      );
    }
  }

  Future<void> _cancelVoiceInput() async {
    final session = _sessionId;
    final canceledTurn = _voiceTurnId;
    final turn = ++_voiceTurnId;
    try {
      await speechService.stopListening();
    } catch (_) {
      debugPrint('Voice input cancellation reported an error.');
    } finally {
      _releaseVoiceExplicitResponse(session, canceledTurn);
      if (mounted) {
        setState(() => _liveTranscript = '');
        _finishVoiceTurn(
          session,
          turn,
          VoiceTurnOutcome.canceled,
          releaseExplicitResponse: false,
        );
      }
    }
  }

  Future<void> _submitTypedQuestion() async {
    final question = _typedQuestionController.text.trim();
    if (question.isEmpty ||
        !_assistantActive ||
        !_connectionReady ||
        _voiceUnderstanding) {
      return;
    }

    final session = _sessionId;
    final turn = ++_voiceTurnId;
    voiceTrace('typed question turn=$turn');
    FocusManager.instance.primaryFocus?.unfocus();
    _typedQuestionController.clear();
    await speechService.stopListening();
    await speechService.stopSpeaking();
    if (!await _beginVoiceExplicitResponse(session, turn)) return;
    await _handleVoiceQuestion(question, session, turn);
  }

  Future<void> _handleVoiceQuestion(
    String question,
    int session,
    int turn,
  ) async {
    if (!mounted ||
        session != _sessionId ||
        turn != _voiceTurnId ||
        _exclusivePrompt ||
        !_assistantActive ||
        !_connectionReady) {
      _finishVoiceTurn(session, turn, VoiceTurnOutcome.interrupted);
      return;
    }

    final language = VoiceLanguagePolicy.responseLanguage(
      preference: _speechLanguage,
      utterance: question,
      fallback: _lastInteractionLanguage,
    );
    setState(() {
      _lastInteractionLanguage = language;
      _voiceState = VoiceInteractionState.understanding;
      _voiceStatus = 'Understanding question...';
      _lastVoiceQuestion = question;
      _liveTranscript = '';
      _voiceError = null;
      _lastAnswerSource = null;
      _assistantNotice = null;
    });

    final command = VoiceCommandProcessor.process(
      question: question,
      language: language,
    );
    voiceTrace('route action=${command.action.name} language=$language');
    _lastQuestionRoutedAt = DateTime.now();
    alertCoordinator.setLanguage(language);

    switch (command.action) {
      case VoiceCommandAction.startAssistant:
        _finishVoiceTurn(session, turn, VoiceTurnOutcome.completed);
        return;

      case VoiceCommandAction.askVision:
        await _answerVisualQuestion(question, language, session, turn);
        return;

      case VoiceCommandAction.rememberObservation:
        await _rememberCurrentObservation(language, session, turn);
        return;

      case VoiceCommandAction.forgetMemory:
        await _requestVoiceMemoryDeletion(language, session, turn);
        return;

      case VoiceCommandAction.confirmMemoryDeletion:
        await _confirmVoiceMemoryDeletion(language, session, turn);
        return;

      case VoiceCommandAction.cancelMemoryDeletion:
        await _cancelVoiceMemoryDeletion(language, session, turn);
        return;

      case VoiceCommandAction.showMemories:
        setState(() => _destination = MMDBDestination.memories);
        await _speakVoiceAnswer(
          language == 'ar'
              ? '\u0633\u0623\u0639\u0631\u0636 \u0630\u0643\u0631\u064a\u0627\u062a\u0643 \u0648\u0635\u0648\u0631\u0643 \u0627\u0644\u0645\u062d\u0645\u064a\u0629.'
              : 'Opening My Memories and your protected pictures.',
          language,
          session,
          turn,
        );
        return;

      case VoiceCommandAction.searchMemory:
        await _answerMemoryQuestion(question, language, session, turn);
        return;

      case VoiceCommandAction.readText:
        setState(() {
          _voiceState = VoiceInteractionState.understanding;
          _voiceStatus = 'Reading visible text...';
        });
        _releaseVoiceExplicitResponse(session, turn);
        await _readText();
        return;

      case VoiceCommandAction.getLocation:
        await _answerVoiceLocation(language, session, turn);
        return;

      case VoiceCommandAction.repeatLastAnswer:
        final previous = _lastVoiceAnswer;
        final answer = previous == null || previous.trim().isEmpty
            ? (language == 'ar'
                  ? 'لا توجد إجابة سابقة لأكررها.'
                  : 'There is no previous answer to repeat.')
            : previous;
        await _speakVoiceAnswer(
          answer,
          previous == null ? language : _lastAnswerLanguage,
          session,
          turn,
        );
        return;

      case VoiceCommandAction.stopSpeaking:
        await speechService.stopSpeaking();
        _finishVoiceTurn(session, turn, VoiceTurnOutcome.speechStopped);
        return;

      case VoiceCommandAction.emergency:
        _releaseVoiceExplicitResponse(session, turn);
        _finishVoiceTurn(session, turn, VoiceTurnOutcome.completed);
        unawaited(_openSos(language));
        return;

      case VoiceCommandAction.stopAssistant:
        _releaseVoiceExplicitResponse(session, turn);
        await speechService.stopSpeaking();
        await _stopAssistant(
          finalStatus: language == 'ar' ? 'جاهز للبدء' : 'Ready to start',
          stoppedCue: true,
        );
        return;
    }
  }

  Future<void> _answerVisualQuestion(
    String question,
    String language,
    int session,
    int turn,
  ) async {
    try {
      final result = await webRTCService.askAssistant(
        question: question,
        language: language,
        allowCloud: _cloudImageConsent,
        context: _conversationContext,
        approximateLocation: isWeatherQuestion(question)
            ? await _approximateLocationForWeather()
            : null,
      );
      if (!mounted || session != _sessionId || turn != _voiceTurnId) return;

      final age = DateTime.now().toUtc().difference(result.capturedAt);
      if (age > detectionLifetime || age < -clockSkewTolerance) {
        throw StateError('The camera evidence became stale. Please try again.');
      }

      setState(() {
        _lastAnswerSource = result.source;
        _assistantNotice = result.notice.isEmpty ? null : result.notice;
        _conversationContext.add(
          AssistantContextTurn(question: question, answer: result.answer),
        );
        if (_conversationContext.length > 4) {
          _conversationContext.removeAt(0);
        }
      });
      await _speakVoiceAnswer(result.answer, language, session, turn);
    } catch (error) {
      if (!mounted || session != _sessionId || turn != _voiceTurnId) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.visualAnalysis,
        error,
        language: language,
      );
      final answer = language == 'ar'
          ? 'تعذر تحليل إطار حديث للكاميرا. ثبّت الهاتف وحاول مرة أخرى.'
          : 'I could not analyze a fresh camera frame. Hold the phone steady and try again.';
      await _speakVoiceAnswer(
        answer,
        language,
        session,
        turn,
        error: guidance.displayMessage,
      );
    }
  }

  Future<void> _answerMemoryQuestion(
    String question,
    String language,
    int session,
    int turn,
  ) async {
    if (!_memoryEnabled) {
      final answer = language == 'ar'
          ? 'الذاكرة البصرية متوقفة. فعّل حفظ بيانات الملاحظات أولاً.'
          : 'Visual memory is off. Enable observation metadata memory first.';
      await _speakVoiceAnswer(answer, language, session, turn);
      return;
    }
    setState(() {
      _memoryBusy = true;
      _memoryStatus = 'Searching past observations...';
    });
    try {
      final result = await webRTCService.searchMemory(
        query: question,
        language: language,
      );
      if (!mounted || session != _sessionId || turn != _voiceTurnId) return;
      setState(() {
        _lastAnswerSource = 'memory:${result.mode}';
        _lastMemorySearch = result;
        _assistantNotice = result.mode == 'semantic' ? null : 'Memory search used text and object-label matching, not semantic vectors.';
        _memoryStatus = result.items.isEmpty
            ? 'No relevant memory found (${result.mode} search).'
            : '${result.items.length} memory result(s), ${result.mode} search.';
        _conversationContext.add(
          AssistantContextTurn(question: question, answer: result.answer),
        );
        if (_conversationContext.length > 4) {
          _conversationContext.removeAt(0);
        }
      });
      await _speakVoiceAnswer(result.answer, language, session, turn);
    } catch (error) {
      if (!mounted || session != _sessionId || turn != _voiceTurnId) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.memorySearch,
        error,
        language: language,
      );
      await _speakVoiceAnswer(
        language == 'ar'
            ? 'تعذر البحث في الذاكرة البصرية.'
            : 'Visual memory search is unavailable.',
        language,
        session,
        turn,
        error: guidance.displayMessage,
      );
    } finally {
      if (mounted && session == _sessionId && turn == _voiceTurnId) {
        setState(() => _memoryBusy = false);
      }
    }
  }

  Future<void> _rememberCurrentObservation(
    String language,
    int session,
    int turn,
  ) async {
    if (!_memoryEnabled) {
      await _speakVoiceAnswer(
        language == 'ar'
            ? 'الذاكرة البصرية متوقفة. فعّل حفظ بيانات الملاحظات من الإعدادات أولاً.'
            : 'Visual memory is off. Enable observation metadata in Settings first.',
        language,
        session,
        turn,
      );
      return;
    }
    setState(() {
      _memoryBusy = true;
      _memoryStatus = 'Saving the current observation...';
    });
    try {
      final location = await _captureLocationForMemory();
      final result = await webRTCService.rememberCurrentObservation(
        locationRequested: _locationMemoryConsent,
        location: location,
      );
      if (!_isCurrentVoiceTurn(session, turn)) return;
      final answer = result.saved
          ? language == 'ar'
                ? result.mediaProtected
                      ? 'حفظت الملاحظة مع صورة محمية.'
                      : _protectedMediaConsent
                      ? 'حفظت بيانات الملاحظة فقط. تعذرت معالجة الخصوصية، لذلك لم أحفظ صورة.'
                      : 'حفظت الملاحظة.'
                : result.mediaProtected
                ? 'I saved the observation with a protected image.'
                : _protectedMediaConsent
                ? 'I saved the observation metadata only. Privacy processing was unavailable, so I did not store an image.'
                : 'I saved the observation.'
          : language == 'ar'
          ? 'هذه الملاحظة محفوظة حديثاً، لذلك لم أنشئ نسخة مكررة.'
          : 'That observation was saved recently, so I did not create a duplicate.';
      final locationAnswer = !result.saved || !_locationMemoryConsent
          ? ''
          : result.observation.location.isAvailable
          ? language == 'ar'
                ? ' وحفظت موقعاً جديداً معها.'
                : ' I also saved a fresh location with it.'
          : language == 'ar'
          ? ' تعذر تحديد الموقع، لذلك لم أربط إحداثيات بهذه الذاكرة.'
          : ' Location was unavailable, so I did not attach coordinates.';
      setState(() {
        _lastAnswerSource = 'memory:manual';
        _memoryStatus = result.saved
            ? 'Saved the current observation.'
            : 'The current observation was already saved recently.';
        if (_protectedMediaConsent && result.saved) {
          _privacyStatus = result.mediaProtected
              ? 'The latest saved image was anonymized before storage.'
              : 'Privacy processing was unavailable, so no image was stored.';
        }
      });
      await _speakVoiceAnswer(answer + locationAnswer, language, session, turn);
    } catch (error) {
      if (!_isCurrentVoiceTurn(session, turn)) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.memorySave,
        error,
        language: language,
      );
      await _speakVoiceAnswer(
        guidance.displayMessage,
        language,
        session,
        turn,
        error: guidance.displayMessage,
      );
    } finally {
      if (_isCurrentVoiceTurn(session, turn)) {
        setState(() => _memoryBusy = false);
      }
    }
  }

  Future<void> _requestVoiceMemoryDeletion(
    String language,
    int session,
    int turn,
  ) async {
    final items = _lastMemorySearch?.items ?? const <VisualMemoryItem>[];
    if (items.isEmpty) {
      await _speakVoiceAnswer(
        language == 'ar'
            ? 'لا توجد ذاكرة محددة للحذف. اسأل عن ذاكرة أولاً.'
            : 'No memory is selected. Ask about a past memory first.',
        language,
        session,
        turn,
      );
      return;
    }
    final selected = items.first;
    setState(() {
      _pendingMemoryDeleteId = selected.id;
      _pendingMemoryDeleteExpiresAt = DateTime.now().add(
        const Duration(minutes: 1),
      );
      _memoryStatus = 'Waiting for spoken confirmation before deletion.';
    });
    await _speakVoiceAnswer(
      language == 'ar'
          ? 'سأحذف هذه الذاكرة نهائياً: ${selected.summary} قل نعم احذفها، أو قل لا تحذفها.'
          : 'I will permanently delete this memory: ${selected.summary} Say confirm delete, or say cancel delete.',
      language,
      session,
      turn,
    );
  }

  Future<void> _confirmVoiceMemoryDeletion(
    String language,
    int session,
    int turn,
  ) async {
    final memoryId = _pendingMemoryDeleteId;
    final expiresAt = _pendingMemoryDeleteExpiresAt;
    if (memoryId == null ||
        expiresAt == null ||
        DateTime.now().isAfter(expiresAt)) {
      setState(() {
        _pendingMemoryDeleteId = null;
        _pendingMemoryDeleteExpiresAt = null;
      });
      await _speakVoiceAnswer(
        language == 'ar'
            ? 'لا يوجد طلب حذف بانتظار التأكيد. قل احذف هذه الذاكرة أولاً.'
            : 'There is no pending deletion. Say delete this memory first.',
        language,
        session,
        turn,
      );
      return;
    }
    setState(() {
      _memoryBusy = true;
      _memoryStatus = 'Deleting the confirmed memory...';
    });
    try {
      final deleted = await webRTCService.deleteMemory(memoryId);
      if (!_isCurrentVoiceTurn(session, turn)) return;
      setState(() {
        _pendingMemoryDeleteId = null;
        _pendingMemoryDeleteExpiresAt = null;
        if (deleted) _lastMemorySearch = null;
        _memoryStatus = deleted
            ? 'Deleted the selected memory.'
            : 'The selected memory was not found.';
      });
      await _speakVoiceAnswer(
        deleted
            ? language == 'ar'
                  ? 'تم حذف الذاكرة.'
                  : 'The memory was deleted.'
            : language == 'ar'
            ? 'لم أجد هذه الذاكرة. ربما حذفت سابقاً.'
            : 'I could not find that memory. It may already have been deleted.',
        language,
        session,
        turn,
      );
    } catch (error) {
      if (!_isCurrentVoiceTurn(session, turn)) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.memoryClear,
        error,
        language: language,
      );
      await _speakVoiceAnswer(
        guidance.displayMessage,
        language,
        session,
        turn,
        error: guidance.displayMessage,
      );
    } finally {
      if (_isCurrentVoiceTurn(session, turn)) {
        setState(() => _memoryBusy = false);
      }
    }
  }

  Future<void> _cancelVoiceMemoryDeletion(
    String language,
    int session,
    int turn,
  ) async {
    final pending = _pendingMemoryDeleteId != null;
    setState(() {
      _pendingMemoryDeleteId = null;
      _pendingMemoryDeleteExpiresAt = null;
      if (pending) _memoryStatus = 'Memory deletion canceled.';
    });
    await _speakVoiceAnswer(
      pending
          ? language == 'ar'
                ? 'تم إلغاء الحذف. احتفظت بالذاكرة.'
                : 'Deletion canceled. I kept the memory.'
          : language == 'ar'
          ? 'لا يوجد طلب حذف لإلغائه.'
          : 'There is no pending deletion to cancel.',
      language,
      session,
      turn,
    );
  }

  Future<void> _rememberCurrentFromScreen() async {
    if (!_assistantActive || !_connectionReady || _memoryBusy) return;
    setState(() {
      _memoryBusy = true;
      _memoryStatus = 'Saving the current observation...';
    });
    try {
      final location = await _captureLocationForMemory();
      final result = await webRTCService.rememberCurrentObservation(
        locationRequested: _locationMemoryConsent,
        location: location,
      );
      if (!mounted) return;
      setState(() {
        _memoryStatus = result.saved
            ? result.mediaProtected
                  ? result.observation.location.isAvailable
                        ? 'Saved the current observation, protected image, and fresh location.'
                        : 'Saved the current observation with a protected image${_locationMemoryConsent ? '; location was unavailable' : ''}.'
                  : result.observation.location.isAvailable
                  ? 'Saved the current observation with a fresh location.'
                  : 'Saved the current observation${_locationMemoryConsent ? '; location was unavailable' : ''}.'
            : 'This observation was already saved recently.';
        if (_protectedMediaConsent && result.saved) {
          _privacyStatus = result.mediaProtected
              ? 'The latest saved image was anonymized before storage.'
              : 'Privacy processing was unavailable, so no image was stored.';
        }
      });
    } catch (error) {
      if (!mounted) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.memorySave,
        error,
        language: _effectiveInterfaceLanguage,
      );
      setState(() => _memoryStatus = guidance.displayMessage);
    } finally {
      if (mounted) setState(() => _memoryBusy = false);
    }
  }

  void _replaceMemorySearchItem(
    String memoryId,
    VisualMemoryItem? replacement,
  ) {
    final current = _lastMemorySearch;
    if (current == null) return;
    final items = <VisualMemoryItem>[];
    for (final item in current.items) {
      if (item.id != memoryId) {
        items.add(item);
      } else if (replacement != null) {
        items.add(replacement);
      }
    }
    _lastMemorySearch = VisualMemorySearchResult(
      requestId: current.requestId,
      mode: current.mode,
      answer: current.answer,
      items: items,
    );
  }

  Future<void> _deleteSavedLocationFromScreen(VisualMemoryItem item) async {
    if (_memoryBusy || !item.location.canDelete) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete saved location?'),
        content: const Text(
          'This removes the coordinates from this memory but keeps the observation.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete location'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _memoryBusy = true);
    try {
      final deleted = await webRTCService.deleteMemoryLocation(item.id);
      if (!mounted) return;
      setState(() {
        if (deleted) {
          _replaceMemorySearchItem(
            item.id,
            VisualMemoryItem(
              id: item.id,
              createdAt: item.createdAt,
              summary: item.summary,
              objectLabels: item.objectLabels,
              source: item.source,
              score: item.score,
              location: const SavedMemoryLocation(status: 'deleted'),
            ),
          );
        }
        _memoryStatus = deleted
            ? 'Deleted the saved location; the observation remains.'
            : 'No saved location was found.';
      });
    } catch (error) {
      if (!mounted) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.memoryClear,
        error,
        language: _effectiveInterfaceLanguage,
      );
      setState(() => _memoryStatus = guidance.displayMessage);
    } finally {
      if (mounted) setState(() => _memoryBusy = false);
    }
  }

  Future<void> _deleteMemoryFromScreen(VisualMemoryItem item) async {
    if (_memoryBusy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this memory?'),
        content: const Text(
          'This permanently deletes the observation, its saved location, and any protected image.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete memory'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _memoryBusy = true);
    try {
      final deleted = await webRTCService.deleteMemory(item.id);
      if (!mounted) return;
      setState(() {
        if (deleted) _replaceMemorySearchItem(item.id, null);
        _memoryStatus = deleted
            ? 'Deleted the selected memory and its private data.'
            : 'The selected memory was not found.';
      });
    } catch (error) {
      if (!mounted) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.memoryClear,
        error,
        language: _effectiveInterfaceLanguage,
      );
      setState(() => _memoryStatus = guidance.displayMessage);
    } finally {
      if (mounted) setState(() => _memoryBusy = false);
    }
  }

  String _memoryConfigurationStatus(VisualMemoryConfiguration configuration) {
    if (!configuration.enabled) return 'Observation memory is off.';
    if (configuration.storage == 'unavailable') {
      return 'Observation memory is unavailable; live camera features continue.';
    }
    if (!configuration.semanticConsent) {
      return 'Metadata memory is on (${configuration.storage}); search uses text and object labels.';
    }
    if (!configuration.semanticServerEnabled) {
      return 'Metadata memory is on (${configuration.storage}); semantic consent is on, but the server provider is disabled, so search falls back to text.';
    }
    return 'Metadata memory is on (${configuration.storage}); ${configuration.semanticProvider} semantic embeddings are enabled when provider requests succeed.';
  }

  Future<void> _configureMemoryPreferences() async {
    if (_memoryBusy) return;
    await _persistAssistantPreferences();
    if (!_assistantActive || !_connectionReady) {
      if (!mounted) return;
      setState(() {
        _memoryStatus = _memoryEnabled
            ? 'Memory preference saved. It will apply when the assistant connects.'
            : 'Observation metadata memory is off.';
        _privacyStatus = _protectedMediaConsent
            ? 'Protected snapshot preference saved. Server availability will be verified on connection.'
            : 'Protected snapshot storage is off.';
      });
      return;
    }
    final session = _sessionId;
    final requestedMediaConsent = _protectedMediaConsent;
    setState(() {
      _memoryBusy = true;
      _memoryStatus = 'Applying memory setting...';
    });
    try {
      final configuration = await webRTCService.configureMemory(
        enabled: _memoryEnabled,
        semanticConsent: _semanticMemoryConsent,
        mediaConsent: _protectedMediaConsent,
        locationConsent: _locationMemoryConsent,
      );
      if (!mounted || session != _sessionId) return;
      setState(() {
        _memoryConfiguration = configuration;
        _memoryEnabled = configuration.enabled;
        _semanticMemoryConsent = configuration.semanticConsent;
        _protectedMediaConsent = configuration.mediaConsent;
        _locationMemoryConsent = configuration.locationConsent;
        _memoryStatus = _memoryConfigurationStatus(configuration);
        _privacyStatus = configuration.mediaConsent
            ? 'Protected snapshot storage is on. Faces and detected people are anonymized before persistence.'
            : requestedMediaConsent && !configuration.mediaServerEnabled
            ? 'Protected snapshot storage is unavailable because the server privacy feature is disabled.'
            : requestedMediaConsent
            ? 'Protected snapshot storage could not be enabled. Check the server privacy configuration.'
            : 'Protected snapshot storage is off.';
      });
      unawaited(_persistAssistantPreferences());
    } catch (error) {
      if (!mounted || session != _sessionId) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.memorySettings,
        error,
        language: _speechLanguage,
      );
      setState(() {
        _memoryStatus = guidance.displayMessage;
        if (requestedMediaConsent) {
          _privacyStatus =
              'Protected snapshot preference was saved but could not be applied to this session. ${guidance.displayMessage}';
        }
      });
    } finally {
      if (mounted && session == _sessionId) {
        setState(() => _memoryBusy = false);
      }
    }
  }

  Future<void> _confirmAndClearMemories() async {
    if (!_assistantActive || !_connectionReady || _memoryBusy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear personal visual memories?'),
        content: const Text(
          'This permanently deletes all saved observation metadata for the current user. It does not affect the live camera.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Clear memories'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _memoryBusy = true;
      _memoryStatus = 'Clearing personal memories...';
    });
    try {
      final deleted = await webRTCService.clearMemories();
      if (mounted) {
        setState(() {
          _lastSavedMemory = null;
          _lastMemorySearch = null;
          _memoryStatus = 'Cleared $deleted personal memories.';
        });
      }
    } catch (error) {
      if (mounted) {
        final guidance = OperationFailureGuidance.from(
          UserOperation.memoryClear,
          error,
          language: _speechLanguage,
        );
        setState(() => _memoryStatus = guidance.displayMessage);
      }
    } finally {
      if (mounted) setState(() => _memoryBusy = false);
    }
  }

  Future<void> _configureDashboardLiveView(bool enabled) async {
    if (_dashboardLiveBusy) return;
    setState(() => _dashboardLiveConsent = enabled);
    await _persistAssistantPreferences();
    if (!_assistantActive || !_connectionReady) {
      if (mounted) {
        setState(() {
          _assistantNotice = enabled
              ? 'Dashboard sharing preference saved. It will apply only while the assistant is connected.'
              : 'Dashboard sharing is off.';
        });
      }
      return;
    }
    final session = _sessionId;
    setState(() => _dashboardLiveBusy = true);
    try {
      final confirmed = await webRTCService.configureDashboardLiveView(
        enabled: enabled,
      );
      if (!mounted || session != _sessionId) return;
      setState(() => _dashboardLiveConsent = confirmed);
      await _persistAssistantPreferences();
    } catch (error) {
      if (!mounted || session != _sessionId) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.dashboardLive,
        error,
        language: _speechLanguage,
      );
      setState(() => _errorMessage = guidance.displayMessage);
      if (!enabled) {
        await _stopAssistant(
          finalStatus: 'Dashboard sharing disabled',
          finalError: 'The live session was stopped because sharing revocation could not be confirmed.',
        );
      }
    } finally {
      if (mounted && session == _sessionId) {
        setState(() => _dashboardLiveBusy = false);
      }
    }
  }

  Future<void> _answerVoiceLocation(
    String language,
    int session,
    int turn,
  ) async {
    try {
      final location = await locationService.getApproximateLocation();
      if (!mounted || session != _sessionId || turn != _voiceTurnId) return;
      setState(() => _currentLocation = location);

      String? place;
      try {
        place = await _placeNames.spokenPlace(
          latitude: location.latitude,
          longitude: location.longitude,
          accuracyMeters: location.accuracyMeters,
          language: language,
        );
      } catch (_) {
        place = null;
      }
      if (!mounted || session != _sessionId || turn != _voiceTurnId) return;
      final answer =
          place ??
          (language == 'ar'
              ? 'عرفت موقعك بس ما قدرت لاقي اسم المكان هلق. جرّب كمان شوي.'
              : 'I have your position but could not find the place name right now. Try again in a moment.');
      await _speakVoiceAnswer(answer, language, session, turn);
    } catch (error) {
      if (!mounted || session != _sessionId || turn != _voiceTurnId) return;
      final guidance = OperationFailureGuidance.from(
        UserOperation.location,
        error,
        language: language,
      );
      setState(() => _locationError = guidance.displayMessage);
      voiceTrace('location failed error=${error.runtimeType}');
      // Only blame permissions when permissions are the problem.
      final noSignal = error is LocationFixTimeout;
      final answer = noSignal
          ? (language == 'ar'
                ? 'ما قدرت لاقي إشارة الموقع هلق. جرّب قريب من شبّاك أو برّا.'
                : 'I cannot get a location signal right now. Try near a window or outside.')
          : (language == 'ar'
                ? 'تعذر تحديد الموقع. تحقق من إذن الموقع وخدمة تحديد الموقع.'
                : 'Location is unavailable. Check location permission and the device location service.');
      await _speakVoiceAnswer(
        answer,
        language,
        session,
        turn,
        error: guidance.displayMessage,
      );
    }
  }

  int? _spokenVoiceTurn;
  int? _spokenVoiceSession;

  Future<void> _speakVoiceAnswer(
    String answer,
    String language,
    int session,
    int turn, {
    String? error,
  }) async {
    if (!mounted || session != _sessionId || turn != _voiceTurnId) return;
    // One playback request per answer: a turn is never spoken twice.
    if (_spokenVoiceTurn == turn && _spokenVoiceSession == session) return;
    _spokenVoiceTurn = turn;
    _spokenVoiceSession = session;
    // One voice at a time: a warning being spoken is finished first.
    for (var waited = 0; speechService.isSpeaking && waited < 40; waited++) {
      if (waited == 0) voiceTrace('answer waits for the warning to finish');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted || session != _sessionId || turn != _voiceTurnId) return;
    voiceTrace('speak answer turn=$turn natural=$_naturalVoiceEnabled');
    var outcome = VoiceTurnOutcome.completed;
    setState(() {
      _voiceState = VoiceInteractionState.speaking;
      _voiceStatus = 'Speaking answer...';
      _lastVoiceAnswer = answer;
      _lastAnswerLanguage = language;
      _voiceError = error;
    });

    try {
      await speechService.speak(
        answer,
        language: language,
        preferNatural: _naturalVoiceEnabled,
        onInterruption: (transcript) =>
            _handleSpokenInterruption(transcript, session, turn),
        onSpeechDetected: () {
          voiceTrace('bargein playback stopped for user speech');
          if (mounted && session == _sessionId && turn == _voiceTurnId) {
            setState(() {
              _voiceState = VoiceInteractionState.transcribing;
              _voiceStatus = 'Listening to you...';
            });
          }
        },
      );
    } catch (speechError) {
      outcome = VoiceTurnOutcome.retryableFailure;
      if (mounted && session == _sessionId && turn == _voiceTurnId) {
        final guidance = OperationFailureGuidance.from(
          UserOperation.speechPlayback,
          speechError,
          language: language,
        );
        setState(() {
          _voiceError = guidance.displayMessage;
        });
      }
    } finally {
      _finishVoiceTurn(session, turn, outcome);
    }
  }

  Future<void> _handleSpokenInterruption(
    String transcript,
    int session,
    int interruptedTurn,
  ) async {
    if (!_isCurrentVoiceTurn(session, interruptedTurn)) {
      // Transcribing a barge-in takes a few seconds; meanwhile the watchdog
      // or an alert may re-arm listening, which moves the turn on. The
      // question is still the latest thing the person said: keep it unless
      // a newer question is already being heard or answered.
      final idleListening =
          session == _sessionId &&
          !_voiceSpeaking &&
          !_voiceUnderstanding &&
          _voiceState != VoiceInteractionState.transcribing &&
          _liveTranscript.trim().isEmpty;
      if (!idleListening) return;
      voiceTrace('late barge-in question kept');
      _handsFreeTimer?.cancel();
      try {
        await speechService.stopListening();
      } catch (_) {}
    }
    _releaseVoiceExplicitResponse(session, interruptedTurn);
    final replacementTurn = ++_voiceTurnId;
    if (!await _beginVoiceExplicitResponse(session, replacementTurn)) return;
    await _handleVoiceQuestion(transcript, session, replacementTurn);
  }

  Future<void> _repeatLastAnswer() async {
    final answer = _lastVoiceAnswer;
    if (answer == null || answer.trim().isEmpty || !_assistantActive) return;

    final session = _sessionId;
    final turn = ++_voiceTurnId;
    if (!await _beginVoiceExplicitResponse(session, turn)) return;
    await _speakVoiceAnswer(answer, _lastAnswerLanguage, session, turn);
  }

  Future<void> _stopSpeech() async {
    final session = _sessionId;
    final stoppedTurn = _voiceTurnId;
    final turn = ++_voiceTurnId;
    try {
      await speechService.stopSpeaking();
    } catch (_) {
      debugPrint('Speech cancellation reported an error.');
    } finally {
      _releaseVoiceExplicitResponse(session, stoppedTurn);
      _finishVoiceTurn(
        session,
        turn,
        VoiceTurnOutcome.speechStopped,
        releaseExplicitResponse: false,
      );
    }
  }

  Future<void> _setSpeechMuted(bool value) async {
    setState(() => _speechMuted = value);
    int? mutedSession;
    int? mutedTurn;
    if (value) {
      mutedSession = _sessionId;
      mutedTurn = _voiceTurnId;
      ++_voiceTurnId;
    }
    var controlsFailed = false;
    try {
      await runBestEffortCleanup([
        () => speechService.setMuted(value),
        () => alertCoordinator.setMuted(value || _alertsMuted),
      ]);
    } catch (_) {
      controlsFailed = true;
      try {
        await runBestEffortCleanup([
          () => speechService.setMuted(true),
          () => speechService.stopSpeaking(),
          () => alertCoordinator.setMuted(true),
        ]);
      } catch (_) {
        // The UI still fails closed and requires an app restart.
      }
    } finally {
      if (value) {
        _releaseVoiceExplicitResponse(mutedSession!, mutedTurn!);
        _releaseOCRExplicitResponse();
        alertCoordinator.endExplicitResponse();
      }
    }

    if (!mounted) return;
    if (controlsFailed) {
      final guidance = OperationFailureGuidance.from(
        UserOperation.speechControl,
        StateError('speech control unavailable'),
        language: _effectiveInterfaceLanguage,
      );
      setState(() {
        _speechMuted = true;
        _voiceState = VoiceInteractionState.idle;
        _voiceStatus = 'Speech controls unavailable';
        _voiceError = guidance.displayMessage;
      });
      return;
    }

    if (value) {
      setState(() {
        _voiceState = VoiceInteractionState.idle;
        _voiceStatus = 'Speech muted; answers remain visible';
      });
      _scheduleHandsFreeListening();
    } else {
      _scheduleHandsFreeListening();
    }
  }

  Future<void> _setHandsFreeEnabled(bool value) async {
    _handsFreeTimer?.cancel();
    setState(() {
      _handsFreeEnabled = value;
      _voiceError = null;
      _voiceStatus = value
          ? (_assistantActive
                ? 'Ready for a spoken question'
                : 'Listening for Start Assistant')
          : 'Hands-free foreground listening is off';
    });
    await _persistAssistantPreferences();
    if (!value) {
      final session = _sessionId;
      final disabledTurn = _voiceTurnId;
      final turn = ++_voiceTurnId;
      try {
        await runBestEffortCleanup([
          () => keywordActivationService.stop(),
          () => speechService.stopListening(),
        ]);
      } catch (_) {
        debugPrint('Hands-free input cancellation reported an error.');
      } finally {
        _releaseVoiceExplicitResponse(session, disabledTurn);
        _finishVoiceTurn(
          session,
          turn,
          VoiceTurnOutcome.handsFreeDisabled,
          releaseExplicitResponse: false,
        );
      }
      return;
    }
    _scheduleHandsFreeListening();
  }

  Future<void> _readText() async {
    if (!_assistantActive || !_connectionReady || _ocrPending) return;

    final session = _sessionId;
    final explicitResponseLease = await alertCoordinator
        .beginExplicitResponse();
    if (!mounted ||
        session != _sessionId ||
        !_assistantActive ||
        !_connectionReady) {
      alertCoordinator.endExplicitResponse(explicitResponseLease);
      if (mounted && session == _sessionId) {
        _scheduleHandsFreeListening();
      }
      return;
    }
    _ocrExplicitResponseLease = explicitResponseLease;

    setState(() {
      _ocrPending = true;
      _ocrRequestId = null;
      _ocrError = null;
      _ocrText = null;
    });

    try {
      final id = await webRTCService.requestOCR();

      if (!mounted || session != _sessionId) {
        return;
      }

      _ocrRequestId = id;
      _ocrTimeout?.cancel();

      _ocrTimeout = Timer(const Duration(seconds: 25), () {
        if (!mounted || session != _sessionId || !_ocrPending) {
          return;
        }

        setState(() {
          _ocrPending = false;
          _ocrError = OperationFailureGuidance.from(
            UserOperation.textRecognition,
            TimeoutException('text recognition timed out'),
            language: _speechLanguage,
          ).displayMessage;
        });
        _releaseOCRExplicitResponse();
        _scheduleHandsFreeListening();
      });
    } catch (error) {
      if (!mounted || session != _sessionId) return;

      final guidance = OperationFailureGuidance.from(
        UserOperation.textRecognition,
        error,
        language: _speechLanguage,
      );
      setState(() {
        _ocrPending = false;
        _ocrError = guidance.displayMessage;
      });
      _releaseOCRExplicitResponse();
      _scheduleHandsFreeListening();
    }
  }

  void _receiveOCR(VisionOCRResult result, int session) {
    if (!mounted ||
        session != _sessionId ||
        !_ocrPending ||
        result.requestId != _ocrRequestId) {
      return;
    }

    _ocrTimeout?.cancel();
    final explicitResponseLease = _takeOCRExplicitResponseLease();

    setState(() {
      _ocrPending = false;
      _ocrText = result.text;
      _ocrError = null;
    });

    if (_speakOCR) {
      final spokenText = result.text.trim().isNotEmpty
          ? result.text
          : (_speechLanguage == 'ar'
                ? 'لم أتمكن من قراءة أي نص. حاول تثبيت الهاتف والاقتراب من النص.'
                : 'I could not read any text. Hold the phone steady and try again.');
      final speechLanguage = result.text.trim().isEmpty
          ? _speechLanguage
          : selectOCRSpeechLanguage(result.text, fallback: _speechLanguage);
      unawaited(
        _speakExplicitText(
          spokenText,
          session,
          language: speechLanguage,
          explicitResponseLease: explicitResponseLease,
        ),
      );
    } else {
      if (explicitResponseLease != null) {
        alertCoordinator.endExplicitResponse(explicitResponseLease);
      }
      _scheduleHandsFreeListening();
    }
  }

  Future<void> _speakExplicitText(
    String text,
    int session, {
    String? language,
    int? explicitResponseLease,
  }) async {
    // Read-out text can be long, so it listens for the owner like an answer
    // does: speaking ducks the reading, a question or "stop" replaces it.
    final turn = ++_voiceTurnId;
    voiceTrace('speak read text turn=$turn chars=${text.length}');
    try {
      await speechService.speak(
        text,
        language: language ?? _speechLanguage,
        preferNatural: _naturalVoiceEnabled,
        onInterruption: (transcript) =>
            _handleSpokenInterruption(transcript, session, turn),
        onSpeechDetected: () {
          voiceTrace('bargein reading stopped for user speech');
          if (_isCurrentVoiceTurn(session, turn)) {
            setState(() {
              _voiceState = VoiceInteractionState.transcribing;
              _voiceStatus = 'Listening to you...';
            });
          }
        },
      );
    } catch (error) {
      debugPrint('Speech playback unavailable.');
      if (mounted) {
        final guidance = OperationFailureGuidance.from(
          UserOperation.speechPlayback,
          error,
          language: language ?? _speechLanguage,
        );
        setState(() {
          _ocrError = guidance.displayMessage;
        });
      }
    } finally {
      if (mounted && session == _sessionId) {
        if (explicitResponseLease != null) {
          alertCoordinator.endExplicitResponse(explicitResponseLease);
        }
        // An interruption already moved on to the next question.
        if (_isCurrentVoiceTurn(session, turn)) {
          _scheduleHandsFreeListening();
        }
      }
    }
  }

  void _receiveOCRError(String requestId, String message, int session) {
    if (!mounted || session != _sessionId || requestId != _ocrRequestId) {
      return;
    }

    _ocrTimeout?.cancel();

    final guidance = OperationFailureGuidance.from(
      UserOperation.textRecognition,
      message,
      language: _speechLanguage,
    );
    setState(() {
      _ocrPending = false;
      _ocrError = guidance.displayMessage;
    });
    _releaseOCRExplicitResponse();
    _scheduleHandsFreeListening();
  }

  Future<void> _speakText(String text, {String? language}) async {
    try {
      await speechService.speak(
        text,
        language: language ?? _speechLanguage,
        preferNatural: _naturalVoiceEnabled,
      );
    } catch (error) {
      debugPrint('Speech playback unavailable.');
      if (mounted) {
        final guidance = OperationFailureGuidance.from(
          UserOperation.speechPlayback,
          error,
          language: language ?? _speechLanguage,
        );
        setState(() {
          _ocrError = guidance.displayMessage;
        });
      }
    }
  }

  Future<void> _playVoiceSample(String text, String language) async {
    final explicitResponseLease = await alertCoordinator
        .beginExplicitResponse();
    // Treat the sample as a spoken turn: otherwise a hands-free re-arm starts
    // listening, which stops speech output and cut the sample off on device.
    _handsFreeTimer?.cancel();
    final turn = ++_voiceTurnId;
    setState(() => _voiceState = VoiceInteractionState.speaking);
    try {
      await _speakText(text, language: language);
    } finally {
      alertCoordinator.endExplicitResponse(explicitResponseLease);
      if (mounted && turn == _voiceTurnId) {
        setState(() => _voiceState = VoiceInteractionState.idle);
      }
      _scheduleHandsFreeListening();
    }
  }

  Future<void> _testSpeech() async {
    setState(() => _ocrError = null);
    final language = _effectiveInterfaceLanguage;
    final message = language == 'ar'
        ? 'مرحباً. الصوت يعمل في تطبيق إم إم دي بي فيجن.'
        : 'Hello. MMDB Vision speech is working.';
    final explicitResponseLease = await alertCoordinator
        .beginExplicitResponse();
    try {
      await _speakText(message, language: language);
    } finally {
      alertCoordinator.endExplicitResponse(explicitResponseLease);
      _scheduleHandsFreeListening();
    }
  }

  Future<void> _setSpeechLanguagePreference(String value) async {
    final normalized = VoiceLanguagePolicy.normalizePreference(value);
    _handsFreeTimer?.cancel();
    await runBestEffortCleanup([
      () => keywordActivationService.stop(),
      () => speechService.stopListening(),
    ]).catchError((_) {});
    if (!mounted) return;
    setState(() {
      _speechLanguage = normalized;
      _liveTranscript = '';
      _voiceError = null;
    });
    await _persistAssistantPreferences();
    alertCoordinator.setLanguage(_effectiveInterfaceLanguage);
    _scheduleHandsFreeListening(const Duration(milliseconds: 300));
  }

  Future<void> _setCloudImageConsent(bool value) async {
    setState(() => _cloudImageConsent = value);
    await _persistAssistantPreferences();
  }

  Future<void> _setNaturalVoiceEnabled(bool value) async {
    setState(() => _naturalVoiceEnabled = value);
    speechService.naturalVoicePreferred = value;
    await _persistAssistantPreferences();
  }

  Future<void> _startAssistant() async {
    _voiceRetryBudget.reset();
    await _preferencesReady;
    if (!mounted) return;
    if (!_rendererReady ||
        _isStarting ||
        _isStopping ||
        _assistantActive ||
        _resourceCleanupFailed) {
      return;
    }

    _cancelConnectionRecovery();
    try {
      await runBestEffortCleanup([
        () => keywordActivationService.stop(),
        () => speechService.stopListening(),
      ]);
    } catch (_) {
      // Both microphone owners were attempted. Session startup can continue;
      // any subsequent recorder failure is surfaced through bounded voice
      // guidance instead of silently stranding the hands-free state.
      debugPrint('Idle microphone handoff reported an error.');
    }

    final session = ++_sessionId;
    voiceTrace('assistant starting session=$session');

    setState(() {
      _isStarting = true;
      _connectionReady = false;
      _status = 'Connecting...';
      _errorMessage = null;
      _latestResult = null;
      _latestScene = null;
      _conversationContext.clear();
      _lastAnswerSource = null;
      _assistantNotice = null;
      _memoryConfiguration = null;
      _lastSavedMemory = null;
      _lastMemorySearch = null;
      _pendingMemoryDeleteId = null;
      _pendingMemoryDeleteExpiresAt = null;
    });

    await _connectAssistantSession(session, recovering: false);
  }

  Future<void> _connectAssistantSession(
    int session, {
    required bool recovering,
  }) async {
    try {
      webRTCService.setDesiredSessionPreferences(
        memoryEnabled: _memoryEnabled,
        semanticMemoryConsent: _semanticMemoryConsent,
        protectedMediaConsent: _protectedMediaConsent,
        locationMemoryConsent: _locationMemoryConsent,
        dashboardLiveConsent: _dashboardLiveConsent,
      );
      await webRTCService.connect(
        onStateChanged: (state) => _handleConnectionState(state, session),
        onDetections: (result) => _receiveDetections(result, session),
        onSceneObservation: (result) =>
            _receiveSceneObservation(result, session),
        onOCRResult: (result) => _receiveOCR(result, session),
        onOCRError: (id, text) => _receiveOCRError(id, text, session),
        onMemoryObservationSaved: (observation) =>
            _receiveSavedMemory(observation, session),
      );

      if (!mounted || session != _sessionId) return;

      final memoryConfiguration = webRTCService.lastMemoryConfiguration;

      _renderer.srcObject = webRTCService.localStream;
      alertCoordinator.startSession(language: _effectiveInterfaceLanguage);
      await alertCoordinator.setMuted(_alertsMuted || _speechMuted);

      setState(() {
        _assistantActive = true;
        _isStarting = false;
        _connectionReady = true;
        _connectionRecovering = false;
        _connectionRecoveryAttempts = 0;
        _errorMessage = null;
        _status = recovering ? 'Live stream restored' : 'Live stream connected';
        if (memoryConfiguration != null) {
          _memoryConfiguration = memoryConfiguration;
          _memoryEnabled = memoryConfiguration.enabled;
          _semanticMemoryConsent = memoryConfiguration.semanticConsent;
          _protectedMediaConsent = memoryConfiguration.mediaConsent;
          _locationMemoryConsent = memoryConfiguration.locationConsent;
          _memoryStatus = _memoryConfigurationStatus(memoryConfiguration);
          _privacyStatus = memoryConfiguration.mediaConsent
              ? 'Protected snapshot storage is on. Faces and detected people are anonymized before persistence.'
              : memoryConfiguration.mediaServerEnabled
              ? 'Protected snapshot storage is off.'
              : 'Protected snapshot storage is unavailable because the server privacy feature is disabled.';
        }
      });
      unawaited(_persistAssistantPreferences());
      webRTCService.onImportantSign = (sign) =>
          unawaited(_announceImportantSign(sign, session));
      webRTCService.onVisionAlert = (alert) =>
          unawaited(_announceVisionAlert(alert, session));
      _startLocationHints(session);
      unawaited(_applyImportantSignSettings());
      if (recovering) {
        final guidance = ConnectionRecoveryGuidance.forLanguage(
          _effectiveInterfaceLanguage,
        );
        await _announceStatus(guidance.restored, session);
      } else {
        await _playAssistantCue(AssistantCueKind.started, session);
      }
      _caregiverLive.assistantActive = true;
      _applyFallCheck();
      _scheduleHandsFreeListening(const Duration(milliseconds: 600));
    } catch (error) {
      if (!mounted || session != _sessionId) return;

      if (recovering && _assistantActive && !_isStopping) {
        setState(() {
          _connectionReady = false;
          _connectionRecovering = false;
          _status = 'Reconnect attempt failed';
          _latestResult = null;
          _latestScene = null;
        });
        _scheduleConnectionRecovery(session);
        return;
      }

      final guidance = StartupFailureGuidance.from(
        error,
        language: _effectiveInterfaceLanguage,
      );
      setState(() {
        _assistantActive = false;
        _isStarting = false;
        _connectionReady = false;
        _connectionRecovering = false;
        _status = 'Unable to connect';
        _errorMessage = guidance.displayMessage;
        _latestResult = null;
        _latestScene = null;
      });
      await _announceStatus(guidance.spokenMessage, session);
      _scheduleHandsFreeListening(const Duration(milliseconds: 700));
    }
  }

  /// Tone plus one short phrase in the interface language, so a blind user
  /// always knows whether the assistant is now on or off.
  Future<void> _playAssistantCue(AssistantCueKind kind, int session) async {
    if (!mounted || session != _sessionId) return;
    voiceTrace('assistant cue ${kind.name}');
    await _cuePlayer.play(kind);
    if (_speechMuted) return;
    final phrase = AssistantCuePhrases.of(kind)
        .forLanguage(_effectiveInterfaceLanguage);
    if (!mounted || session != _sessionId) return;
    int? lease;
    try {
      lease = await alertCoordinator.beginExplicitResponse();
      await speechService.stopListening();
      if (!mounted || session != _sessionId) return;
      await speechService.speak(phrase.text, language: phrase.language);
    } catch (_) {
      debugPrint('Assistant cue phrase unavailable.');
    } finally {
      if (lease != null) alertCoordinator.endExplicitResponse(lease);
    }
  }

  Future<void> _announceStatus(String message, int session) async {
    if (_speechMuted || !mounted || session != _sessionId) return;
    int? explicitResponseLease;
    try {
      explicitResponseLease = await alertCoordinator.beginExplicitResponse();
      await speechService.stopListening();
      if (!mounted || session != _sessionId || _speechMuted) return;
      await speechService.speak(
        message,
        language: _effectiveInterfaceLanguage,
        cacheable: true,
      );
    } catch (_) {
      debugPrint('Status announcement unavailable.');
    } finally {
      if (explicitResponseLease != null) {
        alertCoordinator.endExplicitResponse(explicitResponseLease);
      }
    }
  }

  void _handleConnectionState(RTCPeerConnectionState state, int session) {
    if (!mounted || session != _sessionId) return;

    var shouldRecover = false;
    setState(() {
      switch (state) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          _connectionRecoveryTimer?.cancel();
          _connectionRecoveryTimer = null;
          if (!_connectionRecovering) {
            _connectionRecoveryAttempts = 0;
          }
          _connectionReady = true;
          _errorMessage = null;
          _status = _connectionRecovering
              ? 'Finalizing restored connection...'
              : 'Live stream connected';
          break;

        case RTCPeerConnectionState.RTCPeerConnectionStateConnecting:
          _connectionReady = false;
          _status = _connectionRecovering
              ? 'Restoring live connection...'
              : 'Connecting...';
          break;

        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          _connectionReady = false;
          _latestResult = null;
          _latestScene = null;
          shouldRecover = _assistantActive && !_isStopping;
          _status = shouldRecover
              ? 'Connection interrupted; recovery scheduled'
              : 'Connection interrupted';
          break;

        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          _connectionReady = false;
          _latestResult = null;
          _latestScene = null;
          if (!_isStopping && !_connectionRecovering) {
            _status = 'Assistant stopped';
          }
          break;

        default:
          break;
      }
    });

    if (shouldRecover) {
      unawaited(alertCoordinator.cancelSession());
      _scheduleConnectionRecovery(session);
    }
  }

  void _scheduleConnectionRecovery(int session) {
    if (!mounted ||
        session != _sessionId ||
        !_assistantActive ||
        _isStopping ||
        _connectionReady ||
        _connectionRecovering ||
        _connectionRecoveryTimer != null) {
      return;
    }

    final attempt = _connectionRecoveryAttempts + 1;
    final delay = _connectionRecoveryPolicy.delayForAttempt(attempt);
    if (delay == null) {
      final guidance = ConnectionRecoveryGuidance.forLanguage(_speechLanguage);
      unawaited(
        _stopAssistant(
          finalStatus: 'Connection lost',
          finalError:
              'The live connection could not be restored after '
              '${_connectionRecoveryPolicy.maximumAttempts} attempts.',
          finalAnnouncement: guidance.exhausted,
        ),
      );
      return;
    }

    _connectionRecoveryAttempts = attempt;
    setState(() {
      _status =
          'Reconnecting in ${delay.inSeconds}s '
          '($attempt/${_connectionRecoveryPolicy.maximumAttempts})';
    });
    _connectionRecoveryTimer = Timer(delay, () {
      _connectionRecoveryTimer = null;
      if (!mounted ||
          session != _sessionId ||
          !_assistantActive ||
          _isStopping ||
          _connectionReady) {
        return;
      }
      unawaited(_recoverConnection(session));
    });
  }

  Future<void> _recoverConnection(int session) async {
    if (!mounted ||
        session != _sessionId ||
        !_assistantActive ||
        _isStopping ||
        _connectionReady ||
        _connectionRecovering) {
      return;
    }

    setState(() {
      _connectionRecovering = true;
      _status =
          'Restoring connection '
          '($_connectionRecoveryAttempts/'
          '${_connectionRecoveryPolicy.maximumAttempts})...';
      _errorMessage = null;
    });
    _renderer.srcObject = null;
    await _connectAssistantSession(session, recovering: true);
  }

  void _cancelConnectionRecovery() {
    _connectionRecoveryTimer?.cancel();
    _connectionRecoveryTimer = null;
    _connectionRecoveryAttempts = 0;
    _connectionRecovering = false;
  }

  Future<void> _stopAssistant({
    String finalStatus = 'Ready to start',
    String? finalError,
    String? finalAnnouncement,
    bool stoppedCue = false,
  }) async {
    if (_isStopping) return;

    _voiceRetryBudget.reset();
    _handsFreeTimer?.cancel();
    _locationHintTimer?.cancel();
    _locationHintTimer = null;
    _cancelConnectionRecovery();
    final stopSession = ++_sessionId;
    voiceTrace('assistant stopping session=$stopSession');
    if (_cameraViewers.isNotEmpty) {
      // The camera turns off with the assistant; end every share too.
      unawaited(AccountService.instance.stopCameraSharing().catchError((_) {}));
    }
    _caregiverLive.assistantActive = false;
    _fallMonitor.stop();
    ++_voiceTurnId;
    _ocrTimeout?.cancel();
    await alertCoordinator.cancelSession();
    _voiceExplicitResponseLease = null;
    _voiceExplicitResponseSession = null;
    _voiceExplicitResponseTurn = null;
    _ocrExplicitResponseLease = null;
    var cleanupSucceeded = false;

    setState(() {
      _isStopping = true;
      _assistantActive = false;
      _isStarting = false;
      _connectionReady = false;
      _status = 'Stopping...';
      _latestResult = null;
      _latestScene = null;
      _ocrPending = false;
      _ocrText = null;
      _ocrError = null;
      _ocrRequestId = null;
      _memoryBusy = false;
      _dashboardLiveBusy = false;
      _voiceState = VoiceInteractionState.idle;
      _voiceStatus = 'Ready for a spoken or typed question';
      _liveTranscript = '';
      _conversationContext.clear();
      _lastAnswerSource = null;
      _assistantNotice = null;
      _memoryConfiguration = null;
      _lastMemorySearch = null;
      _pendingMemoryDeleteId = null;
      _pendingMemoryDeleteExpiresAt = null;
    });

    try {
      _renderer.srcObject = null;

      await runBestEffortCleanup([
        () => keywordActivationService.stop(),
        () => speechService.stopListening(),
        () => speechService.stopSpeaking(),
        () => webRTCService.dispose(),
      ]);

      if (!mounted) return;

      setState(() {
        _status = finalStatus;
        _errorMessage = finalError;
      });
      voiceTrace('assistant stopped session=$stopSession');
      if (stoppedCue) {
        await _playAssistantCue(AssistantCueKind.stopped, stopSession);
      } else if (finalAnnouncement != null) {
        await _announceStatus(finalAnnouncement, stopSession);
      }
      cleanupSucceeded = true;
    } catch (_) {
      if (!mounted) return;

      final guidance = ResourceCleanupGuidance.forLanguage(
        _effectiveInterfaceLanguage,
      );
      setState(() {
        _resourceCleanupFailed = true;
        _status = 'Restart MMDB Vision';
        _errorMessage = guidance.displayMessage;
      });
      await _announceStatus(guidance.spokenMessage, stopSession);
    } finally {
      if (mounted) {
        setState(() => _isStopping = false);
        if (cleanupSucceeded) {
          _scheduleHandsFreeListening(const Duration(milliseconds: 700));
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appInForeground = true;
      _scheduleHandsFreeListening(const Duration(milliseconds: 800));
      return;
    }

    _appInForeground = false;
    _handsFreeTimer?.cancel();

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (_assistantActive || _isStarting) {
        unawaited(_stopAssistant(finalStatus: 'Paused — assistant stopped'));
      } else {
        unawaited(speechService.stopListening());
        unawaited(speechService.stopSpeaking());
        unawaited(keywordActivationService.stop());
      }
      return;
    }

    if (state == AppLifecycleState.inactive) {
      final session = _sessionId;
      final interruptedTurn = _voiceTurnId;
      ++_voiceTurnId;
      _releaseVoiceExplicitResponse(session, interruptedTurn);
      _releaseOCRExplicitResponse();
      _ocrTimeout?.cancel();
      unawaited(speechService.stopListening());
      unawaited(speechService.stopSpeaking());
      unawaited(keywordActivationService.stop());
      if (mounted) {
        final directive = VoiceTurnRecoveryPolicy.forOutcome(
          VoiceTurnOutcome.appBackgrounded,
        );
        setState(() {
          _voiceState = directive.state;
          _voiceStatus = directive.status;
          _ocrPending = false;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _freshnessTimer?.cancel();
    _ocrTimeout?.cancel();
    _handsFreeTimer?.cancel();
    _handsFreeWatchdogTimer?.cancel();
    _connectionRecoveryTimer?.cancel();
    _typedQuestionController.dispose();
    memoryGalleryService.dispose();

    ++_sessionId;
    ++_voiceTurnId;
    unawaited(alertCoordinator.cancelSession());
    if (_rendererReady) {
      _renderer.srcObject = null;
    }

    unawaited(speechService.dispose());
    unawaited(keywordActivationService.dispose());
    unawaited(_cuePlayer.dispose());
    _caregiverLive.stop();
    _fallMonitor.stop();
    unawaited(_caregiverCall?.end() ?? Future.value());

    unawaited(
      webRTCService.dispose().whenComplete(() async {
        if (_rendererReady) {
          await _renderer.dispose();
        }
      }),
    );

    super.dispose();
  }

  Widget _buildDetectionPanel() {
    final result = _latestResult;

    if (!_assistantActive || result == null) {
      return Text(
        _ui.arabic
            ? (_assistantActive
                  ? 'عم شوف شو قدامك…'
                  : 'شغّل المساعد لأوصف اللي قدامك.')
            : (_assistantActive
                  ? 'Looking at what is in front of you…'
                  : 'Start the assistant to hear what is in front of you.'),
        style: const TextStyle(color: AppColors.text, fontSize: 17),
      );
    }

    final age = DateTime.now().toUtc().difference(result.capturedAt);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Latest visual analysis',
          style: TextStyle(
            color: AppColors.accent,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          'Frame age: ${age.isNegative ? 0 : age.inSeconds}s',
          style: const TextStyle(color: AppColors.muted, fontSize: 12),
        ),
        const SizedBox(height: 8),
        if (_latestScene == null) ...[
          const Text(
            'Door/path detail analysis is disabled, unavailable, or waiting. '
            'Local object detection continues.',
            style: TextStyle(color: AppColors.muted, fontSize: 12),
          ),
          const SizedBox(height: 8),
        ],
        if (_latestScene != null) ...[
          Text(
            'Door: ${_latestScene!.doorState.replaceAll('_', ' ')} · '
            'Path: ${_latestScene!.pathState.replaceAll('_', ' ')}',
            style: const TextStyle(color: AppColors.text, fontSize: 12),
          ),
          const SizedBox(height: 8),
        ],
        if (result.groundSegmentation case final ground?) ...[
          Text(
            ground.status == 'observed' && ground.regions.isNotEmpty
                ? 'Model-labeled ground: ${ground.regions.map((region) => region.name).join(', ')} · '
                      'center-frame mask coverage ${(ground.centerPathCoverage * 100).round()}%. '
                      'This is not a crossing-safety assessment.'
                : 'No supported road or sidewalk surface was identified by the configured segmentation model.',
            style: const TextStyle(color: AppColors.muted, fontSize: 12),
          ),
          const SizedBox(height: 8),
        ],
        if (result.objects.isEmpty)
          const Text(
            'No supported objects identified.',
            style: TextStyle(color: AppColors.text),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: result.objects.map((object) {
              final percent = (object.confidence * 100).toStringAsFixed(0);

              final tentative = object.confidence < 0.5;
              final direction = object.box == null
                  ? ''
                  : object.box!.centerX < 1 / 3
                  ? ' · left'
                  : object.box!.centerX > 2 / 3
                  ? ' · right'
                  : ' · center';

              return Chip(
                label: Text(
                  tentative
                      ? 'Possible ${object.name} · $percent%$direction'
                      : '${object.name} · $percent%$direction',
                ),
                backgroundColor: tentative
                    ? const Color(0xFF78350F)
                    : AppColors.panelRaised,
                labelStyle: const TextStyle(color: Colors.white),
                side: BorderSide.none,
              );
            }).toList(),
          ),
      ],
    );
  }

  Widget _buildOCRPanel() {
    return Material(
      color: AppColors.panelRaised,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _ui.arabic ? 'قراءة اللافتات والنصوص' : 'Read signs and labels',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed: _assistantActive && _connectionReady && !_ocrPending
                  ? _readText
                  : null,
              icon: const Icon(Icons.document_scanner_outlined),
              label: Text(
                _ocrPending
                    ? (_ui.arabic ? 'عم اقرا…' : 'Reading text...')
                    : (_ui.arabic ? 'اقرا النص هلق' : 'Read text now'),
              ),
            ),
            if (_ocrText != null) ...[
              const SizedBox(height: 8),
              SelectableText(
                _ocrText!.isEmpty ? 'No readable text found.' : _ocrText!,
                style: const TextStyle(color: AppColors.text),
              ),
            ],
            if (_ocrError != null) ...[
              const SizedBox(height: 8),
              Text(_ocrError!, style: const TextStyle(color: AppColors.danger)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildVoicePanel() {
    final visibleTranscript = _liveTranscript.isNotEmpty
        ? _liveTranscript
        : _lastVoiceQuestion;
    final rightToLeft =
        VoiceLanguagePolicy.responseLanguage(
          preference: _speechLanguage,
          utterance: visibleTranscript ?? '',
          fallback: _lastInteractionLanguage,
        ) ==
        'ar';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.panelRaised,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _ui.arabic
                ? 'اسأل عن اللي قدامك'
                : 'Ask about what is in front of you',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(
              _voiceStatus,
              style: const TextStyle(color: AppColors.accent),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 56,
            child: ElevatedButton.icon(
              onPressed:
                  !_assistantActive || !_connectionReady || _voiceUnderstanding
                  ? null
                  : _voiceListening
                  ? _cancelVoiceInput
                  : _startVoiceInput,
              icon: Icon(_voiceListening ? Icons.mic_off : Icons.mic),
              label: Text(
                _voiceListening
                    ? (_ui.arabic ? 'وقّف الاستماع' : 'Cancel listening')
                    : _voiceSpeaking
                    ? (_ui.arabic ? 'قاطع واسأل' : 'Interrupt and ask')
                    : (_ui.arabic ? 'اسأل بصوتك' : 'Ask a spoken question'),
              ),
            ),
          ),
          if (visibleTranscript != null) ...[
            const SizedBox(height: 8),
            Directionality(
              textDirection: rightToLeft
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              child: Semantics(
                liveRegion: true,
                label: 'Recognized question: $visibleTranscript',
                child: Text(
                  'Heard: $visibleTranscript',
                  style: const TextStyle(color: AppColors.text),
                ),
              ),
            ),
          ],
          if (_lastVoiceAnswer != null) ...[
            const SizedBox(height: 4),
            Directionality(
              textDirection: rightToLeft
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              child: Semantics(
                liveRegion: true,
                label: 'Assistant answer: $_lastVoiceAnswer',
                child: Text(
                  'Answer: $_lastVoiceAnswer',
                  style: const TextStyle(color: AppColors.text),
                ),
              ),
            ),
          ],
          if (_lastAnswerSource != null) ...[
            const SizedBox(height: 4),
            Text(
              _lastAnswerSource!.startsWith('gemini:')
                  ? 'Evidence: on-demand cloud image analysis'
                  : _lastAnswerSource!.startsWith('memory:semantic')
                  ? 'Evidence: semantically matched past observation'
                  : _lastAnswerSource!.startsWith('memory:')
                  ? 'Evidence: text-matched past observation'
                  : 'Evidence: local camera object analysis',
              style: const TextStyle(color: AppColors.muted, fontSize: 11),
            ),
          ],
          if (_assistantNotice != null) ...[
            const SizedBox(height: 4),
            Text(
              _assistantNotice!,
              style: const TextStyle(color: AppColors.amber, fontSize: 11),
            ),
          ],
          if (_voiceError != null) ...[
            const SizedBox(height: 6),
            Text(_voiceError!, style: const TextStyle(color: AppColors.danger)),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _typedQuestionController,
            enabled:
                _assistantActive && _connectionReady && !_voiceUnderstanding,
            textDirection: rightToLeft ? TextDirection.rtl : TextDirection.ltr,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => unawaited(_submitTypedQuestion()),
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              labelText: _ui.arabic ? 'اكتب سؤالك' : 'Type a question',
              hintText: rightToLeft
                  ? 'مثال: ماذا ترى؟'
                  : 'Example: What can you see?',
              labelStyle: const TextStyle(color: AppColors.text),
              hintStyle: const TextStyle(color: AppColors.muted),
              suffixIcon: IconButton(
                tooltip: 'Send typed question',
                onPressed:
                    _assistantActive && _connectionReady && !_voiceUnderstanding
                    ? _submitTypedQuestion
                    : null,
                icon: const Icon(Icons.send),
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          if (_lastVoiceAnswer != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        _assistantActive &&
                            !_speechMuted &&
                            !_voiceUnderstanding
                        ? _repeatLastAnswer
                        : null,
                    icon: const Icon(Icons.replay),
                    label: const Text('Repeat answer'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _assistantActive ? _stopSpeech : null,
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('Stop speech'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLocationPanel() {
    final location = _currentLocation;

    return Material(
      color: AppColors.panelRaised,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Location',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Save location with memories',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: const Text(
                'Off by default. Requests one fresh location only when you explicitly save a memory; no background tracking.',
                style: TextStyle(color: AppColors.muted, fontSize: 15),
              ),
              value: _locationMemoryConsent,
              onChanged: _memoryEnabled && !_memoryBusy && !_locationLoading
                  ? (value) => unawaited(_setLocationMemoryConsent(value))
                  : null,
            ),
            if (location == null)
              const Text(
                'Location stays off until you request it.',
                style: TextStyle(color: AppColors.text),
              )
            else ...[
              SelectableText(
                'Latitude: ${location.latitude.toStringAsFixed(6)}\n'
                'Longitude: ${location.longitude.toStringAsFixed(6)}\n'
                'Estimated accuracy: ${location.accuracyMeters.toStringAsFixed(0)} m\n'
                'Acquired: ${location.recordedAt.toLocal()}',
                style: const TextStyle(color: AppColors.text),
              ),
              TextButton(
                onPressed: _clearLocation,
                child: const Text('Clear displayed location'),
              ),
            ],
            if (_locationError != null)
              Text(
                _locationError!,
                style: const TextStyle(color: AppColors.danger),
              ),
            OutlinedButton.icon(
              onPressed: _locationLoading ? null : _getLocation,
              icon: const Icon(Icons.my_location),
              label: Text(
                _locationLoading ? 'Getting location...' : 'Get My Location',
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: locationService.openLocationSettings,
                  child: const Text('Location settings'),
                ),
                TextButton(
                  onPressed: locationService.openAppSettings,
                  child: const Text('App permissions'),
                ),
              ],
            ),
            Text(
              _locationMemoryConsent
                  ? 'The displayed point is local. A new point is requested and sent only with an explicit memory save.'
                  : 'Get My Location only displays a point on this device; it is not uploaded or saved.',
              style: TextStyle(color: AppColors.muted, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMemoryPanel() {
    return Material(
      color: AppColors.panelRaised,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Memory & Storage',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _memoryStatus,
              style: const TextStyle(color: AppColors.text, fontSize: 15),
            ),
            if (_memoryConfiguration != null) ...[
              const SizedBox(height: 4),
              Text(
                'Backend storage: ${_memoryConfiguration!.storage} · '
                'semantic server: ${_memoryConfiguration!.semanticServerEnabled ? 'enabled' : 'disabled'}',
                style: const TextStyle(color: AppColors.muted, fontSize: 14),
              ),
            ],
            if (_lastSavedMemory != null) ...[
              const SizedBox(height: 8),
              Text(
                'Last saved: ${_lastSavedMemory!.summary}\n'
                '${_lastSavedMemory!.createdAt.toLocal()} · ${_lastSavedMemory!.source}',
                style: const TextStyle(color: AppColors.accent, fontSize: 14),
              ),
            ],
            if (_lastMemorySearch != null) ...[
              const SizedBox(height: 8),
              Text(
                _lastMemorySearch!.items.isEmpty
                    ? 'Last retrieval: no match (${_lastMemorySearch!.mode}).'
                    : 'Last retrieval (${_lastMemorySearch!.mode}): '
                          '${_lastMemorySearch!.items.first.summary}',
                style: const TextStyle(color: AppColors.accent, fontSize: 14),
              ),
            ],
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Save observation metadata',
                style: TextStyle(color: AppColors.text, fontSize: 16),
              ),
              subtitle: const Text(
                'Saved locally and applied on the next connection. Stores labels, text and timestamps with 30-day retention; raw camera images are not saved.',
                style: TextStyle(color: AppColors.muted, fontSize: 14),
              ),
              value: _memoryEnabled,
              onChanged: !_memoryBusy
                  ? (value) {
                      setState(() {
                        _memoryEnabled = value;
                        if (!value) {
                          _semanticMemoryConsent = false;
                          _protectedMediaConsent = false;
                          _locationMemoryConsent = false;
                        }
                      });
                      unawaited(_configureMemoryPreferences());
                    }
                  : null,
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Enable semantic memory',
                style: TextStyle(color: AppColors.text, fontSize: 16),
              ),
              subtitle: const Text(
                'Off by default and saved only after you choose it. Uses the configured local multilingual model when available. Gemini receives only derived text and queries when explicitly configured; camera images are never sent for embeddings.',
                style: TextStyle(color: AppColors.muted, fontSize: 14),
              ),
              value: _semanticMemoryConsent,
              onChanged: _memoryEnabled && !_memoryBusy
                  ? (value) {
                      setState(() => _semanticMemoryConsent = value);
                      unawaited(_configureMemoryPreferences());
                    }
                  : null,
            ),
            OutlinedButton.icon(
              onPressed: _assistantActive && _connectionReady && !_memoryBusy
                  ? _confirmAndClearMemories
                  : null,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Clear personal memories'),
            ),
            const Text(
              'Ask “What did I see earlier?” or “Where did I last see my backpack?” to search.',
              style: TextStyle(color: AppColors.muted, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSettingsCard({
    required String title,
    required List<Widget> children,
    String? description,
  }) {
    return Material(
      color: AppColors.panelRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Colors.white12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (description != null) ...[
              const SizedBox(height: 4),
              Text(description, style: const TextStyle(color: AppColors.muted)),
            ],
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _buildMemoryResultItem(VisualMemoryItem item) {
    final location = item.location;
    final locationText = location.isAvailable
        ? 'Saved location: ${location.latitude!.toStringAsFixed(5)}, '
              '${location.longitude!.toStringAsFixed(5)}'
              '${location.accuracyMeters == null ? '' : ' · ±${location.accuracyMeters!.toStringAsFixed(0)} m'}\n'
              'Acquired: ${location.acquiredAt!.toLocal()}'
        : location.status == 'deleted'
        ? 'Saved location deleted'
        : location.status == 'unavailable'
        ? 'Location was unavailable when saved'
        : 'No location requested';
    return Semantics(
      label:
          'Memory from ${item.createdAt.toLocal()}. ${item.summary}. $locationText',
      child: Card(
        color: AppColors.panel,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history, color: AppColors.accent),
                title: Text(
                  item.summary,
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  '${item.createdAt.toLocal()} · ${item.source}\n$locationText',
                  style: const TextStyle(color: AppColors.muted),
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (location.canDelete)
                    OutlinedButton.icon(
                      onPressed: _memoryBusy
                          ? null
                          : () =>
                                unawaited(_deleteSavedLocationFromScreen(item)),
                      icon: const Icon(Icons.location_off_outlined),
                      label: const Text('Delete saved location'),
                    ),
                  OutlinedButton.icon(
                    onPressed: _memoryBusy
                        ? null
                        : () => unawaited(_deleteMemoryFromScreen(item)),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete memory'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMemoryOverview() {
    final items = _lastMemorySearch?.items ?? const <VisualMemoryItem>[];
    return _buildSettingsCard(
      title: 'Saved observations',
      description: _memoryStatus,
      children: [
        if (_lastSavedMemory != null)
          Semantics(
            label:
                'Latest saved observation. ${_lastSavedMemory!.summary}. Saved ${_lastSavedMemory!.createdAt.toLocal()}.',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.bookmark_added,
                color: AppColors.accent,
              ),
              title: Text(
                _lastSavedMemory!.summary,
                style: const TextStyle(color: Colors.white),
              ),
              subtitle: Text(
                '${_lastSavedMemory!.createdAt.toLocal()} · ${_lastSavedMemory!.source}',
                style: const TextStyle(color: AppColors.muted),
              ),
            ),
          ),
        if (_lastSavedMemory == null && items.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Text(
              'No saved observation has been received in this session. Ask “What did I see earlier?” to search your persistent memories.',
              style: TextStyle(color: AppColors.text),
            ),
          ),
        for (final item in items) _buildMemoryResultItem(item),
        if (_lastMemorySearch != null)
          Text(
            'Last search used ${_lastMemorySearch!.mode} retrieval.',
            style: const TextStyle(color: AppColors.accent),
          ),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          onPressed: _assistantActive && _connectionReady && !_memoryBusy
              ? _rememberCurrentFromScreen
              : null,
          icon: const Icon(Icons.bookmark_add_outlined),
          label: Text(_memoryBusy ? 'Working...' : 'Remember current view'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _assistantActive && _connectionReady && !_memoryBusy
              ? _confirmAndClearMemories
              : null,
          icon: const Icon(Icons.delete_outline),
          label: const Text('Clear all personal memories'),
        ),
      ],
    );
  }

  Widget _buildVoiceLanguageSettings() {
    return _buildSettingsCard(
      title: 'Voice & Languages',
      description: 'Choose how questions are recognized and spoken answers are produced.',
      children: [
        DropdownButtonFormField<String>(
          initialValue: _speechLanguage,
          dropdownColor: AppColors.panelRaised,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            labelText: 'Conversation language',
            helperText: 'Automatic follows the latest question.',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: 'auto', child: Text('Automatic')),
            DropdownMenuItem(value: 'ar', child: Text('Arabic')),
            DropdownMenuItem(value: 'en', child: Text('English')),
          ],
          onChanged: (value) {
            if (value != null) {
              unawaited(_setSpeechLanguagePreference(value));
            }
          },
        ),
        AssistantVoiceSettings(
          arabic: _ui.arabic,
          naturalVoiceEnabled: _naturalVoiceEnabled,
          onNaturalVoiceChanged: (value) =>
              unawaited(_setNaturalVoiceEnabled(value)),
          onPlaySample: _playVoiceSample,
        ),
        OutlinedButton.icon(
          onPressed: _testSpeech,
          icon: const Icon(Icons.volume_up_outlined),
          label: const Text('Test phone speech'),
        ),
      ],
    );
  }

  Widget _buildPrivacySettings() {
    return _buildSettingsCard(
      title: 'Privacy',
      description: 'Protected image storage is explicit opt-in and never keeps an unprocessed source frame.',
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            _privacyStatus,
            style: const TextStyle(color: AppColors.accent),
          ),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Save privacy-protected snapshots',
            style: TextStyle(color: Colors.white),
          ),
          subtitle: const Text(
            'Your saved choice is verified against the server on connection. Faces and detected people are anonymized before storage; failure stores no image.',
            style: TextStyle(color: AppColors.muted),
          ),
          value: _protectedMediaConsent,
          onChanged: _memoryEnabled && !_memoryBusy
              ? (value) {
                  setState(() => _protectedMediaConsent = value);
                  unawaited(_configureMemoryPreferences());
                }
              : null,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Allow on-demand cloud image questions',
            style: TextStyle(color: Colors.white),
          ),
          subtitle: const Text(
            'Off by default and saved only after you choose it. Sends one current frame only after you ask and the provider is configured.',
            style: TextStyle(color: AppColors.muted),
          ),
          value: _cloudImageConsent,
          onChanged: (value) => unawaited(_setCloudImageConsent(value)),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Better speech recognition (ElevenLabs)',
            style: TextStyle(color: Colors.white),
          ),
          subtitle: const Text(
            'Off by default. Your spoken questions (Arabic and English) are sent to ElevenLabs to be written down: far fewer Arabic mistakes. Start/stop words stay on the phone. If it fails, the local Whisper is used.',
            style: TextStyle(color: AppColors.muted),
          ),
          value: _cloudArabicSpeech,
          onChanged: (value) {
            setState(() => _cloudArabicSpeech = value);
            OfflineSpeechRecognizer.cloudArabicSpeech = value;
            unawaited(_persistAssistantPreferences());
          },
        ),
      ],
    );
  }

  Widget _buildDashboardSharingSettings() {
    return _buildSettingsCard(
      title: 'Dashboard Sharing',
      description: 'Control whether your authenticated companion dashboard can request recent live frames.',
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Share live view with my dashboard',
            style: TextStyle(color: Colors.white),
          ),
          subtitle: const Text(
            'Off by default. Your choice is saved, but frames are available only while the assistant is connected and are never saved by the dashboard.',
            style: TextStyle(color: AppColors.muted),
          ),
          value: _dashboardLiveConsent,
          onChanged: !_dashboardLiveBusy
              ? (value) => unawaited(_configureDashboardLiveView(value))
              : null,
        ),
      ],
    );
  }

  Widget _buildAccessibilitySettings() {
    return _buildSettingsCard(
      title: 'Accessibility',
      description: 'Controls are labeled for screen readers and follow the system text scale.',
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Hands-free foreground listening',
            style: TextStyle(color: Colors.white),
          ),
          subtitle: const Text(
            'Listen for assistant commands and questions while MMDB Vision is open in the foreground.',
            style: TextStyle(color: AppColors.muted),
          ),
          value: _handsFreeEnabled,
          onChanged: (value) => unawaited(_setHandsFreeEnabled(value)),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Read recognized text aloud',
            style: TextStyle(color: Colors.white),
          ),
          value: _speakOCR,
          onChanged: (value) => setState(() => _speakOCR = value),
        ),
        TextField(
          controller: _caregiverPhoneController,
          keyboardType: TextInputType.phone,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            labelText: 'Caregiver phone for SOS',
            helperText: 'SOS opens a message to this number; you press Send.',
            labelStyle: TextStyle(color: AppColors.text),
            helperStyle: TextStyle(color: AppColors.muted),
          ),
          onChanged: (value) {
            _caregiverPhone = value.trim();
            unawaited(_persistAssistantPreferences());
          },
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Experimental: ask if I am OK after a possible fall',
            style: TextStyle(color: Colors.white),
          ),
          subtitle: const Text(
            'Uses the motion sensor while the app is open: a dropped phone, '
            'or the phone going down to the floor and staying there, asks '
            '"Are you okay?". If you do not answer within 30 seconds, your '
            'linked caregivers get an alert. Not medical-grade; it never '
            'calls emergency services by itself.',
            style: TextStyle(color: AppColors.muted),
          ),
          value: _fallCheckEnabled,
          onChanged: (value) {
            setState(() => _fallCheckEnabled = value);
            _applyFallCheck();
            unawaited(_persistAssistantPreferences());
          },
        ),
        _buildVoiceprintSettings(),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(
            _effectiveInterfaceLanguage == 'ar'
                ? 'نبّهني من العوائق قدامي'
                : 'Warn me about obstacles ahead',
            style: const TextStyle(color: Colors.white),
          ),
          subtitle: Text(
            _effectiveInterfaceLanguage == 'ar'
                ? 'كراسي، طاولات، أشخاص، أبواب وحيطان قدامك، مع المسافة التقريبية. المسافات تقديرية، ما تعتمد عليها للأمان.'
                : 'Chairs, tables, people, doors and walls ahead, with an '
                      'approximate distance. Distances are estimates; do not '
                      'rely on them for safety.',
            style: const TextStyle(color: AppColors.muted),
          ),
          value: _obstacleWarningsEnabled,
          onChanged: (value) {
            setState(() => _obstacleWarningsEnabled = value);
            alertCoordinator.distanceWarningsActive = value;
            unawaited(_persistAssistantPreferences());
          },
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Announce important signs',
            style: TextStyle(color: Colors.white),
          ),
          subtitle: const Text(
            'Exit, entrance, no entry, stop and caution signs written in '
            'Arabic or English. Not every sign can be read; do not rely on '
            'it for safety.',
            style: TextStyle(color: AppColors.muted),
          ),
          value: _signAnnouncementsEnabled,
          onChanged: (value) =>
              unawaited(_setSignAnnouncements(enabled: value)),
        ),
        if (_signAnnouncementsEnabled)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Repeat the same sign at most every',
              style: TextStyle(color: Colors.white),
            ),
            trailing: DropdownButton<int>(
              value: _signRepeatSeconds,
              dropdownColor: AppColors.panelRaised,
              style: const TextStyle(color: Colors.white),
              items: [
                for (final seconds in importantSignRepeatChoices)
                  DropdownMenuItem(
                    value: seconds,
                    child: Text(
                      seconds < 60 ? '$seconds s' : '${seconds ~/ 60} min',
                    ),
                  ),
              ],
              onChanged: (value) => value == null
                  ? null
                  : unawaited(_setSignAnnouncements(repeatSeconds: value)),
            ),
          ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Mute routine scene alerts',
            style: TextStyle(color: Colors.white),
          ),
          value: _alertsMuted,
          onChanged: (value) {
            setState(() => _alertsMuted = value);
            unawaited(alertCoordinator.setMuted(value || _speechMuted));
          },
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Mute all speech',
            style: TextStyle(color: Colors.white),
          ),
          subtitle: const Text(
            'Answers remain visible while audio is muted.',
            style: TextStyle(color: AppColors.muted),
          ),
          value: _speechMuted,
          onChanged: (value) => unawaited(_setSpeechMuted(value)),
        ),
      ],
    );
  }

  Widget _buildAdvancedDiagnostics() {
    final arabic = _ui.arabic;
    final wake = _offlineWakeReady
        ? (arabic
              ? 'الاستماع لعبارة البدء شغّال: الإنكليزي على التلفون، والعربي جمل قصيرة بتنبعت للتعرّف على الكلام.'
              : 'Start listening is on: English is recognised on the phone; short Arabic phrases are sent for speech recognition.')
        : (arabic
              ? 'الاستماع على التلفون مش متوفر؛ عم استعمل التعرّف على الكلام بس.'
              : 'On-phone listening is unavailable; using speech recognition only.');
    return Card(
      color: AppColors.panel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          collapsedIconColor: AppColors.text,
          iconColor: AppColors.text,
          title: Text(
            arabic ? 'معلومات تقنية' : 'Technical details',
            style: const TextStyle(color: AppColors.text, fontSize: 17),
          ),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(
              wake,
              style: const TextStyle(color: AppColors.text, fontSize: 15),
            ),
            const SizedBox(height: 12),
            _buildDetectionPanel(),
          ],
        ),
      ),
    );
  }

  Widget _buildMemoriesDestination() {
    return SafeArea(
      child: CustomScrollView(
        key: const Key('memories-destination'),
        slivers: [
          SliverAppBar(
            pinned: true,
            automaticallyImplyLeading: false,
            backgroundColor: AppColors.panel,
            foregroundColor: Colors.white,
            title: Text(_ui.memoriesTab),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 104),
            sliver: SliverList.list(
              children: [
                MemoryGalleryView(
                  service: memoryGalleryService,
                  arabic: _effectiveInterfaceLanguage == 'ar',
                  onSpeakDescription: _speechMuted
                      ? null
                      : (description) => _speakText(
                          description,
                          language: _effectiveInterfaceLanguage,
                        ),
                ),
                const SizedBox(height: 12),
                _buildMemoryOverview(),
                const SizedBox(height: 12),
                _buildSettingsCard(
                  title: 'Voice access',
                  description: 'From Assistant, say “What did I see earlier?” or “Where did I last see my backpack?” Search results from this session appear above.',
                  children: const [],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsDestination() {
    return SafeArea(
      child: CustomScrollView(
        key: const Key('settings-destination'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverAppBar(
            pinned: true,
            automaticallyImplyLeading: false,
            backgroundColor: AppColors.panel,
            foregroundColor: Colors.white,
            title: Text(_ui.settingsTab),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 104),
            sliver: SliverList.list(
              children: [
                if (_assistantNotice != null) ...[
                  Semantics(
                    liveRegion: true,
                    child: Material(
                      color: AppColors.panelRaised,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _assistantNotice!,
                          style: const TextStyle(color: AppColors.text),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_caregiverLive.enabled)
                  _buildCaregiversButton()
                else
                  _buildSignInToLinkButton(),
                const SizedBox(height: 12),
                _buildVoiceLanguageSettings(),
                const SizedBox(height: 12),
                _buildMemoryPanel(),
                const SizedBox(height: 12),
                _buildPrivacySettings(),
                const SizedBox(height: 12),
                _buildLocationPanel(),
                const SizedBox(height: 12),
                _buildDashboardSharingSettings(),
                const SizedBox(height: 12),
                _buildAccessibilitySettings(),
                const SizedBox(height: 12),
                _buildAdvancedDiagnostics(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssistantControls() {
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.panelRaised,
              borderRadius: BorderRadius.circular(16),
            ),
            child: _buildDetectionPanel(),
          ),
          const SizedBox(height: 10),
          _buildVoicePanel(),
          const SizedBox(height: 10),
          _buildOCRPanel(),
        ],
      ),
    );
  }

  Widget _buildSosButton() {
    final arabic = _effectiveInterfaceLanguage == 'ar';
    return SizedBox(
      width: double.infinity,
      height: 64,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.dangerStrong,
          foregroundColor: Colors.white,
          textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        onPressed: () => unawaited(_openSos(_effectiveInterfaceLanguage)),
        icon: const Icon(Icons.sos),
        label: Text(arabic ? 'طوارئ' : 'SOS'),
      ),
    );
  }

  /// Manual SOS: a spoken 5-second countdown that can be cancelled, then
  /// the SMS composer to the caregiver with an approximate map link. Calls
  /// only open the dialer; nothing is dialled or sent automatically.
  void _applyFallCheck() {
    // Only while the assistant (and its camera) is running.
    voiceTrace(
      'fall check ${_fallCheckEnabled && _assistantActive ? 'on' : 'off'} '
      '(setting=$_fallCheckEnabled assistant=$_assistantActive)',
    );
    if (_fallCheckEnabled && _assistantActive) {
      _fallMonitor.start((kind) {
        voiceTrace('fall detected kind=$kind');
        unawaited(_onSuspectedFall());
      });
    } else {
      _fallMonitor.stop();
    }
  }

  /// A possible fall: ask first. Only a request for help, or no answer at
  /// all within 30 s, alerts caregivers. Emergency services are never called
  /// automatically.
  /// [simulated] is the development-only test: same prompt and speech, but
  /// nobody is alerted and the dialer never opens.
  Future<void> _onSuspectedFall({bool simulated = false}) async {
    if (!mounted || _fallPromptOpen || _sosOpen || _inCaregiverCall) return;
    _fallPromptOpen = true;
    _handsFreeTimer?.cancel();
    // Drop the question or answer in progress: until this is answered the
    // assistant only asks and listens for the answer.
    ++_voiceTurnId;
    final language = _effectiveInterfaceLanguage;
    final arabic = language == 'ar';
    voiceTrace('fall suspected${simulated ? ' (simulation)' : ''}');
    try {
      await speechService.stopSpeaking();
      await speechService.stopListening();
      await keywordActivationService.stop();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _voiceState = VoiceInteractionState.idle;
        _liveTranscript = '';
      });
    }
    final name = (AccountService.instance.account?.displayName ?? '')
        .trim()
        .split(RegExp(r'\s+'))
        .first;
    await _cuePlayer.play(AssistantCueKind.stopped);
    final prompt = _sayNow(
      (simulated ? (arabic ? 'تجربة. ' : 'Test. ') : '') +
          (arabic
              ? '${name.isEmpty ? '' : '$name، '}إنت منيح؟ حسّيت إنك يمكن وقعت. قول أنا منيح، أو قول ساعدوني.'
              : '${name.isEmpty ? '' : '$name, '}are you okay? It looks like you may have fallen. Say I am okay, or say help.'),
      language,
    );
    if (!mounted) {
      _fallPromptOpen = false;
      return;
    }
    var remaining = 30;
    Timer? countdown;
    BuildContext? fallDialogContext;
    var fallClosed = false;

    // The person cannot see the buttons: listen for the answer too, the way
    // the wake word is heard. The on-phone keyword model hears "I am okay",
    // "I'm fine", "help (me)" at once; any other short answer (Arabic
    // "أنا منيح", "ساعدوني") is transcribed and matched.
    Future<void> listenForAnswer() async {
      await prompt;
      final answered = Completer<String>();
      void answer(String choice, String how) {
        voiceTrace('fall voice $how choice=$choice');
        if (answered.isCompleted || fallClosed) return;
        answered.complete(choice);
      }

      final deadline = DateTime.now().add(const Duration(seconds: 28));
      var asked = 1;
      while (!fallClosed && mounted && DateTime.now().isBefore(deadline)) {
        try {
          await keywordActivationService.start(
            extra: fallAnswerPhrases,
            onKeyword: (keyword) {
              if (keyword == 'ok' || keyword == 'help') {
                answer(keyword, 'keyword');
              }
            },
            onUtterance: (wav) async {
              String? heard;
              try {
                heard = await speechService.transcribePromptAnswer(
                  wav,
                  language: language,
                );
              } catch (_) {
                // Server unreachable for a moment: keep listening.
                return;
              }
              final choice = fallVoiceChoice(heard ?? '');
              voiceTrace(
                'fall voice heard="${heard ?? ''}" choice=${choice ?? '-'}',
              );
              if (choice != null) answer(choice, 'transcribed');
            },
          );
        } catch (_) {
          // No microphone: the countdown still alerts caregivers.
          return;
        }
        final choice = await answered.future
            .timeout(const Duration(seconds: 10), onTimeout: () => '')
            .whenComplete(() => keywordActivationService.stop());
        if (fallClosed || !mounted) return;
        final dialog = fallDialogContext;
        if (choice.isNotEmpty && dialog != null && dialog.mounted) {
          fallClosed = true;
          Navigator.of(dialog).pop(choice);
          return;
        }
        // No clear answer yet: ask again, by name.
        if (asked++ < 3 && DateTime.now().isBefore(deadline)) {
          await _sayNow(
            arabic
                ? '${name.isEmpty ? '' : '$name، '}إنت منيح؟ قول أنا منيح أو ساعدوني.'
                : '${name.isEmpty ? '' : '$name, '}are you okay? Say I am okay, or help.',
            language,
          );
        }
      }
    }

    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          if (fallDialogContext == null) {
            fallDialogContext = dialogContext;
            unawaited(listenForAnswer());
          }
          countdown ??= Timer.periodic(const Duration(seconds: 1), (timer) {
            remaining--;
            if (remaining <= 0) {
              timer.cancel();
              Navigator.of(dialogContext).pop('timeout');
            } else {
              setDialogState(() {});
            }
          });
          return PopScope(
            canPop: false,
            child: AlertDialog(
              backgroundColor: AppColors.panelRaised,
              title: Semantics(
                liveRegion: true,
                child: Text(
                  '${simulated ? (arabic ? 'تجربة: ' : 'Test: ') : ''}'
                  '${arabic ? 'إنت منيح؟' : 'Are you okay?'} ($remaining)',
                  style: const TextStyle(color: Colors.white, fontSize: 26),
                ),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _sosAction(
                    arabic ? 'أنا منيح' : 'I am okay',
                    Icons.check,
                    () {
                      Navigator.of(dialogContext).pop('ok');
                    },
                  ),
                  _sosAction(
                    arabic ? 'بدي مساعدة' : 'I need help',
                    Icons.sos,
                    () {
                      Navigator.of(dialogContext).pop('help');
                    },
                  ),
                  _sosAction(
                    arabic ? 'الصليب الأحمر ١٤٠' : 'Red Cross 140',
                    Icons.local_hospital,
                    () {
                      Navigator.of(dialogContext).pop('dial');
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    countdown?.cancel();
    fallClosed = true;
    try {
      await keywordActivationService.stop();
      await speechService.stopListening();
    } catch (_) {}
    _fallPromptOpen = false;
    voiceTrace('fall prompt answered=${choice ?? 'none'}');
    switch (fallFollowUp(
      choice,
      simulated: simulated,
      hasAccount: _caregiverLive.enabled,
    )) {
      case FallFollowUp.alertCaregivers:
        final location = await _sosLocation();
        await _raiseAccountSos(language, location, kind: 'fall');
      case FallFollowUp.openSos:
        await _sayNow(
          arabic
              ? 'ما في حساب مربوط بمسؤول. افتح الطوارئ لتتصل.'
              : 'No caregiver account is linked. Open SOS to call someone.',
          language,
        );
        unawaited(_openSos(language));
      case FallFollowUp.openDialer:
        unawaited(_emergencyService.openDialer(lebaneseRedCrossNumber));
      case FallFollowUp.simulateOnly:
        await _describeSimulatedFallFollowUp(choice!, language);
      case FallFollowUp.none:
        if (choice == 'timeout' && !simulated) {
          await _sayNow(
            arabic
                ? 'ما في حساب مربوط بمسؤول. إذا بدك مساعدة اضغط طوارئ.'
                : 'No caregiver account is linked. Press SOS if you need help.',
            language,
          );
        } else {
          await _sayNow(arabic ? 'تمام.' : 'Okay.', language);
        }
    }
    _scheduleHandsFreeListening(const Duration(seconds: 2));
  }

  /// Development-only: says what a real fall prompt would have done. Sends
  /// nothing to the server, alerts nobody and never opens the dialer.
  Future<void> _describeSimulatedFallFollowUp(
    String choice,
    String language,
  ) async {
    final arabic = language == 'ar';
    if (choice == 'dial') {
      await _sayNow(
        arabic
            ? 'تجربة: كان رح ينفتح الطلب على ١٤٠، وإنت بتضغط اتصال. ما تم الاتصال.'
            : 'Test: the dialer would open with 140 and you would press Call. Nothing was dialled.',
        language,
      );
      return;
    }
    var caregivers = 0;
    if (_caregiverLive.enabled) {
      try {
        caregivers = (await AccountService.instance.links())
            .where(
              (link) => link.status == 'active' && link.permissions.sosAlerts,
            )
            .length;
      } catch (_) {}
    }
    final location = await _sosLocation();
    await _sayNow(
      arabic
          ? 'تجربة: كان رح يوصل تنبيه وقوع لـ $caregivers من المرافقين${location == null ? '، بلا موقع' : '، مع موقعك'}. ما انبعت شي.'
          : 'Test: a fall alert would go to $caregivers caregiver${caregivers == 1 ? '' : 's'}${location == null ? ', without a location' : ', with your location'}. Nothing was sent.',
      language,
    );
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted || caregivers == 0) return;
    await _sayNow(
      arabic ? 'تجربة: لما المرافق يضغط عم تابع، بتسمع إنه شاف التنبيه.' : 'Test: when a caregiver presses I am responding, you would hear that they saw the alert.',
      language,
    );
  }

  /// Precise position for an SOS the user asked for (not rounded).
  Future<({double latitude, double longitude})?> _sosLocation() async {
    try {
      final location = await locationService.getCurrentLocation().timeout(
        const Duration(seconds: 8),
      );
      return (latitude: location.latitude, longitude: location.longitude);
    } catch (_) {
      return null;
    }
  }

  Future<void> _sayNow(String message, String language) async {
    try {
      await speechService.speak(message, language: language, cacheable: true);
    } catch (_) {}
  }

  Future<void> _raiseAccountSos(
    String language,
    ({double latitude, double longitude})? location, {
    String kind = 'manual',
  }) async {
    final arabic = language.startsWith('ar');
    try {
      final result = await AccountService.instance.raiseSos(
        kind: kind,
        latitude: location?.latitude,
        longitude: location?.longitude,
      );
      voiceTrace('sos backend alert caregivers=${result.caregiversNotified}');
      final count = result.caregiversNotified;
      await _sayNow(
        count > 0
            ? (arabic
                  ? 'وصل التنبيه لـ $count من المسؤولين عنك${location == null ? '، بلا موقع' : ' مع موقعك'}.'
                  : 'Alert sent to $count caregiver${count == 1 ? '' : 's'}${location == null ? ', without location' : ' with your location'}.')
            : (arabic
                  ? 'انبعت التنبيه، بس ما في مسؤول مربوط بحسابك.'
                  : 'Alert recorded, but no caregiver is linked to your account.'),
        language,
      );
      if (count > 0) {
        unawaited(_watchSosAcknowledgement(result.id, language));
      }
    } catch (_) {
      voiceTrace('sos backend alert failed');
      await _sayNow(
        arabic
            ? 'ما قدرت أبعت التنبيه عالإنترنت. جرّب الاتصال.'
            : 'I could not send the alert online. Try calling.',
        language,
      );
    }
  }

  Future<void> _watchSosAcknowledgement(String alertId, String language) async {
    final arabic = language.startsWith('ar');
    for (var attempt = 0; attempt < 60 && mounted; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 10));
      try {
        final alert = await AccountService.instance.sosAlert(alertId);
        final status = alert?['status'];
        if (status == 'acknowledged') {
          final name = '${alert?['acknowledgedByName'] ?? ''}'.trim();
          await _sayNow(
            arabic
                ? '${name.isEmpty ? 'المسؤول عنك' : name} شاف التنبيه وعم يتابع.'
                : '${name.isEmpty ? 'Your caregiver' : name} saw the alert and is responding.',
            language,
          );
          return;
        }
        if (status != 'open') return;
      } catch (_) {}
    }
  }

  /// One listening turn for an invitation code (letters are dictated in
  /// English). Returns null on silence or error.
  Future<String?> _listenForInvitationCode() async {
    _handsFreeTimer?.cancel();
    final heard = Completer<String?>();
    try {
      await speechService.listen(
        language: 'en',
        phoneOnly: true,
        onQuestion: (text) {
          if (!heard.isCompleted) heard.complete(text);
        },
        onError: (_) {
          if (!heard.isCompleted) heard.complete(null);
        },
      );
      return await heard.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () => null,
      );
    } catch (_) {
      return null;
    } finally {
      try {
        await speechService.stopListening();
      } catch (_) {}
    }
  }

  /// Developer session: caregivers link to a real account, so this button
  /// explains that and opens the sign-in screen.
  Widget _buildSignInToLinkButton({BuildContext? sheetContext}) {
    final arabic = _effectiveInterfaceLanguage == 'ar';
    final caregiverAccount =
        AccountService.instance.mode == AuthMode.account &&
        !(AccountService.instance.account?.isUser ?? false);
    return SizedBox(
      width: double.infinity,
      height: 60,
      child: FilledButton.icon(
        icon: const Icon(Icons.group_add),
        label: Text(
          arabic ? 'ربط مرافق' : 'Link a caregiver',
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
        ),
        onPressed: () async {
          final go = await showDialog<bool>(
            context: sheetContext ?? context,
            builder: (dialogContext) => AlertDialog(
              title: Text(
                caregiverAccount
                    ? (arabic
                          ? 'هيدا حساب مرافق'
                          : 'This is a caregiver account')
                    : (arabic ? 'لازم تفوت على حسابك' : 'Sign in first'),
              ),
              content: Text(
                caregiverAccount
                    ? (arabic
                          ? 'التلفون مفتوح بحساب مرافق. المرافق بيستعمل اللوحة عالكمبيوتر. على هالتلفون فوت أو اعمل حساب الشخص اللي بيستعمل المساعد (نوع "مستخدم").'
                          : 'This phone is signed in with a caregiver account. Caregivers use the dashboard on the computer. On this phone, sign in or create the account of the person who uses the assistant (type "user").')
                    : (arabic
                          ? 'المرافق بينربط بحسابك. رح تطلع من جلسة المطوّر وتفتح صفحة الدخول. فيك ترجع لجلسة المطوّر من نفس الصفحة.'
                          : 'Caregivers link to your account. This leaves the developer session and opens the sign-in screen. You can go back to the developer session from that screen.'),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: Text(arabic ? 'لا' : 'Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: Text(arabic ? 'افتح الدخول' : 'Open sign-in'),
                ),
              ],
            ),
          );
          if (go != true || !mounted) return;
          if (sheetContext != null && sheetContext.mounted) {
            Navigator.of(sheetContext).pop();
          }
          if (_assistantActive) {
            await _stopAssistant();
          }
          AccountService.instance.openLinkAfterSignIn = true;
          if (caregiverAccount) {
            await AccountService.instance.signOut();
          } else {
            await AccountService.instance.leaveDevelopmentSession();
          }
        },
      ),
    );
  }

  void _openLinkCaregiver() {
    final arabic = _effectiveInterfaceLanguage == 'ar';
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LinkCaregiverScreen(
            arabic: arabic,
            speak: (message) => _sayNow(message, arabic ? 'ar' : 'en'),
            onLinksChanged: _caregiverLive.linksChanged,
            listenForCode: _listenForInvitationCode,
          ),
        ),
      ),
    );
  }

  Widget _buildCaregiversButton() {
    final arabic = _effectiveInterfaceLanguage == 'ar';
    final style = OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    );
    Future<String?> Function() listen = _listenForInvitationCode;
    Future<void> speak(String message) =>
        _sayNow(message, arabic ? 'ar' : 'en');
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          height: 56,
          child: FilledButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => LinkCaregiverScreen(
                  arabic: arabic,
                  speak: speak,
                  onLinksChanged: _caregiverLive.linksChanged,
                  listenForCode: listen,
                ),
              ),
            ),
            icon: const Icon(Icons.family_restroom),
            label: Text(
              arabic ? 'ربط مرافق' : 'Link a caregiver',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 56,
          child: OutlinedButton.icon(
            style: style,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CaregiversScreen(
                  arabic: arabic,
                  speak: speak,
                  onLinksChanged: _caregiverLive.linksChanged,
                  listenForCode: listen,
                ),
              ),
            ),
            icon: const Icon(Icons.account_circle),
            label: Text(arabic ? 'الحساب' : 'Account'),
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------ caregiver calls

  /// A caregiver asked to talk. Nothing is connected until the user presses
  /// Accept; the microphone is handed over from the assistant and back.
  /// A caregiver allowed to view the camera asks to watch: the person hears
  /// who is watching and the share starts. Viewing never turns the camera
  /// on: when the assistant is off the request is declined and the
  /// dashboard says the camera is off. A red bar with Stop stays on screen.
  Future<void> _onCameraRequest(CameraRequest request) async {
    if (!mounted || _cameraRequestOpen || _fallPromptOpen) return;
    if (!_assistantActive) {
      voiceTrace('camera share requested while camera off (declined)');
      unawaited(
        AccountService.instance
            .answerCameraRequest(request.caregiverId, false)
            .catchError((_) {}),
      );
      return;
    }
    _cameraRequestOpen = true;
    final language = _effectiveInterfaceLanguage;
    final arabic = language == 'ar';
    final name = request.caregiverName.trim().isEmpty
        ? (arabic ? 'المرافق' : 'Your caregiver')
        : request.caregiverName.trim();
    voiceTrace('camera share requested (asking)');
    final accepted = await _askCameraConsent(name, language);
    voiceTrace('camera share answered=${accepted ? 'yes' : 'no'}');
    try {
      await AccountService.instance.answerCameraRequest(
        request.caregiverId,
        accepted,
      );
    } catch (_) {
      _cameraRequestOpen = false;
      _scheduleHandsFreeListening(const Duration(seconds: 1));
      return;
    }
    if (accepted) {
      await _cuePlayer.play(AssistantCueKind.started);
      await _sayNow(
        arabic
            ? '$name عم يشوف الكاميرا هلق. قول وقّف المشاركة أو اضغط الزر الأحمر لتوقّفها.'
            : '$name can see your camera now. Press the red Stop sharing button to end it.',
        language,
      );
      unawaited(_caregiverLive.refreshNow());
    } else {
      await _sayNow(
        arabic
            ? 'تمام، ما شاركت الكاميرا مع $name.'
            : 'Okay, your camera was not shared with $name.',
        language,
      );
    }
    _cameraRequestOpen = false;
    _scheduleHandsFreeListening(const Duration(seconds: 1));
  }

  /// Asks out loud and on screen whether [name] may see the camera. The
  /// answer is heard like the wake word ("yes", "I accept", "no", "not now")
  /// or, for Arabic and other words, transcribed. No answer in 30 s is no.
  Future<bool> _askCameraConsent(String name, String language) async {
    final arabic = language == 'ar';
    _consentPromptOpen = true;
    _handsFreeTimer?.cancel();
    ++_voiceTurnId;
    try {
      await speechService.stopSpeaking();
      await speechService.stopListening();
      await keywordActivationService.stop();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _voiceState = VoiceInteractionState.idle;
        _liveTranscript = '';
      });
    }
    final question = arabic
        ? '$name بدو يشوف الكاميرا. بتقبل؟ قول إيه أو لأ.'
        : '$name wants to see your camera. Do you accept? Say yes, or say no.';
    BuildContext? dialogContext;
    var closed = false;
    final answered = Completer<bool>();
    void answer(bool yes, String how) {
      voiceTrace('camera consent $how ${yes ? 'yes' : 'no'}');
      if (answered.isCompleted) return;
      answered.complete(yes);
      final open = dialogContext;
      if (!closed && open != null && open.mounted) {
        closed = true;
        Navigator.of(open).pop();
      }
    }

    Future<void> listen() async {
      await _cuePlayer.play(AssistantCueKind.started);
      await _sayNow(question, language);
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      var asked = 1;
      while (!answered.isCompleted &&
          mounted &&
          DateTime.now().isBefore(deadline)) {
        final heard = Completer<String?>();
        try {
          await keywordActivationService.start(
            extra: consentAnswerPhrases,
            onKeyword: (keyword) {
              if (!heard.isCompleted) heard.complete(keyword);
            },
            onUtterance: (wav) async {
              String? text;
              try {
                text = await speechService.transcribePromptAnswer(
                  wav,
                  language: language,
                );
              } catch (_) {
                // Server unreachable for a moment: keep listening.
                return;
              }
              final choice = consentVoiceChoice(text ?? '');
              voiceTrace(
                'camera consent heard="${text ?? ''}" choice=${choice ?? '-'}',
              );
              if (choice != null && !heard.isCompleted) heard.complete(choice);
            },
          );
        } catch (_) {
          break; // no microphone: the buttons and the timeout still work
        }
        final choice = await heard.future
            .timeout(const Duration(seconds: 9), onTimeout: () => null)
            .whenComplete(() => keywordActivationService.stop());
        if (answered.isCompleted) return;
        if (choice == 'yes' || choice == 'no') {
          answer(choice == 'yes', 'voice');
          return;
        }
        if (asked++ < 3 && DateTime.now().isBefore(deadline)) {
          await _sayNow(
            arabic
                ? '$name بدو يشوف الكاميرا. قول إيه أو لأ.'
                : '$name wants to see your camera. Say yes, or no.',
            language,
          );
        }
      }
      answer(false, 'timeout');
    }

    if (mounted) {
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (context) {
            dialogContext = context;
            return PopScope(
              canPop: false,
              child: AlertDialog(
                backgroundColor: AppColors.panelRaised,
                title: Semantics(
                  liveRegion: true,
                  child: Text(
                    arabic
                        ? '$name بدو يشوف الكاميرا'
                        : '$name wants to see your camera',
                    style: const TextStyle(color: Colors.white, fontSize: 24),
                  ),
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _sosAction(
                      arabic ? 'إيه، بقبل' : 'Yes, I accept',
                      Icons.videocam,
                      () => answer(true, 'button'),
                    ),
                    _sosAction(
                      arabic ? 'لأ، مش هلق' : 'No, not now',
                      Icons.videocam_off,
                      () => answer(false, 'button'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    }
    unawaited(listen());
    final accepted = await answered.future;
    try {
      await keywordActivationService.stop();
    } catch (_) {}
    _consentPromptOpen = false;
    return accepted;
  }

  void _onCameraSharingChanged(List<String> names) {
    if (!mounted) return;
    final before = _cameraViewers;
    setState(() => _cameraViewers = names);
    final language = _effectiveInterfaceLanguage;
    final arabic = language == 'ar';
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentMaterialBanner();
    if (names.isNotEmpty) {
      final who = names.join(arabic ? ' و' : ' and ');
      voiceTrace('camera shared viewers=${names.length}');
      messenger.showMaterialBanner(
        MaterialBanner(
          backgroundColor: const Color(0xFF7A1F1F),
          leading: const Icon(Icons.videocam, color: Colors.white),
          content: Semantics(
            liveRegion: true,
            child: Text(
              arabic ? 'الكاميرا مشتركة مع $who' : 'Camera shared with $who',
              style: const TextStyle(color: Colors.white, fontSize: 19),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => unawaited(_stopCameraSharing()),
              child: Text(
                arabic ? 'وقّف المشاركة' : 'Stop sharing',
                style: const TextStyle(color: Colors.white, fontSize: 18),
              ),
            ),
          ],
        ),
      );
    } else if (before.isNotEmpty) {
      unawaited(
        _sayNow(
          arabic ? 'وقفت مشاركة الكاميرا.' : 'Camera sharing stopped.',
          language,
        ),
      );
    }
  }

  Future<void> _stopCameraSharing() async {
    try {
      await AccountService.instance.stopCameraSharing();
    } catch (_) {}
    unawaited(_caregiverLive.refreshNow());
    _onCameraSharingChanged(const []);
  }

  /// A linked caregiver with the calls permission calls: the person hears
  /// who it is and the call connects by itself (the owner's choice: a blind
  /// user should not have to find an Accept button). "End call" is a large
  /// button and the call can be ended by the caregiver too. Calls only come
  /// from caregivers the person allowed to call.
  Future<void> _onIncomingCall(IncomingCall call) async {
    if (!mounted || _incomingCallOpen || _inCaregiverCall) return;
    _incomingCallOpen = true;
    _handsFreeTimer?.cancel();
    final language = _effectiveInterfaceLanguage;
    final arabic = language == 'ar';
    final name = call.caregiverName.trim().isEmpty
        ? (arabic ? 'المرافق' : 'Your caregiver')
        : call.caregiverName.trim();
    voiceTrace('caregiver call ringing (auto-connect)');
    try {
      await speechService.stopSpeaking();
      await speechService.stopListening();
    } catch (_) {}
    await _cuePlayer.play(AssistantCueKind.started);
    await _sayNow(
      arabic ? '$name عم يحكيك هلق.' : '$name is talking to you now.',
      language,
    );
    _incomingCallOpen = false;
    if (!mounted) return;
    await _runCaregiverCall(CaregiverCallSession(call), language);
  }

  Future<void> _runCaregiverCall(
    CaregiverCallSession session,
    String language,
  ) async {
    final arabic = language == 'ar';
    // While a caregiver watches the camera, the camera keeps running during
    // the call (they see and talk); only listening and speech pause.
    final keepCamera = _assistantActive && _cameraViewers.isNotEmpty;
    final resumeAssistant = _assistantActive && !keepCamera;
    _inCaregiverCall = true;
    _caregiverCall = session;
    if (_assistantActive && !keepCamera) {
      await _stopAssistant(
        finalStatus: arabic ? 'مكالمة مع المسؤول' : 'Caregiver call',
      );
    }
    try {
      await runBestEffortCleanup([
        () => keywordActivationService.stop(),
        () => speechService.stopListening(),
        () => speechService.stopSpeaking(),
      ]);
    } catch (_) {}
    final ended = Completer<String>();
    session.onEnded = (reason) {
      if (!ended.isCompleted) ended.complete(reason);
    };
    BuildContext? overlayContext;
    try {
      await session.accept();
      voiceTrace('caregiver call connected');
      if (mounted) {
        unawaited(
          showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (dialogContext) {
              overlayContext = dialogContext;
              return PopScope(
                canPop: false,
                child: AlertDialog(
                  backgroundColor: const Color(0xFF0F3D2E),
                  title: Semantics(
                    liveRegion: true,
                    child: Text(
                      arabic ? 'المكالمة شغّالة' : 'Call in progress',
                      style: const TextStyle(color: Colors.white, fontSize: 26),
                    ),
                  ),
                  content: SizedBox(
                    height: 90,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.dangerStrong,
                        textStyle: const TextStyle(fontSize: 24),
                      ),
                      onPressed: () => unawaited(session.end()),
                      icon: const Icon(Icons.call_end, size: 36),
                      label: Text(arabic ? 'سكّر المكالمة' : 'End call'),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      }
      final reason = await ended.future;
      voiceTrace('caregiver call ended reason=$reason');
    } catch (_) {
      voiceTrace('caregiver call failed');
      await session.end(reason: 'failed');
    } finally {
      final dialog = overlayContext;
      if (dialog != null && dialog.mounted) Navigator.of(dialog).pop();
      _caregiverCall = null;
      _inCaregiverCall = false;
    }
    if (!mounted) return;
    await _sayNow(arabic ? 'انتهت المكالمة.' : 'Call ended.', language);
    if (resumeAssistant) {
      await _startAssistant();
    } else {
      _scheduleHandsFreeListening(const Duration(milliseconds: 800));
    }
  }

  Future<void> _openSos(String language) async {
    if (!mounted || _sosOpen) return;
    _sosOpen = true;
    final arabic = language.startsWith('ar');
    final caregiver = EmergencyService.normalizePhone(_caregiverPhone);
    final accountAlerts = _caregiverLive.enabled;
    final canAlert = caregiver != null || accountAlerts;
    try {
      await speechService.stopSpeaking();
    } catch (_) {}
    _handsFreeTimer?.cancel();
    voiceTrace('sos opened caregiverSet=${caregiver != null}');
    unawaited(
      speechService
          .speak(
            !canAlert
                ? (arabic
                      ? 'طوارئ. ما في رقم للشخص المسؤول عنك. فيك تتصل بالصليب الأحمر على ١٤٠ من الزر.'
                      : 'Emergency. No caregiver number is set. You can call the Red Cross on 140 with the button.')
                : caregiver == null
                ? (arabic
                      ? 'طوارئ. بعد خمس ثواني ببعت تنبيه للمسؤولين عنك مع موقعك. اضغط إلغاء لتوقف.'
                      : 'Emergency. In five seconds I will alert your caregivers with your location. Press Cancel to stop.')
                : (arabic
                      ? 'طوارئ. بعد خمس ثواني بفتحلك رسالة للشخص المسؤول عنك مع موقعك. اضغط إلغاء لتوقف.'
                      : 'Emergency. In five seconds I will open a message to your caregiver with your location. Press Cancel to stop.'),
            language: language,
          )
          .catchError((_) {}),
    );
    Future<void> sendToCaregiver() async {
      if (!canAlert) return;
      final location = await _sosLocation();
      if (accountAlerts) {
        unawaited(_raiseAccountSos(language, location));
      }
      if (caregiver == null) return;
      final message = EmergencyService.sosMessage(
        language: language,
        latitude: location?.latitude,
        longitude: location?.longitude,
      );
      final opened = await _emergencyService.composeSms(caregiver, message);
      voiceTrace('sos message composer opened=$opened');
    }

    var remaining = canAlert ? 5 : 0;
    Timer? countdown;
    if (!mounted) {
      _sosOpen = false;
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          countdown ??= !canAlert
              ? null
              : Timer.periodic(const Duration(seconds: 1), (timer) {
                  remaining--;
                  if (remaining <= 0) {
                    timer.cancel();
                    Navigator.of(dialogContext).pop();
                    unawaited(sendToCaregiver());
                  } else {
                    setDialogState(() {});
                  }
                });
          return AlertDialog(
            backgroundColor: AppColors.panelRaised,
            title: Semantics(
              liveRegion: true,
              child: Text(
                !canAlert
                    ? (arabic ? 'طوارئ' : 'Emergency')
                    : (arabic
                          ? 'إرسال تنبيه خلال $remaining'
                          : 'Alerting caregiver in $remaining'),
                style: const TextStyle(color: Colors.white, fontSize: 24),
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (canAlert)
                  _sosAction(arabic ? 'أرسل الآن' : 'Alert now', Icons.sms, () {
                    countdown?.cancel();
                    Navigator.of(dialogContext).pop();
                    unawaited(sendToCaregiver());
                  }),
                if (caregiver != null)
                  _sosAction(
                    arabic ? 'اتصل بالمسؤول عني' : 'Call caregiver',
                    Icons.call,
                    () {
                      countdown?.cancel();
                      Navigator.of(dialogContext).pop();
                      unawaited(_emergencyService.openDialer(caregiver));
                    },
                  ),
                _sosAction(
                  arabic ? 'الصليب الأحمر ١٤٠' : 'Red Cross 140',
                  Icons.local_hospital,
                  () {
                    countdown?.cancel();
                    Navigator.of(dialogContext).pop();
                    unawaited(
                      _emergencyService.openDialer(lebaneseRedCrossNumber),
                    );
                  },
                ),
                _sosAction(arabic ? 'إلغاء' : 'Cancel', Icons.close, () {
                  countdown?.cancel();
                  Navigator.of(dialogContext).pop();
                  voiceTrace('sos cancelled');
                  unawaited(
                    speechService
                        .speak(
                          arabic ? 'تم الإلغاء.' : 'Cancelled.',
                          language: language,
                        )
                        .catchError((_) {}),
                  );
                }),
              ],
            ),
          );
        },
      ),
    );
    countdown?.cancel();
    _sosOpen = false;
    _scheduleHandsFreeListening(const Duration(seconds: 2));
  }

  Widget _sosAction(String label, IconData icon, VoidCallback onPressed) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SizedBox(
        height: 56,
        child: FilledButton.icon(
          onPressed: onPressed,
          icon: Icon(icon),
          label: Text(label, style: const TextStyle(fontSize: 18)),
        ),
      ),
    );
  }

  Future<void> _showAssistantControls() async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.panel,
      barrierColor: Colors.black54,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 0.9,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            16 + MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: Column(
            children: [
              Semantics(
                header: true,
                child: Text(
                  _ui.arabic ? 'المزيد' : 'More',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _buildSosButton(),
              const SizedBox(height: 8),
              if (_caregiverLive.enabled) ...[
                _buildCaregiversButton(),
                const SizedBox(height: 8),
              ] else ...[
                _buildSignInToLinkButton(sheetContext: sheetContext),
                const SizedBox(height: 8),
              ],
              Expanded(child: _buildAssistantControls()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusOverlay() {
    final ui = _ui;
    final cameraStatus = _assistantActive ? ui.cameraOn : ui.cameraOff;
    final microphoneStatus = ui.microphone(
      microphoneStatusLabel(
        assistantActive: _assistantActive,
        voiceListening: _voiceListening,
        wakeArmed: _wakeArmed,
        handsFreeEnabled: _handsFreeEnabled,
        appInForeground: _appInForeground,
        speechMuted: _speechMuted,
      ),
    );
    final status = ui.status(_status);
    return Semantics(
      liveRegion: true,
      label: '$status. $cameraStatus. $microphoneStatus.',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.panel,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'MMDB Vision',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              status,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.accent, fontSize: 13),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                _StatusIndicator(
                  icon: _assistantActive
                      ? Icons.videocam
                      : Icons.videocam_off_outlined,
                  text: cameraStatus,
                  active: _assistantActive,
                ),
                _StatusIndicator(
                  icon: _voiceListening ? Icons.mic : Icons.mic_none,
                  text: microphoneStatus,
                  active: _voiceListening,
                ),
                _StatusIndicator(
                  icon: _connectionReady
                      ? Icons.cloud_done_outlined
                      : Icons.cloud_off_outlined,
                  text: _connectionReady
                      ? ui.connected
                      : _connectionRecovering ||
                            _connectionRecoveryTimer != null
                      ? ui.reconnecting
                      : ui.disconnected,
                  active: _connectionReady,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrimaryControls(bool busy) {
    final ui = _ui;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.panel,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: double.infinity,
            child: Semantics(
              button: true,
              label: _assistantActive ? ui.stopSemantics : ui.startSemantics,
              child: ElevatedButton.icon(
                onPressed: busy || !_rendererReady
                    ? null
                    : _assistantActive
                    ? () => _stopAssistant(stoppedCue: true)
                    : _startAssistant,
                icon: Icon(
                  _assistantActive
                      ? Icons.stop_circle_outlined
                      : Icons.play_circle_outline,
                ),
                label: Text(
                  _isStarting
                      ? ui.connecting
                      : _isStopping
                      ? ui.stopping
                      : _connectionRecovering ||
                            _connectionRecoveryTimer != null
                      ? ui.stopReconnecting
                      : _assistantActive
                      ? ui.stopAssistant
                      : ui.startAssistant,
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _assistantActive
                      ? AppColors.dangerStrong
                      : AppColors.accent,
                  foregroundColor: _assistantActive
                      ? Colors.white
                      : AppColors.onAccent,
                  minimumSize: const Size.fromHeight(58),
                  textStyle: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed:
                      !_assistantActive ||
                          !_connectionReady ||
                          _voiceUnderstanding
                      ? null
                      : _voiceListening
                      ? _cancelVoiceInput
                      : _startVoiceInput,
                  icon: Icon(_voiceListening ? Icons.mic_off : Icons.mic),
                  label: _singleLineLabel(
                    Text(_voiceListening ? ui.cancel : ui.ask),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed:
                      _assistantActive && _connectionReady && !_ocrPending
                      ? _readText
                      : null,
                  icon: const Icon(Icons.document_scanner_outlined),
                  label: _singleLineLabel(
                    Text(_ocrPending ? ui.reading : ui.read),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _showAssistantControls,
                  icon: const Icon(Icons.tune),
                  label: _singleLineLabel(Text(ui.more)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Keeps short button labels on one line ("Cancel" wrapped as "Canc/el" on
  /// the TECNO at large text scale); shrinks instead of breaking words.
  Widget _singleLineLabel(Text text) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text.data ?? '', maxLines: 1, softWrap: false),
  );

  Widget _buildLatestAnswerOverlay() {
    final answer = _lastVoiceAnswer;
    final ocr = _ocrText;
    if (answer == null && ocr == null) return const SizedBox.shrink();
    final ui = _ui;
    final text = answer ?? (ocr!.isEmpty ? ui.noReadableText : ocr);
    final label = answer == null
        ? ui.recognizedText(text)
        : ui.assistantAnswer(text);
    return Semantics(
      liveRegion: true,
      label: label,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.panel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.accent),
          ),
          child: Text(
            text,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAssistantDestination(bool busy) {
    return Stack(
      key: const Key('assistant-destination'),
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: AppColors.background,
          child: _assistantActive && _rendererReady
              ? RepaintBoundary(
                  child: RTCVideoView(
                    _renderer,
                    // The whole frame, as the assistant sees it: "cover"
                    // cropped the 16:9 picture to the tall screen and looked
                    // zoomed in.
                    objectFit:
                        RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                  ),
                )
              : Center(
                  child: Text(
                    _ui.cameraIsOff,
                    style: TextStyle(color: AppColors.text, fontSize: 18),
                  ),
                ),
        ),
        SafeArea(
          minimum: const EdgeInsets.only(bottom: 74),
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildStatusOverlay(),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 8),
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF7F1D1D),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                  if (_voiceStoppedMessage case final message?) ...[
                    const SizedBox(height: 8),
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF713F12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          message,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                  if (_lastVoiceAnswer != null || _ocrText != null) ...[
                    const SizedBox(height: 8),
                    _buildLatestAnswerOverlay(),
                  ],
                  const Spacer(),
                  _buildPrimaryControls(busy),
                  const SizedBox(height: 5),
                  Text(
                    _ui.disclaimer,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _isStarting || _isStopping || _resourceCleanupFailed;
    final ui = _ui;

    return Directionality(
      textDirection: ui.arabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: AppColors.panel,
        extendBody: true,
        body: IndexedStack(
          index: _destination.index,
          children: [
            _buildAssistantDestination(busy),
            // Off-screen pages are not rebuilt on every detection or freshness
            // tick (~3/s during a live session); that UI-thread work stalled
            // the camera preview on the TECNO KF8.
            if (_destination == MMDBDestination.memories)
              _buildMemoriesDestination()
            else
              const SizedBox.shrink(),
            if (_destination == MMDBDestination.settings)
              _buildSettingsDestination()
            else
              const SizedBox.shrink(),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          key: const Key('primary-navigation'),
          selectedIndex: _destination.index,
          backgroundColor: AppColors.panel,
          indicatorColor: AppColors.accent,
          labelTextStyle: WidgetStateProperty.all(
            const TextStyle(color: AppColors.text, fontWeight: FontWeight.w600),
          ),
          onDestinationSelected: (index) {
            setState(() => _destination = MMDBDestination.values[index]);
          },
          destinations: [
            NavigationDestination(
              icon: const Icon(
                Icons.visibility_outlined,
                color: AppColors.text,
              ),
              selectedIcon: const Icon(
                Icons.visibility,
                color: AppColors.onAccent,
              ),
              label: ui.assistantTab,
            ),
            NavigationDestination(
              icon: const Icon(
                Icons.photo_library_outlined,
                color: AppColors.text,
              ),
              selectedIcon: const Icon(
                Icons.photo_library,
                color: AppColors.onAccent,
              ),
              label: ui.memoriesTab,
            ),
            NavigationDestination(
              icon: const Icon(Icons.settings_outlined, color: AppColors.text),
              selectedIcon: const Icon(
                Icons.settings,
                color: AppColors.onAccent,
              ),
              label: ui.settingsTab,
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusIndicator extends StatelessWidget {
  const _StatusIndicator({
    required this.icon,
    required this.text,
    required this.active,
  });

  final IconData icon;
  final String text;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.accent : AppColors.muted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(text, style: TextStyle(color: color, fontSize: 11)),
      ],
    );
  }
}

/// Spoken/visible microphone state for the status live region.
///
/// Idle hands-free activation records audio to detect "Start Assistant", so
/// it must never be announced as idle. The wake state is reported from the
/// armed flag rather than the momentary recorder state, which briefly drops
/// between wake turns and would otherwise make TalkBack repeat the region.
String microphoneStatusLabel({
  required bool assistantActive,
  required bool voiceListening,
  required bool wakeArmed,
  required bool handsFreeEnabled,
  required bool appInForeground,
  required bool speechMuted,
}) {
  if (assistantActive) {
    return voiceListening ? 'Microphone listening' : 'Microphone idle';
  }
  if (wakeArmed && handsFreeEnabled && appInForeground && !speechMuted) {
    return 'Microphone listening for Start Assistant';
  }
  return 'Microphone idle';
}
