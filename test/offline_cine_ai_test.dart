import 'package:flutter_test/flutter_test.dart';
import 'package:cineai_director/engine/offline_cine_ai.dart';
import 'package:cineai_director/models/cine_models.dart';

void main() {
  final ai = OfflineCineAI();

  group('Universal Device Compatibility (Tab S9 FE+ & Budget Phones)', () {
    test('Factory-safe color mode default prevents green-yellow CCM tint on STANDARD/LITE devices', () {
      const tabS9Caps = CameraCapabilities(
        hardwareLevel: 'LIMITED',
        deviceTier: 'STANDARD',
        supportsManualSensor: true,
        supportsManualPostProc: false,
        supportsAwbLock: true,
        supportsAeLock: true,
        minIso: 50,
        maxIso: 3200,
        supportedFps: [24, 30],
      );
      const telemetry = LiveTelemetry(
        avgLum: 98,
        p95Lum: 242, // Bright laptop screen on desk!
        p99Lum: 252,
        highlightClipPct: 6.5,
        brightBlob: true,
        estimatedKelvin: 5200,
      );
      const base = ProCameraSettings(
        fps: 24,
        shutterLabel: '1/50s',
        shutterNs: 20000000,
        iso: 100,
        whiteBalanceKelvin: 5200,
        exposureCompensationEv: -0.3,
        lensRecommendation: '1x Main',
        focusMode: 'AF-C',
        colorProfile: 'Natural',
      );

      final tuned = ai.buildAutoCinemaSettings(
        telemetry: telemetry,
        capabilities: tabS9Caps,
        current: base,
        india50HzGrid: true,
      );

      // Must keep factory-safe ISP color (never rawSensorWb!)
      expect(tuned.rawSensorWb, isFalse);
      expect(tuned.manualMode, isFalse);
      // Must aggressively protect bright laptop screen highlights
      expect(tuned.exposureCompensationEv, lessThanOrEqualTo(-1.0));
      // Must lock exposure/WB/AF for steady pull-backs
      expect(tuned.aeLocked, isTrue);
      expect(tuned.awbLocked, isTrue);
      expect(tuned.afMode, equals('locked'));
      // Must apply 50Hz Punjab anti-flicker shutter
      expect(tuned.shutterLabel, equals('1/50s'));
      expect(tuned.antiFlicker50Hz, isTrue);
    });

    test('360° scout handles bright screen + low desk contrast with safe preset WB', () {
      const budgetCaps = CameraCapabilities(
        hardwareLevel: 'LEGACY',
        deviceTier: 'LITE',
        supportsManualSensor: false,
        supportsManualPostProc: false,
        supportedFps: [30],
      );

      final samples = [
        PanSample(
          yawDeg: 0,
          metrics: const FrameMetrics(
            avgLuminance: 92,
            contrastStdDev: 55,
            highlightClipPct: 7.5,
            shadowClipPct: 12,
            estimatedKelvin: 4800,
            edgeClutterScore: 52,
            brightestQuadrant: 'Right',
            leftLum: 70,
            rightLum: 145,
          ),
        ),
        PanSample(
          yawDeg: 180,
          metrics: const FrameMetrics(
            avgLuminance: 65,
            contrastStdDev: 30,
            highlightClipPct: 0.5,
            shadowClipPct: 8,
            estimatedKelvin: 4300,
            edgeClutterScore: 20,
            brightestQuadrant: 'Center',
            leftLum: 64,
            rightLum: 66,
          ),
        ),
      ];

      final plan = ai.buildPlanFrom360Scout(
        samples: samples,
        style: ShootStyle.cinematic24,
        capabilities: budgetCaps,
        india50HzGrid: true,
        language: DirectorLanguage.punjabi,
      );

      expect(plan.settings.fps, equals(30)); // Gracefully falls back when 24fps unavailable
      expect(plan.settings.wbMode, equals('preset'));
      expect(plan.settings.rawSensorWb, isFalse);
      expect(plan.settings.exposureCompensationEv, lessThanOrEqualTo(-1.0));
      expect(plan.surroundingsMap?.cleanestBgYawDeg, equals(180));
      expect(plan.voiceSummary, isNotEmpty);
    });

    test('Live AR cues warn on clipping screen and backlit face', () {
      const tele = LiveTelemetry(
        avgLum: 110,
        highlightClipPct: 5.5,
        brightBlob: true,
        faceBgDelta: 60,
        faces: [
          DetectedFace(
            left: 0.35,
            top: 0.03,
            right: 0.65,
            bottom: 0.55,
            headroomPct: 3.0,
            eyeLinePct: 21.0,
            tiltZ: 0,
            yawY: 0,
            smile: 0.5,
            faceLum: 50,
            trackingId: 1,
          ),
        ],
      );

      final cues = ai.computeLiveArCues(
        telemetry: tele,
        tiltDegrees: 0.5,
        manualMode: false,
      );
      expect(cues, isNotEmpty);
      expect(cues.first.severity, equals('alert'));
    });

    test('Low-light budget indoor scene stays clean with 50Hz shutter and ISO clamped', () {
      const caps = CameraCapabilities(
        hardwareLevel: 'LIMITED',
        deviceTier: 'STANDARD',
        supportsManualSensor: true,
        minIso: 100,
        maxIso: 1600,
        supportedFps: [24, 30, 60],
      );
      const tele = LiveTelemetry(
        avgLum: 38,
        p95Lum: 95,
        p99Lum: 120,
        highlightClipPct: 0.0,
        brightBlob: false,
        estimatedKelvin: 3400,
      );
      const base = ProCameraSettings(
        fps: 60,
        shutterLabel: '1/120s',
        shutterNs: 8333333,
        iso: 100,
        whiteBalanceKelvin: 5200,
        exposureCompensationEv: 0.0,
        lensRecommendation: '1x',
        focusMode: 'AF',
        colorProfile: 'Natural',
      );
      final tuned = ai.buildAutoCinemaSettings(
        telemetry: tele,
        capabilities: caps,
        current: base,
        india50HzGrid: true,
      );
      expect(tuned.shutterLabel, equals('1/100s')); // 60fps 50Hz indoor lock
      expect(tuned.exposureCompensationEv, equals(0.0));
      expect(tuned.iso, inInclusiveRange(100, 1600));
    });
  });
}
