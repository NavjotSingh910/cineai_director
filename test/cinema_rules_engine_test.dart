import 'package:flutter_test/flutter_test.dart';
import 'package:cineai_director/engine/cinema_rules_engine.dart';
import 'package:cineai_director/models/cine_models.dart';

void main() {
  final engine = CinemaRulesEngine();

  const goodSettings = ProCameraSettings(
    fps: 24,
    shutterLabel: '1/50s',
    shutterNs: 20000000,
    iso: 100,
    whiteBalanceKelvin: 5200,
    exposureCompensationEv: -0.3,
    lensRecommendation: '1x Main',
    focusMode: 'AF',
    colorProfile: 'Natural',
    antiFlicker50Hz: true,
  );

  group('CinemaRulesEngine (10 Classic DOP Rules)', () {
    test('Passes all 10 rules on an ideal portrait frame', () {
      const tele = LiveTelemetry(
        avgLum: 118,
        highlightClipPct: 1.0,
        brightBlob: false,
        edgeClutterScore: 28,
        leftLum: 140,
        rightLum: 105,
        faceBgDelta: 12,
        audioPeak: 0.45,
        audioDb: -12,
        faces: [
          DetectedFace(
            left: 0.25,
            top: 0.14,
            right: 0.52,
            bottom: 0.60,
            headroomPct: 14,
            eyeLinePct: 30,
            tiltZ: 0,
            yawY: -18, // Looking right, positioned on left third -> great lead room!
            smile: 0.6,
            faceLum: 118,
            trackingId: 1,
          ),
        ],
      );

      final rules = engine.evaluateAll(
        telemetry: tele,
        settings: goodSettings,
        tiltDegrees: 0.8,
        isFlatLay: false,
        activeLens: '1x',
        language: DirectorLanguage.english,
        useHindiFallbackForPunjabi: false,
      );

      expect(rules.length, equals(10));
      expect(engine.computeRuleScore(rules), equals(100));
      expect(engine.pickTopPriorityIssue(rules), isNull);
    });

    test('Catches Lead Room violation, 0.5x face distortion, audio clip & uses Hindi fallback for Punjabi', () {
      const tele = LiveTelemetry(
        avgLum: 115,
        highlightClipPct: 0.5,
        edgeClutterScore: 30,
        audioPeak: 0.97,
        audioDb: -0.5,
        faces: [
          DetectedFace(
            left: 0.65,
            top: 0.15,
            right: 0.92,
            bottom: 0.68,
            headroomPct: 15,
            eyeLinePct: 33,
            tiltZ: 0,
            yawY: -22, // Facing right while stuck on right edge -> bad lead room!
            smile: 0.3,
            faceLum: 115,
            trackingId: 1,
          ),
        ],
      );

      final rules = engine.evaluateAll(
        telemetry: tele,
        settings: goodSettings,
        tiltDegrees: 0.5,
        isFlatLay: false,
        activeLens: '0.5x',
        language: DirectorLanguage.punjabi,
        useHindiFallbackForPunjabi: true,
      );

      final byId = {for (final r in rules) r.id: r};
      expect(byId['lead_room']!.passed, isFalse);
      expect(byId['lens_distortion']!.passed, isFalse);
      expect(byId['audio']!.passed, isFalse);
      // Should speak natural Hindi fallback when Punjabi pack is missing
      expect(byId['audio']!.spokenTip, contains('आवाज़'));
      expect(engine.pickTopPriorityIssue(rules), isNotNull);
    });

    test('Flat-lay mode passes horizon rule even at steep desk angle', () {
      const tele = LiveTelemetry(avgLum: 120, edgeClutterScore: 25);
      final rules = engine.evaluateAll(
        telemetry: tele,
        settings: goodSettings,
        tiltDegrees: 30.0,
        isFlatLay: true,
        activeLens: '1x',
        language: DirectorLanguage.english,
        useHindiFallbackForPunjabi: false,
      );
      final horizon = rules.firstWhere((r) => r.id == 'horizon');
      expect(horizon.passed, isTrue);
    });
  });
}
