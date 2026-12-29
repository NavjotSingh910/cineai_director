import 'dart:async';
import 'package:flutter/services.dart';
import '../models/cine_models.dart';

/// Unified native camera hardware bridge.
/// - Phase 1 (Android): Drives our custom Camera2 Pro PlatformView (`com.cineai.director/camera_view`)
///   with real manual ISO, shutter ns, Kelvin WB gains, manual focus, locked FPS, MediaRecorder,
///   and real-time YUV + ML Kit Face Detection telemetry stream.
/// - Phase 2 (iOS): Same contract plugs straight into AVFoundation `ProCameraBridge.swift`.
class CameraHardwareBridge {
  static const String viewType = 'com.cineai.director/camera_view';
  static const MethodChannel _channel =
      MethodChannel('com.cineai.director/pro_camera');
  static const EventChannel _telemetryChannel =
      EventChannel('com.cineai.director/telemetry');

  Stream<LiveTelemetry>? _telemetryStream;

  Stream<LiveTelemetry> get telemetryStream {
    _telemetryStream ??= _telemetryChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .map((event) => LiveTelemetry.fromMap(event as Map<dynamic, dynamic>));
    return _telemetryStream!;
  }

  Future<CameraCapabilities> getHardwareCapabilities() async {
    try {
      final result =
          await _channel.invokeMapMethod<String, dynamic>('getCapabilities');
      if (result != null) return CameraCapabilities.fromMap(result);
    } catch (_) {}
    return const CameraCapabilities();
  }

  Future<String> applySettings(ProCameraSettings settings) async {
    try {
      final res = await _channel.invokeMethod<String>(
        'applyProSettings',
        settings.toNativeMap(),
      );
      if (res != null && res.isNotEmpty) return res;
    } catch (_) {}
    return '${settings.fps}fps • ${settings.shutterLabel} • ISO ${settings.iso} • ${settings.whiteBalanceKelvin}K';
  }

  Future<double> setZoom(double zoom) async {
    try {
      final res = await _channel.invokeMethod<double>('setZoom', {'zoom': zoom});
      if (res != null) return res;
    } catch (_) {}
    return zoom;
  }

  Future<Map<String, dynamic>> switchLens(String roleOrId) async {
    try {
      final res = await _channel
          .invokeMapMethod<String, dynamic>('switchLens', {'lens': roleOrId});
      if (res != null) return res;
    } catch (_) {}
    return {'ok': false};
  }

  Future<void> setFocusPoint(double normX, double normY) async {
    try {
      await _channel.invokeMethod('setFocusPoint', {
        'x': normX.clamp(0.05, 0.95),
        'y': normY.clamp(0.05, 0.95),
      });
    } catch (_) {}
  }

  Future<String> rebalanceExposure({
    double ev = -0.3,
    bool relock = false,
  }) async {
    try {
      final res = await _channel.invokeMethod<String>(
        'rebalanceExposure',
        {'ev': ev, 'relock': relock},
      );
      if (res != null && res.isNotEmpty) return res;
    } catch (_) {}
    return 'Rebalanced';
  }

  Future<String> resetToAuto() async {
    try {
      final res = await _channel.invokeMethod<String>('resetToAuto');
      if (res != null && res.isNotEmpty) return res;
    } catch (_) {}
    return 'Reset to Auto';
  }

  Future<void> setAnalysisConfig({
    required bool zebras,
    required bool peaking,
    required bool faceDetection,
  }) async {
    try {
      await _channel.invokeMethod('setAnalysisConfig', {
        'zebras': zebras,
        'peaking': peaking,
        'faceDetection': faceDetection,
      });
    } catch (_) {}
  }

  Future<Uint8List?> captureScoutFrame({
    int maxWidth = 720,
    int quality = 78,
  }) async {
    try {
      return await _channel.invokeMethod<Uint8List>('captureScoutFrame', {
        'maxWidth': maxWidth,
        'quality': quality,
      });
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> startRecording({
    String quality = '1080p',
    int fps = 24,
    String audioMode = 'studio',
  }) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'startRecording',
        {'quality': quality, 'fps': fps, 'audioMode': audioMode},
      );
      if (res != null) return res;
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
    return {'ok': false, 'error': 'Unknown recorder error'};
  }

  Future<Map<String, dynamic>> getAudioStatus() async {
    try {
      final res =
          await _channel.invokeMapMethod<String, dynamic>('getAudioStatus');
      if (res != null) return res;
    } catch (_) {}
    return const {
      'headphonesConnected': false,
      'bluetoothConnected': false,
      'externalMicConnected': false,
      'activeMicLabel': 'INT MIC',
    };
  }

  Future<bool> openTtsSettings() async {
    try {
      final ok = await _channel.invokeMethod<bool>('openTtsSettings');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> stopRecording() async {
    try {
      final res =
          await _channel.invokeMapMethod<String, dynamic>('stopRecording');
      if (res != null) return res;
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
    return {'ok': false, 'error': 'Unknown stop error'};
  }

  Future<List<RecordedClip>> getLastClips() async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('getLastClips');
      if (raw != null) {
        return raw
            .whereType<Map<dynamic, dynamic>>()
            .map(RecordedClip.fromMap)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> pauseCamera() async {
    try {
      await _channel.invokeMethod('pauseCamera');
    } catch (_) {}
  }

  Future<void> resumeCamera() async {
    try {
      await _channel.invokeMethod('resumeCamera');
    } catch (_) {}
  }
}
