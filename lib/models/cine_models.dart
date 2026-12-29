import 'dart:typed_data';

enum ScoutAngle {
  subject('Subject View', 'Point at your main subject or where you will stand'),
  lightSource('Light Source', 'Point toward the main window, sun, or indoor light'),
  background('Background', 'Point at what will be behind your subject'),
  wideScene('Wide Surroundings', 'Step back and show the full location / room');

  final String title;
  final String instruction;
  const ScoutAngle(this.title, this.instruction);
}

enum ShootStyle {
  cinematic24('Cinematic 24fps', 24, 'Film-like motion blur, dramatic look'),
  smooth30('Clean Reel 30fps', 30, 'Crisp YouTube Shorts / Reels standard'),
  slowMo60('B-Roll Slow-Mo 60fps', 60, 'Silky 2.5x slow motion for travel & outfits');

  final String label;
  final int fps;
  final String subtitle;
  const ShootStyle(this.label, this.fps, this.subtitle);
}

class ScoutFrame {
  final ScoutAngle angle;
  final Uint8List jpegBytes;
  final DateTime capturedAt;

  ScoutFrame({
    required this.angle,
    required this.jpegBytes,
    DateTime? capturedAt,
  }) : capturedAt = capturedAt ?? DateTime.now();
}

class ProCameraSettings {
  final int fps;
  final String shutterLabel; // e.g. "1/50s"
  final int shutterNs; // nanoseconds for Android Camera2 SENSOR_EXPOSURE_TIME
  final int iso;
  final int whiteBalanceKelvin;
  final double exposureCompensationEv;
  final String lensRecommendation; // "1x Main (26mm)", "0.5x Ultra-Wide", "2x Tele"
  final String focusMode; // "AF-Lock on Subject", "Manual Peak"
  final String colorProfile; // "Cinema Warm", "Teal & Orange", "Natural Flat"
  final bool antiFlicker50Hz;

  const ProCameraSettings({
    required this.fps,
    required this.shutterLabel,
    required this.shutterNs,
    required this.iso,
    required this.whiteBalanceKelvin,
    required this.exposureCompensationEv,
    required this.lensRecommendation,
    required this.focusMode,
    required this.colorProfile,
    this.antiFlicker50Hz = true,
  });

  ProCameraSettings copyWith({
    int? fps,
    String? shutterLabel,
    int? shutterNs,
    int? iso,
    int? whiteBalanceKelvin,
    double? exposureCompensationEv,
    String? lensRecommendation,
    String? focusMode,
    String? colorProfile,
    bool? antiFlicker50Hz,
  }) {
    return ProCameraSettings(
      fps: fps ?? this.fps,
      shutterLabel: shutterLabel ?? this.shutterLabel,
      shutterNs: shutterNs ?? this.shutterNs,
      iso: iso ?? this.iso,
      whiteBalanceKelvin: whiteBalanceKelvin ?? this.whiteBalanceKelvin,
      exposureCompensationEv:
          exposureCompensationEv ?? this.exposureCompensationEv,
      lensRecommendation: lensRecommendation ?? this.lensRecommendation,
      focusMode: focusMode ?? this.focusMode,
      colorProfile: colorProfile ?? this.colorProfile,
      antiFlicker50Hz: antiFlicker50Hz ?? this.antiFlicker50Hz,
    );
  }

  Map<String, dynamic> toNativeMap() => {
        'fps': fps,
        'shutterNs': shutterNs,
        'iso': iso,
        'whiteBalanceKelvin': whiteBalanceKelvin,
        'exposureCompensationEv': exposureCompensationEv,
        'antiFlicker50Hz': antiFlicker50Hz,
      };
}

class DirectorTrick {
  final String category; // "Where to Shoot", "Camera Angle", "Movement", "Lighting Trick", "Pro Hack"
  final String title;
  final String detail;

  const DirectorTrick({
    required this.category,
    required this.title,
    required this.detail,
  });
}

class FrameMetrics {
  final double avgLuminance; // 0..255
  final double contrastStdDev;
  final double highlightClipPct; // 0..100
  final double shadowClipPct; // 0..100
  final int estimatedKelvin;
  final double edgeClutterScore; // 0..100
  final String brightestQuadrant; // "Left", "Right", "Top", "Center"
  final double leftLum;
  final double rightLum;

  const FrameMetrics({
    required this.avgLuminance,
    required this.contrastStdDev,
    required this.highlightClipPct,
    required this.shadowClipPct,
    required this.estimatedKelvin,
    required this.edgeClutterScore,
    required this.brightestQuadrant,
    required this.leftLum,
    required this.rightLum,
  });
}

class ScenePlan {
  final String engineUsed; // "100% Offline Inbuilt AI" or "Hybrid AI (Offline + Gemini Vision)"
  final String sceneType; // e.g. "Indoor Window Light", "Bright Outdoor Sun", "Low-Light Night"
  final int cinemaScore; // 0..100 readiness score
  final String headlineAdvice;
  final ProCameraSettings settings;
  final List<DirectorTrick> tricks;
  final FrameMetrics? subjectMetrics;

  const ScenePlan({
    required this.engineUsed,
    required this.sceneType,
    required this.cinemaScore,
    required this.headlineAdvice,
    required this.settings,
    required this.tricks,
    this.subjectMetrics,
  });
}
