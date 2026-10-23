import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../services/api_service.dart';
import 'dart:convert';

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  final ApiService apiService = ApiService();

  String backendStatus = 'Checking backend...';
List<Map<String, dynamic>> detectedObjects = [];
  CameraController? _controller;
  bool _isStarting = false;
  String? _errorMessage;
  int _requestId = 0;


Timer? _detectionTimer;
bool _isDetecting = false;
bool _automaticDetectionEnabled = false;

int _detectionSessionId = 0;

  @override
  void initState() {
    super.initState();

    _startCamera();
    checkBackend();
  }

  // Check the connection between Flutter and Go.
  Future<void> checkBackend() async {
    try {
      final response = await apiService.checkHealth();

      if (!mounted) return;

      setState(() {
        if (response.statusCode == 200) {
          backendStatus = 'Backend Connected';
        } else {
          backendStatus = 'Backend Error (${response.statusCode})';
        }
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        backendStatus = 'Backend Offline';
      });
    }
  }

  // Start the phone camera.
  Future<void> _startCamera() async {
    if (_controller != null || _isStarting) return;

    setState(() {
      _isStarting = true;
      _errorMessage = null;
    });

    final request = ++_requestId;
    CameraController? newController;

    try {
      final cameras = await availableCameras();

      if (cameras.isEmpty) {
        throw Exception('No cameras available');
      }

      final camera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      newController = CameraController(
        camera,
        ResolutionPreset.medium,
        enableAudio: false,
      );

      await newController.initialize();

      if (!mounted || request != _requestId) {
        await newController.dispose();
        return;
      }

      setState(() {
        _controller = newController;
        _isStarting = false;
      });
    } catch (error) {
      await newController?.dispose();

      if (mounted && request == _requestId) {
        setState(() {
          _isStarting = false;
          _errorMessage = 'Camera error: $error';
        });
      }
    }
  }

Future<void> captureAndUpload({bool automatic = false}) async {
  if (_isDetecting) return;



  final controller = _controller;

  if (controller == null || !controller.value.isInitialized) {
    return;
  }
_isDetecting = true;
final sessionId = _detectionSessionId;
  try {
    final image = await controller.takePicture();

    final response = await apiService.uploadFrame(image.path);

   if (!mounted || (automatic && sessionId != _detectionSessionId)) {
  return;
}

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);

      final objects = List<Map<String, dynamic>>.from(
        data['objects'],
      );

      setState(() {
        detectedObjects = objects;
      });

      debugPrint('Detected objects: $detectedObjects');
    }  else {
  debugPrint('Detection failed: ${response.statusCode}');
}
  } catch (error) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Error: $error')),
    );
  }
  finally {
  _isDetecting = false;
}
}

void _startAutomaticDetection() {
  if (_detectionTimer != null) return;

  final controller = _controller;

  if (controller == null || !controller.value.isInitialized) {
    return;
  }

  setState(() {
    _automaticDetectionEnabled = true;
  });

  _detectionTimer = Timer.periodic(
    const Duration(seconds: 2),
    (timer) async {
  if (_isDetecting || _controller == null) return;

  await captureAndUpload(automatic: true);
},
  );
}

void _stopAutomaticDetection() {
  _detectionSessionId++;
  _detectionTimer?.cancel();
  _detectionTimer = null;
  _automaticDetectionEnabled = false;
}

  // Stop the phone camera.
  Future<void> _stopCamera() async {
     _stopAutomaticDetection();
    _requestId++;

    final controller = _controller;

    setState(() {
      _controller = null;
      _isStarting = false;
    });

    await controller?.dispose();
  }

  @override
  void dispose() {
    _stopAutomaticDetection();
    _requestId++;

    final controller = _controller;
    _controller = null;
    controller?.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final cameraReady =
        controller != null && controller.value.isInitialized;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Vision Assistant'),
      ),
     body: SafeArea(
  child: SingleChildScrollView(
    child: Column(
      children: [
            // Camera preview
            const SizedBox(height: 10),

ElevatedButton.icon(
  onPressed: cameraReady ? captureAndUpload : null,
  icon: const Icon(Icons.upload),
  label: const Text('Capture & Upload'),
),

const SizedBox(height: 10),

ElevatedButton.icon(
  onPressed: cameraReady && !_automaticDetectionEnabled
      ? _startAutomaticDetection
      : null,
  icon: const Icon(Icons.play_arrow),
  label: const Text('Start Automatic Detection'),
),

const SizedBox(height: 10),

ElevatedButton.icon(
  onPressed: _automaticDetectionEnabled
      ? () {
          _stopAutomaticDetection();
          setState(() {});
        }
      : null,
  icon: const Icon(Icons.stop),
  label: const Text('Stop Automatic Detection'),
),

const SizedBox(height: 12),

const Text(
  'Detected Objects',
  style: TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.bold,
  ),
),

const SizedBox(height: 8),

if (detectedObjects.isEmpty)
  const Text('No objects detected yet'),

for (final object in detectedObjects)
  Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(
      '${object['name']} - ${((object['confidence'] as num) * 100).toStringAsFixed(0)}%',
    ),
  ),

           SizedBox(
  height: 300,
  child: Container(
                width: double.infinity,
                color: Colors.black,
                child: cameraReady
                    ? Center(
                        child: CameraPreview(controller),
                      )
                    : const Center(
                        child: Text(
                          'Camera is off',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
              ),
            ),

            // Camera error message
            if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _errorMessage!,
                  style: const TextStyle(color: Colors.red),
                ),
              ),

            // Camera and backend controls
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text(
                    cameraReady
                        ? 'Camera Active'
                        : _isStarting
                            ? 'Starting Camera...'
                            : 'Camera Off',
                  ),

                  const SizedBox(height: 12),

                  // Go backend connection status
                  Text(
                    backendStatus,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: backendStatus == 'Backend Connected'
                          ? Colors.green
                          : Colors.red,
                    ),
                  ),

                  const SizedBox(height: 12),

                  // Manually check backend connection
                  OutlinedButton.icon(
                    onPressed: checkBackend,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Check Backend'),
                  ),

                  const SizedBox(height: 16),

                  ElevatedButton.icon(
                    onPressed: cameraReady || _isStarting
                        ? null
                        : _startCamera,
                    icon: const Icon(Icons.videocam),
                    label: const Text('Start Camera'),
                  ),

                  const SizedBox(height: 10),

                  ElevatedButton.icon(
                    onPressed: cameraReady ? _stopCamera : null,
                    icon: const Icon(Icons.videocam_off),
                    label: const Text('Stop Camera'),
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
