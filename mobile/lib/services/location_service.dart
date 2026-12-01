import 'dart:async';

import 'package:geolocator/geolocator.dart';

class DeviceLocation {
  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime recordedAt;

  const DeviceLocation({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.recordedAt,
  });
}

/// No position could be found in time (typically indoors, far from a
/// window). Permission and the location service are fine.
class LocationFixTimeout implements Exception {
  const LocationFixTimeout();

  @override
  String toString() =>
      'No location signal right now. Move near a window or outside and try again.';
}

class LocationService {
  static const maximumMemoryLocationAge = Duration(seconds: 30);
  static const clockSkewTolerance = Duration(seconds: 2);

  /// Oldest last-known position accepted for spoken "where am I" and
  /// weather answers.
  static const maximumApproximateAge = Duration(minutes: 10);

  /// For spoken place names and weather, a quick answer matters more than
  /// GPS precision: try GPS briefly, then the network position, then a
  /// recent last-known fix. Throws [LocationFixTimeout] when none exists.
  Future<DeviceLocation> getApproximateLocation() async {
    await _ensureLocationAllowed();
    // A position from the last minute answers at once ("where am I" was
    // slow when every question waited for a fresh GPS fix).
    final recent = await Geolocator.getLastKnownPosition();
    if (recent != null) {
      try {
        return _fromPosition(recent, const Duration(minutes: 1));
      } on StateError {
        // Older: get a fresh one below.
      }
    }
    // Network position first (about a second, works indoors), GPS second.
    for (final (accuracy, seconds) in const [
      (LocationAccuracy.medium, 3),
      (LocationAccuracy.high, 4),
    ]) {
      try {
        final position = await Geolocator.getCurrentPosition(
          locationSettings: LocationSettings(
            accuracy: accuracy,
            timeLimit: Duration(seconds: seconds),
          ),
        );
        return _fromPosition(position, maximumApproximateAge);
      } on TimeoutException {
        continue;
      } on StateError {
        continue;
      }
    }
    final last = await Geolocator.getLastKnownPosition();
    if (last != null) {
      try {
        return _fromPosition(last, maximumApproximateAge);
      } on StateError {
        // Too old to describe where the user is now.
      }
    }
    throw const LocationFixTimeout();
  }

  Future<DeviceLocation> getCurrentLocation() async {
    await _ensureLocationAllowed();
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 15),
      ),
    );
    return _fromPosition(position, maximumMemoryLocationAge);
  }

  Future<void> _ensureLocationAllowed() async {
    final enabled = await Geolocator.isLocationServiceEnabled();

    if (!enabled) {
      throw StateError(
        'Location services are disabled. Enable them in device settings.',
      );
    }

    var permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied) {
      throw StateError('Location permission was denied.');
    }

    if (permission == LocationPermission.deniedForever) {
      throw StateError(
        'Location permission is permanently denied. '
        'Enable it in the app settings.',
      );
    }
  }

  DeviceLocation _fromPosition(Position position, Duration maximumAge) {
    if (!position.latitude.isFinite ||
        !position.longitude.isFinite ||
        position.latitude < -90 ||
        position.latitude > 90 ||
        position.longitude < -180 ||
        position.longitude > 180 ||
        !position.accuracy.isFinite ||
        position.accuracy < 0) {
      throw StateError('Device returned invalid coordinates.');
    }

    final recordedAt = position.timestamp.toUtc();
    final age = DateTime.now().toUtc().difference(recordedAt);
    if (age > maximumAge || age < -clockSkewTolerance) {
      throw StateError(
        'The device returned an old location. Move to an open area and try again.',
      );
    }

    return DeviceLocation(
      latitude: position.latitude,
      longitude: position.longitude,
      accuracyMeters: position.accuracy,
      recordedAt: recordedAt,
    );
  }

  Future<bool> openLocationSettings() {
    return Geolocator.openLocationSettings();
  }

  Future<bool> openAppSettings() {
    return Geolocator.openAppSettings();
  }
}
