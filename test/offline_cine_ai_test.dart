import 'package:flutter_test/flutter_test.dart';
import 'package:cineai_director/engine/offline_cine_ai.dart';
import 'package:cineai_director/models/cine_models.dart';

void main() {
  final ai = OfflineCineAI();

  const tabS9Caps = CameraCapabilities(
    hardwareLevel: 'LIMITED',
    deviceTier: 'STANDARD',
    supportsManualSensor: true,
    supportsManualPostProc: false,
    supportsAwbLock: true,
    supportsAeLock: true,
    minIso: 50,
    maxIso: 3200,
    supportedFps: [24, 30, 60],
  );

  const baseSettings = ProCameraSettings(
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

  group('CineAI Director v3.0 Smart Brain & Device Compatibility', () {
    test('Tab S9 FE+ indoor glowing screen hits sweet-spot -0.5 EV with 50Hz lock', () {
      const telemetry = LiveTelemetry(
        avgLum: 96,
        p95Lum: 242,
        p99Lum: 252,
        highlightClipPct: 6.5,
        brightBlob: true,
        estimatedKelvin: 5200,
      );

      final scene = ai.classifyScene(telemetry: telemetry);
      expect(scene, equals(CinemaSceneType.deskTechScreen));

      final tuned = ai.buildAutoCinemaSettings(
        telemetry: telemetry,
        capabilities: tabS9Caps,
        current: baseSettings,
        india50HzGrid: true,
      );

      expect(tuned.rawSensorWb, isFalse);
      expect(tuned.manualMode, isFalse);
      // Sweet spot: protects screen WITHOUT darkening room like -1.0 EV did in v2.1!
      expect(tuned.exposureCompensationEv, equals(-0.5));
      expect(tuned.shutterLabel, equals('1/50s'));
      expect(tuned.antiFlicker50Hz, isTrue);
      expect(tuned.aeLocked, isTrue);
      expect(tuned.awbLocked, isTrue);
    });

    test('ShotIntent.broll selects 60fps with 50Hz 1/100s indoors', () {
      const telemetry = LiveTelemetry(avgLum: 115, estimatedKelvin: 5200);
      final tuned = ai.buildAutoCinemaSettings(
        telemetry: telemetry,
        capabilities: tabS9Caps,
        current: baseSettings,
        india50HzGrid: true,
        intent: ShotIntent.broll,
      );
      expect(tuned.fps, equals(60));
      expect(tuned.shutterLabel, equals('1/100s'));
    });

    test('ShotIntent.night forces 24fps for 2.5x more low-light sensitivity', () {
      const telemetry = LiveTelemetry(avgLum: 38, estimatedKelvin: 3500);
      final tuned = ai.buildAutoCinemaSettings(
        telemetry: telemetry,
        capabilities: tabS9Caps,
        current: baseSettings.copyWith(fps: 60),
        india50HzGrid: true,
        intent: ShotIntent.night,
      );
      expect(tuned.fps, equals(24));
      expect(tuned.shutterLabel, equals('1/50s'));
      expect(tuned.exposureCompensationEv, equals(0.0));
    });

    test('9-scene classifier distinguishes backlit portrait vs warm indoor vs golden hour', () {
      const backlit = LiveTelemetry(
        avgLum: 120,
        faceBgDelta: 62,
        faces: [
          DetectedFace(
            left: 0.35, top: 0.2, right: 0.65, bottom: 0.7,
            headroomPct: 20, eyeLinePct: 37, tiltZ: 0, yawY: 0,
            smile: 0.5, faceLum: 58, trackingId: 1,
          ),
        ],
      );
      expect(ai.classifyScene(telemetry: backlit), equals(CinemaSceneType.backlitPortrait));

      const warmCafe = LiveTelemetry(avgLum: 95, estimatedKelvin: 3400);
      expect(ai.classifyScene(telemetry: warmCafe), equals(CinemaSceneType.warmCozyIndoor));

      const golden = LiveTelemetry(avgLum: 185, estimatedKelvin: 4100);
      expect(ai.classifyScene(telemetry: golden), equals(CinemaSceneType.goldenHourOutdoor));

      const harshSun = LiveTelemetry(avgLum: 195, estimatedKelvin: 5800);
      expect(ai.classifyScene(telemetry: harshSun), equals(CinemaSceneType.harshDaylightOutdoor));
    });

    test('360° scout handles desk/screen on budget LEGACY phone with Punjabi summary', () {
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
            avgLuminance: 92, contrastStdDev: 55, highlightClipPct: 7.5,
            shadowClipPct: 12, estimatedKelvin: 4800, edgeClutterScore: 52,
            brightestQuadrant: 'Right', leftLum: 70, rightLum: 145,
          ),
        ),
        PanSample(
          yawDeg: 180,
          metrics: const FrameMetrics(
            avgLuminance: 72, contrastStdDev: 30, highlightClipPct: 0.5,
            shadowClipPct: 8, estimatedKelvin: 4300, edgeClutterScore: 20,
            brightestQuadrant: 'Center', leftLum: 70, rightLum: 74,
          ),
        ),
      ];

      final plan = ai.buildPlanFrom360Scout(
        samples: samples,
        style: ShootStyle.cinematic24,
        capabilities: budgetCaps,
        india50HzGrid: true,
        language: DirectorLanguage.punjabi,
        intent: ShotIntent.desk,
      );

      expect(plan.settings.fps, equals(30));
      expect(plan.settings.wbMode, equals('preset'));
      expect(plan.settings.rawSensorWb, isFalse);
      expect(plan.settings.exposureCompensationEv, equals(-0.5));
      expect(plan.surroundingsMap?.cleanestBgYawDeg, equals(180));
      expect(plan.sceneType, equals(CinemaSceneType.deskTechScreen.label));
      expect(plan.headlineAdvice, contains('40%'));
      expect(plan.voiceSummary, isNotEmpty);
    });

    test('Take Scorer grades steady crisp take high and suggests EV fix on clipping take', () {
      final goodSamples = List.generate(
        8,
        (_) => const RecordingSample(
          highlightClipPct: 0.8,
          shadowClipPct: 5.0,
          avgLum: 112,
          focusSharpness: 55,
          tiltDegAbs: 0.8,
          shakeRate: 0.08,
        ),
      );
      final goodReport = ai.evaluateRecordedTake(
        samples: goodSamples,
        durationSec: 6,
        language: DirectorLanguage.english,
      );
      expect(goodReport.score, greaterThanOrEqualTo(85));
      expect(goodReport.verdict, equals('PRO TAKE!'));
      expect(goodReport.suggestedEvDelta, equals(0.0));

      final blownSamples = List.generate(
        8,
        (_) => const RecordingSample(
          highlightClipPct: 11.5,
          shadowClipPct: 3.0,
          avgLum: 175,
          focusSharpness: 42,
          tiltDegAbs: 1.5,
          shakeRate: 0.15,
        ),
      );
      final blownReport = ai.evaluateRecordedTake(
        samples: blownSamples,
        durationSec: 5,
        language: DirectorLanguage.punjabi,
      );
      expect(blownReport.score, lessThan(85));
      expect(blownReport.suggestedEvDelta, equals(-0.3));
    });

    test('Live AR cues warn on clipping screen and backlit face', () {
      const tele = LiveTelemetry(
        avgLum: 110,
        highlightClipPct: 5.5,
        brightBlob: true,
        faceBgDelta: 60,
        faces: [
          DetectedFace(
            left: 0.35, top: 0.03, right: 0.65, bottom: 0.55,
            headroomPct: 3.0, eyeLinePct: 21.0, tiltZ: 0, yawY: 0,
            smile: 0.5, faceLum: 50, trackingId: 1,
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

    test('Low-light budget indoor scene stays clean with 50Hz shutter and clamped ISO', () {
      const caps = CameraCapabilities(
        hardwareLevel: 'LIMITED',
        deviceTier: 'STANDARD',
        supportsManualSensor: true,
        minIso: 100,
        maxIso: 1600,
        supportedFps: [24, 30, 60],
      );
      const tele = LiveTelemetry(
        avgLum: 38, p95Lum: 95, p99Lum: 120,
        highlightClipPct: 0.0, brightBlob: false, estimatedKelvin: 3400,
      );
      final tuned = ai.buildAutoCinemaSettings(
        telemetry: tele,
        capabilities: caps,
        current: baseSettings.copyWith(fps: 60),
        india50HzGrid: true,
      );
      expect(tuned.shutterLabel, equals('1/100s'));
      expect(tuned.exposureCompensationEv, equals(0.0));
      expect(tuned.iso, inInclusiveRange(100, 1600));
    });

    test('Universal Horizon Level reads 0° in ALL 4 orientations and detects flat-lay', () {
      // Portrait upright level
      expect(ai.computeHorizonRollDeg(ax: 0, ay: 9.8, az: 0)!.abs(), lessThan(0.5));
      // Upside-down portrait level
      expect(ai.computeHorizonRollDeg(ax: 0, ay: -9.8, az: 0)!.abs(), lessThan(0.5));
      // Landscape Left level (previously stuck at +45°!)
      expect(ai.computeHorizonRollDeg(ax: 9.8, ay: 0, az: 0)!.abs(), lessThan(0.5));
      // Landscape Right level (previously stuck at -45°!)
      expect(ai.computeHorizonRollDeg(ax: -9.8, ay: 0, az: 0)!.abs(), lessThan(0.5));
      // Landscape slight tilt (~10°)
      final tilted = ai.computeHorizonRollDeg(ax: 9.6, ay: 1.7, az: 0)!;
      expect(tilted, inInclusiveRange(8.0, 12.0));
      // Flat-lay overhead desk shot
      expect(ai.computeHorizonRollDeg(ax: 0.2, ay: 0.1, az: 9.8), isNull);
    });

    test('Smart Light-Change Detector rescues video when room light flips ON mid-recording', () {
      // Steady dark room — must NOT unlock
      expect(
        ai.detectLightChangeRebalance(
          lockedBaselineLum: 55,
          current: const LiveTelemetry(avgLum: 62, highlightClipPct: 1.0),
        ),
        isNull,
      );
      // Room tubelight suddenly flips ON (huge jump + blowout!) — must rescue to -0.7 EV
      final rescueEv = ai.detectLightChangeRebalance(
        lockedBaselineLum: 52,
        current: const LiveTelemetry(avgLum: 215, highlightClipPct: 38.0),
      );
      expect(rescueEv, equals(-0.7));

      // Room light flips OFF suddenly (bright -> pitch dark) — must rescue to 0.0 EV
      final darkRescueEv = ai.detectLightChangeRebalance(
        lockedBaselineLum: 120,
        current: const LiveTelemetry(avgLum: 35, highlightClipPct: 0.0),
      );
      expect(darkRescueEv, equals(0.0));
    });
  });
}
