import 'dart:async';

import 'package:flutter/material.dart';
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

  bool _rendererReady = false;
  bool _isStarting = false;
  bool _isStopping = false;
  bool _assistantActive = false;
  bool _locationLoading = false;
  bool _ocrPending = false;
  bool _speakOCR = true;

  String _status = 'Ready to start';
  String? _errorMessage;
  String? _locationError;
  String? _ocrError;
  String? _ocrText;
  String? _ocrRequestId;
  String _speechLanguage = 'en';

  VisionResult? _latestResult;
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
      setState(() => _latestResult = null);
    } else {
      setState(() {});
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

    setState(() => _latestResult = result);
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

  Future<void> _readText() async {
    if (!_assistantActive || _ocrPending) return;

    final session = _sessionId;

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
          _ocrError = 'Text recognition timed out. Please try again.';
        });
      });
    } catch (error) {
      if (!mounted || session != _sessionId) return;

      setState(() {
        _ocrPending = false;
        _ocrError = error.toString();
      });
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

    if (_speakOCR) {
      final spokenText = result.text.trim().isNotEmpty
          ? result.text
          : (_speechLanguage == 'ar'
                ? 'لم أتمكن من قراءة أي نص. حاول تثبيت الهاتف والاقتراب من النص.'
                : 'I could not read any text. Hold the phone steady and try again.');
      unawaited(_speakText(spokenText));
    }
  }

  void _receiveOCRError(String requestId, String message, int session) {
    if (!mounted || session != _sessionId || requestId != _ocrRequestId) {
      return;
    }

    _ocrTimeout?.cancel();

    setState(() {
      _ocrPending = false;
      _ocrError = message;
    });
  }

  Future<void> _speakText(String text) async {
    try {
      await speechService.speak(text, language: _speechLanguage);
    } catch (error) {
      debugPrint('Speech playback unavailable: $error');
      if (mounted) {
        setState(() {
          _ocrError = 'Speech playback unavailable: $error';
        });
      }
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
    _ocrTimeout?.cancel();

    setState(() {
      _isStopping = true;
      _assistantActive = false;
      _isStarting = false;
      _status = 'Stopping...';
      _latestResult = null;
      _ocrPending = false;
      _ocrText = null;
      _ocrError = null;
      _ocrRequestId = null;
    });

    try {
      _renderer.srcObject = null;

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

    ++_sessionId;
    if (_rendererReady) {
      _renderer.srcObject = null;
    }

    unawaited(speechService.dispose());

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

  Widget _buildOCRPanel() {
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
            'Read signs and labels',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          ElevatedButton.icon(
            onPressed: _assistantActive && !_ocrPending ? _readText : null,
            icon: const Icon(Icons.document_scanner_outlined),
            label: Text(_ocrPending ? 'Reading text...' : 'Read text now'),
          ),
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
          Material(
            color: Colors.transparent,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text(
                'Read recognized text aloud',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              value: _speakOCR,
              onChanged: (value) {
                setState(() => _speakOCR = value);
              },
            ),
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
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      _speechLanguage = value;
                    });
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLocationPanel() {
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
            onPressed: _locationLoading ? null : _getLocation,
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

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        title: const Text('MMDB Vision'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _status,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF93C5FD)),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    color: Colors.black,
                    child: _assistantActive && _rendererReady
                        ? RTCVideoView(
                            _renderer,
                            objectFit: RTCVideoViewObjectFit
                                .RTCVideoViewObjectFitCover,
                          )
                        : const Center(
                            child: Text(
                              'Camera is off',
                              style: TextStyle(color: Colors.white70),
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 330),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: _buildDetectionPanel(),
                      ),
                      const SizedBox(height: 10),
                      _buildOCRPanel(),
                      const SizedBox(height: 10),
                      _buildLocationPanel(),
                    ],
                  ),
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFFFCA5A5)),
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                height: 56,
                child: ElevatedButton.icon(
                  onPressed: busy || !_rendererReady
                      ? null
                      : _assistantActive
                      ? _stopAssistant
                      : _startAssistant,
                  icon: Icon(
                    _assistantActive
                        ? Icons.stop_circle_outlined
                        : Icons.play_circle_outline,
                  ),
                  label: Text(
                    _isStarting
                        ? 'Connecting...'
                        : _isStopping
                        ? 'Stopping...'
                        : _assistantActive
                        ? 'Stop Assistant'
                        : 'Start Assistant',
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _assistantActive
                        ? const Color(0xFFB91C1C)
                        : const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'AI predictions may be incorrect. Never rely on them for safety.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
