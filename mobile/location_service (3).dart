import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../services/location_service.dart';
import '../services/speech_service.dart';
import '../services/webrtc_service.dart';

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  static const detectionLifetime = Duration(seconds: 10);

  final WebRTCService webRTCService = WebRTCService();
  final LocationService locationService = LocationService();
  final SpeechService speechService = SpeechService();
  final RTCVideoRenderer _renderer = RTCVideoRenderer();

  Timer? _freshnessTimer;
  Timer? _ocrTimeout;
  Timer? _listenTimeout;

  bool _rendererReady = false;
  bool _isStarting = false;
  bool _isStopping = false;
  bool _assistantActive = false;
  bool _locationLoading = false;
  bool _ocrPending = false;
  bool _speakOCR = true;
  bool _listening = false;
  bool _isQuestion = false;
  bool _stopSignVisible = false;

  String _status = 'Ready to start';
  String? _errorMessage;
  String? _locationError;
  String? _ocrError;
  String? _ocrText;
  String? _ocrRequestId;
  String _speechLanguage = 'en';

  VisionResult? _latestResult;
  final ValueNotifier<VisionResult?> _detailsDetections = ValueNotifier(null);
  bool _speaking = false;
  int _speechGeneration = 0;
  DeviceLocation? _currentLocation;

  int _sessionId = 0;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    _initializeRenderer();

    _freshnessTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkDetectionFreshness(),
    );
  }

  Future<void> _initializeRenderer() async {
    try {
      await _renderer.initialize();

      if (!mounted) return;

      setState(() => _rendererReady = true);
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _errorMessage = 'Camera preview unavailable: $error';
      });
    }
  }

  void _checkDetectionFreshness() {
    if (!mounted || _latestResult == null) return;

    final age = DateTime.now().toUtc().difference(_latestResult!.capturedAt);

    if (age > detectionLifetime || age < const Duration(seconds: -2)) {
      _detailsDetections.value = null;
      setState(() => _latestResult = null);
    }
  }

  void _receiveDetections(VisionResult result, int session) {
    if (!mounted || session != _sessionId || !_assistantActive) {
      return;
    }

    final age = DateTime.now().toUtc().difference(result.capturedAt);

    if (age > detectionLifetime || age < const Duration(seconds: -2)) {
      return;
    }

    if (_latestResult != null &&
        result.capturedAt.isBefore(_latestResult!.capturedAt)) {
      return;
    }

    final stopSign = result.objects.any(
      (object) =>
          object.name.toLowerCase() == 'stop sign' && object.confidence >= 0.60,
    );
    if (stopSign &&
        !_stopSignVisible &&
        !_listening &&
        !_ocrPending &&
        !_speaking &&
        _speakOCR) {
      unawaited(
        _speakText(
          _speechLanguage == 'ar' ? 'إشارة قف أمامك.' : 'Stop sign ahead.',
        ),
      );
    }
    _stopSignVisible = stopSign;
    _detailsDetections.value = result;
    _latestResult = result;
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

      setState(() => _locationError = error.toString());
    } finally {
      if (mounted) {
        setState(() => _locationLoading = false);
      }
    }
  }

  void _clearLocation() {
    setState(() {
      _currentLocation = null;
      _locationError = null;
    });
  }

  Future<void> _ask() async {
    if (!_assistantActive ||
        _ocrPending ||
        _listening ||
        !webRTCService.canReadText)
      return;
    final session = _sessionId;
    setState(() {
      _listening = true;
      _ocrText = null;
      _ocrError = null;
    });

    void finishWithError(String message) {
      if (!mounted || session != _sessionId || !_listening) return;
      _listenTimeout?.cancel();
      unawaited(speechService.cancelListening());
      setState(() {
        _listening = false;
        _ocrError = message;
      });
    }

    unawaited(HapticFeedback.selectionClick());
    _listenTimeout = Timer(const Duration(seconds: 12), () {
      finishWithError('No question heard. Tap Ask and try again.');
    });
    try {
      await speechService.listen(
        language: _speechLanguage,
        onError: (_) =>
            finishWithError('Speech recognition is unavailable. Try again.'),
        onQuestion: (question) {
          if (!mounted || session != _sessionId || !_listening) return;
          _listenTimeout?.cancel();
          setState(() => _listening = false);
          unawaited(_requestVision(question: question));
        },
      );
    } catch (error) {
      finishWithError(error.toString());
    }
  }

  Future<void> _requestVision({String? question}) async {
    if (!_assistantActive ||
        _ocrPending ||
        _listening ||
        !webRTCService.canReadText)
      return;

    final session = _sessionId;
    final id = webRTCService.nextRequestId();
    setState(() {
      _ocrPending = true;
      _isQuestion = question != null;
      _ocrRequestId = id;
      _ocrError = null;
      _ocrText = null;
    });

    _ocrTimeout?.cancel();
    _ocrTimeout = Timer(const Duration(seconds: 10), () {
      _receiveOCRError(
        id,
        'Vision request timed out. Please try again.',
        session,
      );
    });
    try {
      await webRTCService.requestVision(
        id: id,
        language: _speechLanguage,
        question: question,
      );
    } catch (_) {
      _receiveOCRError(id, 'Vision connection is unavailable.', session);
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

    setState(() {
      _ocrPending = false;
      _ocrText = result.text;
      _ocrError = null;
    });

    unawaited(HapticFeedback.lightImpact());
    if (_isQuestion || _speakOCR) {
      final spokenText = result.text.trim().isNotEmpty
          ? result.text
          : (_speechLanguage == 'ar'
                ? 'لم أتمكن من قراءة أي نص. حاول تثبيت الهاتف والاقتراب من النص.'
                : 'I could not read any text. Hold the phone steady and try again.');
      final detectedLanguage =
          !_isQuestion && RegExp(r'[؀-ۿ]').hasMatch(spokenText)
          ? 'ar'
          : _speechLanguage;
      unawaited(_speakText(spokenText, language: detectedLanguage));
    }
  }

  void _receiveOCRError(String requestId, String message, int session) {
    if (!mounted ||
        session != _sessionId ||
        !_ocrPending ||
        requestId != _ocrRequestId) {
      return;
    }

    _ocrTimeout?.cancel();

    setState(() {
      _ocrPending = false;
      _ocrError = message;
    });
    if (_isQuestion || _speakOCR) {
      unawaited(
        _speakText(
          _speechLanguage == 'ar'
              ? 'تعذّرت الإجابة الآن. حاول مرة أخرى.'
              : message,
        ),
      );
    }
  }

  Future<void> _speakText(String text, {String? language}) async {
    final generation = ++_speechGeneration;
    _speaking = true;
    try {
      await speechService.speak(text, language: language ?? _speechLanguage);
    } catch (error) {
      debugPrint('Speech playback unavailable: $error');
      if (mounted && generation == _speechGeneration) {
        setState(() {
          _ocrError = 'Speech playback unavailable: $error';
        });
      }
    } finally {
      if (generation == _speechGeneration) _speaking = false;
    }
  }

  Future<void> _testSpeech() async {
    setState(() => _ocrError = null);
    final message = _speechLanguage == 'ar'
        ? 'مرحباً. الصوت يعمل في تطبيق إم إم دي بي فيجن.'
        : 'Hello. MMDB Vision speech is working.';
    await _speakText(message);
  }

  Future<void> _startAssistant() async {
    if (!_rendererReady || _isStarting || _isStopping || _assistantActive) {
      return;
    }

    final session = ++_sessionId;

    setState(() {
      _isStarting = true;
      _status = 'Connecting...';
      _errorMessage = null;
      _latestResult = null;
    });

    try {
      await webRTCService.connect(
        onChannelChanged: () {
          if (mounted && session == _sessionId) setState(() {});
        },
        onPreview: (stream) {
          if (!mounted || session != _sessionId) return;
          _renderer.srcObject = stream;
          setState(() {});
        },
        onStateChanged: (state) {
          if (!mounted || session != _sessionId) return;

          setState(() {
            switch (state) {
              case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
                _status = 'Live stream connected';
                break;

              case RTCPeerConnectionState.RTCPeerConnectionStateConnecting:
                _status = 'Connecting...';
                break;

              case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
                _status = 'Connection interrupted';
                _latestResult = null;
                break;

              case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
                _status = 'Connection failed';
                _latestResult = null;
                _errorMessage = 'The live connection was lost.';
                break;

              case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
                _status = 'Assistant stopped';
                _latestResult = null;
                break;

              default:
                break;
            }
          });
        },
        onDetections: (result) => _receiveDetections(result, session),
        onOCRResult: (result) => _receiveOCR(result, session),
        onOCRError: (id, text) => _receiveOCRError(id, text, session),
      );

      if (!mounted || session != _sessionId) return;

      _renderer.srcObject = webRTCService.localStream;

      setState(() {
        _assistantActive = true;
        _isStarting = false;
      });
    } catch (error) {
      if (!mounted || session != _sessionId) return;

      _renderer.srcObject = null;
      setState(() {
        _assistantActive = false;
        _isStarting = false;
        _status = 'Unable to connect';
        _errorMessage = error.toString();
        _latestResult = null;
      });
    }
  }

  Future<void> _stopAssistant() async {
    if (_isStopping) return;

    ++_sessionId;
    ++_speechGeneration;
    _speaking = false;
    _detailsDetections.value = null;
    _ocrTimeout?.cancel();
    _listenTimeout?.cancel();

    setState(() {
      _isStopping = true;
      _assistantActive = false;
      _isStarting = false;
      _status = 'Stopping...';
      _latestResult = null;
      _ocrPending = false;
      _listening = false;
      _stopSignVisible = false;
      _ocrText = null;
      _ocrError = null;
      _ocrRequestId = null;
    });

    try {
      _renderer.srcObject = null;

      await speechService.cancelListening();
      await speechService.stopSpeaking();
      await webRTCService.dispose();

      if (!mounted) return;

      setState(() {
        _status = 'Ready to start';
        _errorMessage = null;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _status = 'Unable to stop cleanly';
        _errorMessage = error.toString();
      });
    } finally {
      if (mounted) {
        setState(() => _isStopping = false);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_assistantActive || _isStarting) {
        unawaited(_stopAssistant());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _freshnessTimer?.cancel();
    _ocrTimeout?.cancel();
    _listenTimeout?.cancel();

    ++_sessionId;
    ++_speechGeneration;
    _detailsDetections.dispose();
    _renderer.srcObject = null;

    unawaited(speechService.dispose());

    unawaited(
      webRTCService.dispose().whenComplete(() async {
        await _renderer.dispose();
      }),
    );

    super.dispose();
  }

  Widget _buildDetectionPanel(VisionResult? result) {
    if (!_assistantActive || result == null) {
      return const Text(
        'Waiting for a recent visual analysis...',
        style: TextStyle(color: Colors.white70),
      );
    }

    final age = DateTime.now().toUtc().difference(result.capturedAt);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Latest visual analysis',
          style: TextStyle(
            color: Color(0xFF93C5FD),
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          'Frame age: ${age.isNegative ? 0 : age.inSeconds}s',
          style: const TextStyle(color: Colors.white60, fontSize: 12),
        ),
        const SizedBox(height: 8),
        if (result.objects.isEmpty)
          const Text(
            'No supported objects identified.',
            style: TextStyle(color: Colors.white70),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: result.objects.map((object) {
              final percent = (object.confidence * 100).toStringAsFixed(0);

              final tentative = object.confidence < 0.5;

              return Chip(
                label: Text(
                  tentative
                      ? 'Possible ${object.name} · $percent%'
                      : '${object.name} · $percent%',
                ),
                backgroundColor: tentative
                    ? const Color(0xFF78350F)
                    : const Color(0xFF1E40AF),
                labelStyle: const TextStyle(color: Colors.white),
                side: BorderSide.none,
              );
            }).toList(),
          ),
      ],
    );
  }

  Widget _buildOCRPanel(StateSetter refresh) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_ocrText != null) ...[
            const SizedBox(height: 8),
            SelectableText(
              _ocrText!.isEmpty ? 'No readable text found.' : _ocrText!,
              style: const TextStyle(color: Colors.white70),
            ),
          ],
          if (_ocrError != null) ...[
            const SizedBox(height: 8),
            Text(_ocrError!, style: const TextStyle(color: Color(0xFFFCA5A5))),
          ],
          const SizedBox(height: 8),
          const Text(
            'Ask and Read send one camera image to Gemini.',
            style: TextStyle(color: Colors.white70),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text(
              'Speak text and stop sign alerts',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            value: _speakOCR,
            onChanged: (value) {
              refresh(() => _speakOCR = value);
            },
          ),
          OutlinedButton.icon(
            onPressed: _testSpeech,
            icon: const Icon(Icons.volume_up_outlined),
            label: const Text('Test phone speech'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF93C5FD),
            ),
          ),
          Row(
            children: [
              const Text('Speech:', style: TextStyle(color: Colors.white70)),
              const SizedBox(width: 12),
              DropdownButton<String>(
                value: _speechLanguage,
                dropdownColor: const Color(0xFF1E293B),
                style: const TextStyle(color: Colors.white),
                items: const [
                  DropdownMenuItem(value: 'en', child: Text('English')),
                  DropdownMenuItem(value: 'ar', child: Text('Arabic')),
                ],
                onChanged: _listening || _ocrPending
                    ? null
                    : (value) {
                        if (value != null) {
                          refresh(() => _speechLanguage = value);
                        }
                      },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLocationPanel(BuildContext detailsContext, StateSetter refresh) {
    final location = _currentLocation;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Device location',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          if (location == null)
            const Text(
              'Location stays off until you request it.',
              style: TextStyle(color: Colors.white70),
            )
          else ...[
            SelectableText(
              'Latitude: ${location.latitude.toStringAsFixed(6)}\n'
              'Longitude: ${location.longitude.toStringAsFixed(6)}\n'
              'Estimated accuracy: ${location.accuracyMeters.toStringAsFixed(0)} m',
              style: const TextStyle(color: Colors.white70),
            ),
            TextButton(
              onPressed: _clearLocation,
              child: const Text('Clear displayed location'),
            ),
          ],
          if (_locationError != null)
            Text(
              _locationError!,
              style: const TextStyle(color: Color(0xFFFCA5A5)),
            ),
          OutlinedButton.icon(
            onPressed: _locationLoading
                ? null
                : () async {
                    final loading = _getLocation();
                    refresh(() {});
                    await loading;
                    if (detailsContext.mounted) refresh(() {});
                  },
            icon: const Icon(Icons.my_location),
            label: Text(
              _locationLoading ? 'Getting location...' : 'Get My Location',
            ),
          ),
          const Text(
            'Location is not uploaded or saved by this feature.',
            style: TextStyle(color: Colors.white60, fontSize: 11),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _isStarting || _isStopping;
    final canAsk =
        _assistantActive &&
        webRTCService.canReadText &&
        !_listening &&
        !_ocrPending;
    final status = _listening
        ? 'Listening…'
        : _ocrPending
        ? (_isQuestion ? 'Looking at the scene…' : 'Reading text…')
        : _status;

    return Scaffold(
      backgroundColor: const Color(0xFF090F17),
      appBar: AppBar(
        backgroundColor: const Color(0xFF090F17),
        foregroundColor: Colors.white,
        title: const Text('MMDB Vision'),
        actions: [
          TextButton.icon(
            onPressed: busy || !_rendererReady
                ? null
                : (_assistantActive ? _stopAssistant : _startAssistant),
            icon: Icon(
              _assistantActive
                  ? Icons.stop_circle_outlined
                  : Icons.videocam_outlined,
            ),
            label: Text(_assistantActive ? 'Stop' : 'Start'),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF9FEAF5),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: const Color(0xFF111D2A),
                    child: _rendererReady && _renderer.srcObject != null
                        ? RTCVideoView(
                            _renderer,
                            objectFit: RTCVideoViewObjectFit
                                .RTCVideoViewObjectFitContain,
                          )
                        : const Center(
                            child: Icon(
                              Icons.visibility_outlined,
                              size: 64,
                              color: Color(0xFF9FEAF5),
                            ),
                          ),
                  ),
                  Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      margin: const EdgeInsets.all(16),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xEE101B29),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          status,
                          style: const TextStyle(color: Color(0xFFDDFBFF)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Column(
                children: [
                  if (_errorMessage != null ||
                      _ocrError != null ||
                      _ocrText != null)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 112),
                      child: SingleChildScrollView(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _errorMessage ??
                                _ocrError ??
                                (_ocrText!.isEmpty
                                    ? 'No readable text found.'
                                    : _ocrText!),
                            style: TextStyle(
                              color: _errorMessage != null || _ocrError != null
                                  ? const Color(0xFFFFB4AB)
                                  : Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: canAsk ? _ask : null,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 56),
                            backgroundColor: const Color(0xFF9FEAF5),
                            foregroundColor: const Color(0xFF091621),
                            disabledBackgroundColor: const Color(0xFF172431),
                            disabledForegroundColor: Colors.white60,
                          ),
                          icon: const Icon(Icons.mic_outlined),
                          label: const Text('Ask'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: canAsk ? () => _requestVision() : null,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 56),
                            foregroundColor: const Color(0xFFDDFBFF),
                            disabledForegroundColor: Colors.white54,
                          ),
                          icon: const Icon(Icons.document_scanner_outlined),
                          label: const Text('Read'),
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      showDragHandle: true,
                      builder: (context) => StatefulBuilder(
                        builder: (context, refresh) => SafeArea(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight:
                                  MediaQuery.sizeOf(context).height * .68,
                            ),
                            child: ListView(
                              shrinkWrap: true,
                              padding: const EdgeInsets.all(16),
                              children: [
                                ValueListenableBuilder<VisionResult?>(
                                  valueListenable: _detailsDetections,
                                  builder: (context, result, _) =>
                                      _buildDetectionPanel(result),
                                ),
                                const SizedBox(height: 12),
                                _buildOCRPanel(refresh),
                                const SizedBox(height: 12),
                                _buildLocationPanel(context, refresh),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white70,
                    ),
                    child: const Text('Detections, voice & location'),
                  ),
                  const Text(
                    'Ask and Read send one frame to Gemini. AI descriptions can be wrong.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
