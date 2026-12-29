import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import '../models/cine_models.dart';

/// Bridges our AI-calculated ProCameraSettings to native hardware camera controls.
/// - Phase 1 (Android): Uses Camera2 MethodChannel + CameraController EV/Focus/Exposure Lock.
/// - Phase 2 (iOS): Same channel name hooks directly into AVFoundation in Runner/AppDelegate.swift.
class CameraHardwareBridge {
  static const MethodChannel _channel =
      MethodChannel('com.cineai.director/pro_camera');

  /// Queries whether the phone's camera sensor supports full manual Camera2 / AVFoundation control.
  Future<Map<String, dynamic>> getHardwareCapabilities() async {
    try {
      final result =
          await _channel.invokeMapMethod<String, dynamic>('getCapabilities');
      if (result != null) return result;
    } catch (_) {
      // Fallback when running on emulator/web or before native channel init
    }
    return {
      'hardwareLevel': 'STANDARD',
      'supportsManualSensor': false,
      'minIso': 50,
      'maxIso': 3200,
    };
  }

  /// Applies AI-calculated settings to both Flutter CameraController and native hardware bridge.
  Future<String> applySettings({
    required CameraController? controller,
    required ProCameraSettings settings,
  }) async {
    final applied = <String>[];

    // 1. Apply via Flutter CameraController (works immediately on both Android & iOS)
    if (controller != null && controller.value.isInitialized) {
      try {
        final minEv = await controller.getMinExposureOffset();
        final maxEv = await controller.getMaxExposureOffset();
        final targetEv = settings.exposureCompensationEv.clamp(minEv, maxEv);
        await controller.setExposureOffset(targetEv);
        await controller.setExposureMode(ExposureMode.locked);
        await controller.setFocusMode(FocusMode.locked);
        applied.add('EV ${targetEv.toStringAsFixed(1)} Locked');
        applied.add('AF/AE Locked');
      } catch (_) {}
    }

    // 2. Apply deep hardware manual controls (ISO, Shutter ns, Kelvin WB, FPS) via Native Bridge
    try {
      final nativeRes = await _channel.invokeMethod<String>(
        'applyProSettings',
        settings.toNativeMap(),
      );
      if (nativeRes != null && nativeRes.isNotEmpty) {
        applied.add(nativeRes);
      }
    } catch (_) {
      // Graceful fallback on devices that restrict Camera2 MANUAL_SENSOR
    }

    if (applied.isEmpty) {
      return 'Settings ready: ${settings.fps}fps • ${settings.shutterLabel} • ISO ${settings.iso} • ${settings.whiteBalanceKelvin}K';
    }
    return applied.join(' • ');
  }

  /// Unlocks auto exposure/focus when scouting a new location.
  Future<void> unlockAuto(CameraController? controller) async {
    if (controller != null && controller.value.isInitialized) {
      try {
        await controller.setExposureMode(ExposureMode.auto);
        await controller.setFocusMode(FocusMode.auto);
        await controller.setExposureOffset(0.0);
      } catch (_) {}
    }
  }
}
