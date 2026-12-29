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
  cinematic24('24 FPS', 'Cinematic 24fps', 24, 'Film-like motion blur, dramatic look'),
  smooth30('30 FPS', 'Clean Reel 30fps', 30, 'Crisp Reels / YouTube Shorts standard'),
  slowMo60('60 FPS', 'Slow-Mo 60fps', 60, 'Silky 2.5x slow motion for B-roll');

  final String shortLabel;
  final String label;
  final int fps;
  final String subtitle;
  const ShootStyle(this.shortLabel, this.label, this.fps, this.subtitle);
}

enum AudioCaptureMode {
  studio('studio', 'Studio Stereo', '48kHz 256kbps stereo (auto fallback)'),
  voice('voice', 'Voice / Vlog', 'Clean denoised speech for talking head'),
  raw('raw', 'Raw Mic', 'Unprocessed mic signal (where supported)'),
  mute('mute', 'Muted', 'Video only — no audio track');

  final String nativeKey;
  final String label;
  final String subtitle;
  const AudioCaptureMode(this.nativeKey, this.label, this.subtitle);
}

/// Evaluation result for a single classical cinematography rule.
class CinemaRuleResult {
  final String id;
  final String name;
  final bool passed;
  final String tip;
  final String spokenTip;
  final int priority; // Higher = more urgent to fix

  const CinemaRuleResult({
    required this.id,
    required this.name,
    required this.passed,
    required this.tip,
    required this.spokenTip,
    this.priority = 1,
  });
}

/// One-tap Shot Intent so the AI instantly optimizes exposure, FPS, LUT & coaching
/// for what the user is actually filming.
enum ShotIntent {
  auto('AUTO', 'Smart Auto', 'AI auto-detects scene & picks best settings'),
  person('PERSON', 'Portrait / Vlog', 'Skin-safe exposure, eye-line & face AF'),
  desk('DESK', 'Product / Tech', 'Screen-safe EV, crisp text & zero glare'),
  broll('B-ROLL', 'Travel / B-Roll', 'Silky 60fps slow-mo & parallax moves'),
  night('NIGHT', 'Night / Low-Light', 'Cleanest 24fps light gathering & steady cues');

  final String shortLabel;
  final String fullLabel;
  final String subtitle;
  const ShotIntent(this.shortLabel, this.fullLabel, this.subtitle);
}

/// 9 real-world cinema scenes classified 100% offline by OfflineCineAI v3.0.
enum CinemaSceneType {
  talkingHeadPortrait('Talking Head / Portrait'),
  backlitPortrait('Backlit Portrait'),
  deskTechScreen('Desk / Screen / Tech'),
  goldenHourOutdoor('Golden Hour / Warm Outdoor'),
  harshDaylightOutdoor('Bright Outdoor Daylight'),
  nightNeonLowLight('Night / Low-Light'),
  warmCozyIndoor('Warm Cozy Indoor'),
  movingAction('Moving / Action Shot'),
  cleanMinimalBroll('Balanced Indoor / B-Roll');

  final String label;
  const CinemaSceneType(this.label);
}

/// Instant post-recording "Dailies" report scored from real live telemetry sampled during the take.
class TakeReport {
  final int score; // 0..100
  final String verdict; // "PRO TAKE!" | "GOOD TAKE" | "NEEDS TWEAK"
  final int durationSec;
  final int stabilityPct; // 0..100
  final int sharpnessPct; // 0..100
  final double highlightClipAvg;
  final double horizonErrAvg;
  final String tip;
  final double suggestedEvDelta; // e.g. -0.3 or +0.3 or 0.0
  final bool suggestLock;

  const TakeReport({
    required this.score,
    required this.verdict,
    required this.durationSec,
    required this.stabilityPct,
    required this.sharpnessPct,
    required this.highlightClipAvg,
    required this.horizonErrAvg,
    required this.tip,
    this.suggestedEvDelta = 0.0,
    this.suggestLock = false,
  });
}

/// Sample captured every ~0.5s during active video recording for Take Scoring.
class RecordingSample {
  final double highlightClipPct;
  final double shadowClipPct;
  final double avgLum;
  final double focusSharpness;
  final double tiltDegAbs;
  final double shakeRate; // rad/s magnitude from gyroscope

  const RecordingSample({
    required this.highlightClipPct,
    required this.shadowClipPct,
    required this.avgLum,
    required this.focusSharpness,
    required this.tiltDegAbs,
    required this.shakeRate,
  });
}

enum DirectorLanguage {
  english('English', 'en-IN', 'EN'),
  hindi('Hindi (हिन्दी)', 'hi-IN', 'HI'),
  punjabi('Punjabi (ਪੰਜਾਬੀ)', 'pa-IN', 'PA');

  final String label;
  final String locale;
  final String code;
  const DirectorLanguage(this.label, this.locale, this.code);
}

/// Real-time preview LUT color matrices (applied non-destructively to viewfinder via GPU ColorFiltered).
enum CineLut {
  natural('Rec.709', 'Natural Rec.709', <double>[
    1, 0, 0, 0, 0,
    0, 1, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, 1, 0,
  ]),
  tealOrange('Teal&Org', 'Teal & Orange', <double>[
    1.16, 0.04, -0.08, 0, 6,
    -0.02, 1.02, 0.05, 0, 0,
    -0.14, 0.10, 1.18, 0, -4,
    0, 0, 0, 1, 0,
  ]),
  warmFilm('Warm', 'Warm Film', <double>[
    1.14, 0.06, -0.04, 0, 8,
    0.02, 1.03, -0.02, 0, 2,
    -0.08, -0.04, 0.90, 0, -4,
    0, 0, 0, 1, 0,
  ]),
  moody('Moody', 'Moody Cinema', <double>[
    0.94, 0.04, -0.04, 0, -8,
    0.02, 0.96, 0.02, 0, -6,
    -0.04, 0.06, 1.04, 0, -2,
    0, 0, 0, 1, 0,
  ]),
  kodak('Kodak', 'Vintage 2383', <double>[
    1.12, 0.08, 0.00, 0, 4,
    0.02, 1.04, 0.02, 0, 4,
    -0.06, 0.04, 0.88, 0, 8,
    0, 0, 0, 1, 0,
  ]);

  final String shortName;
  final String fullName;
  final List<double> matrix;
  const CineLut(this.shortName, this.fullName, this.matrix);
}

class LensOption {
  final String cameraId;
  final String facing; // "back" | "front"
  final String role; // "0.5x" | "1x" | "2x" | "front"
  final int eqFocalMm;
  final double minZoom;
  final double maxZoom;

  const LensOption({
    required this.cameraId,
    required this.facing,
    required this.role,
    required this.eqFocalMm,
    required this.minZoom,
    required this.maxZoom,
  });

  factory LensOption.fromMap(Map<dynamic, dynamic> m) => LensOption(
        cameraId: (m['cameraId'] ?? '0').toString(),
        facing: (m['facing'] ?? 'back').toString(),
        role: (m['role'] ?? '1x').toString(),
        eqFocalMm: (m['eqFocalMm'] as num?)?.toInt() ?? 26,
        minZoom: (m['minZoom'] as num?)?.toDouble() ?? 1.0,
        maxZoom: (m['maxZoom'] as num?)?.toDouble() ?? 4.0,
      );
}

class CameraCapabilities {
  final String hardwareLevel;
  final String deviceTier; // "PRO" | "STANDARD" | "LITE"
  final bool supportsManualSensor;
  final bool supportsManualPostProc;
  final bool supportsAwbLock;
  final bool supportsAeLock;
  final int minIso;
  final int maxIso;
  final int minExposureNs;
  final int maxExposureNs;
  final double minFocusDistance;
  final List<int> supportedFps;
  final bool supports4k;
  final double minZoom;
  final double maxZoom;
  final List<LensOption> lenses;

  const CameraCapabilities({
    this.hardwareLevel = 'STANDARD',
    this.deviceTier = 'STANDARD',
    this.supportsManualSensor = false,
    this.supportsManualPostProc = false,
    this.supportsAwbLock = false,
    this.supportsAeLock = false,
    this.minIso = 50,
    this.maxIso = 3200,
    this.minExposureNs = 100000,
    this.maxExposureNs = 100000000,
    this.minFocusDistance = 0.0,
    this.supportedFps = const [24, 30],
    this.supports4k = false,
    this.minZoom = 1.0,
    this.maxZoom = 4.0,
    this.lenses = const [],
  });

  factory CameraCapabilities.fromMap(Map<dynamic, dynamic> m) {
    final rawFps = (m['supportedFps'] as List<dynamic>?)
            ?.map((e) => (e as num).toInt())
            .toList() ??
        [24, 30];
    final rawLenses = (m['lenses'] as List<dynamic>?)
            ?.whereType<Map<dynamic, dynamic>>()
            .map(LensOption.fromMap)
            .toList() ??
        [];
    return CameraCapabilities(
      hardwareLevel: (m['hardwareLevel'] ?? 'STANDARD').toString(),
      deviceTier: (m['deviceTier'] ?? 'STANDARD').toString(),
      supportsManualSensor: m['supportsManualSensor'] == true,
      supportsManualPostProc: m['supportsManualPostProc'] == true,
      supportsAwbLock: m['supportsAwbLock'] == true,
      supportsAeLock: m['supportsAeLock'] == true,
      minIso: (m['minIso'] as num?)?.toInt() ?? 50,
      maxIso: (m['maxIso'] as num?)?.toInt() ?? 3200,
      minExposureNs: (m['minExposureNs'] as num?)?.toInt() ?? 100000,
      maxExposureNs: (m['maxExposureNs'] as num?)?.toInt() ?? 100000000,
      minFocusDistance: (m['minFocusDistance'] as num?)?.toDouble() ?? 0.0,
      supportedFps: rawFps.isNotEmpty ? rawFps : [24, 30],
      supports4k: m['supports4k'] == true,
      minZoom: (m['minZoom'] as num?)?.toDouble() ?? 1.0,
      maxZoom: (m['maxZoom'] as num?)?.toDouble() ?? 4.0,
      lenses: rawLenses,
    );
  }
}

class DetectedFace {
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double headroomPct;
  final double eyeLinePct;
  final double tiltZ;
  final double yawY;
  final double smile;
  final double faceLum;
  final int trackingId;

  const DetectedFace({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.headroomPct,
    required this.eyeLinePct,
    required this.tiltZ,
    required this.yawY,
    required this.smile,
    required this.faceLum,
    required this.trackingId,
  });

  double get centerX => (left + right) * 0.5;
  double get centerY => (top + bottom) * 0.5;
  double get heightFrac => (bottom - top).clamp(0.0, 1.0);

  factory DetectedFace.fromMap(Map<dynamic, dynamic> m) => DetectedFace(
        left: (m['left'] as num?)?.toDouble() ?? 0.3,
        top: (m['top'] as num?)?.toDouble() ?? 0.2,
        right: (m['right'] as num?)?.toDouble() ?? 0.7,
        bottom: (m['bottom'] as num?)?.toDouble() ?? 0.7,
        headroomPct: (m['headroomPct'] as num?)?.toDouble() ?? 20.0,
        eyeLinePct: (m['eyeLinePct'] as num?)?.toDouble() ?? 33.0,
        tiltZ: (m['tiltZ'] as num?)?.toDouble() ?? 0.0,
        yawY: (m['yawY'] as num?)?.toDouble() ?? 0.0,
        smile: (m['smile'] as num?)?.toDouble() ?? -1.0,
        faceLum: (m['faceLum'] as num?)?.toDouble() ?? 120.0,
        trackingId: (m['trackingId'] as num?)?.toInt() ?? -1,
      );
}

class LiveTelemetry {
  final double avgLum;
  final double p95Lum;
  final double p99Lum;
  final bool brightBlob;
  final double suggestedEv;
  final double contrast;
  final double highlightClipPct;
  final double shadowClipPct;
  final int estimatedKelvin;
  final double edgeClutterScore;
  final double focusSharpness;
  final String brightestQuadrant;
  final double leftLum;
  final double rightLum;
  final double topLum;
  final double bottomLum;
  final double centerLum;
  final double faceBgDelta;
  final List<double> lumaHist;
  final List<double> rHist;
  final List<double> gHist;
  final List<double> bHist;
  final List<int> zebraGrid;
  final List<int> peakingGrid;
  final int gridW;
  final int gridH;
  final List<DetectedFace> faces;
  final bool headphonesConnected;
  final bool bluetoothConnected;
  final bool externalMicConnected;
  final String activeMicLabel;
  final double audioPeak; // 0..1 normalized live VU level
  final double audioDb; // -60..0 dBFS

  const LiveTelemetry({
    this.avgLum = 120,
    this.p95Lum = 185,
    this.p99Lum = 210,
    this.brightBlob = false,
    this.suggestedEv = -0.3,
    this.contrast = 40,
    this.highlightClipPct = 0,
    this.shadowClipPct = 0,
    this.estimatedKelvin = 5200,
    this.edgeClutterScore = 25,
    this.focusSharpness = 35,
    this.brightestQuadrant = 'Center',
    this.leftLum = 120,
    this.rightLum = 120,
    this.topLum = 120,
    this.bottomLum = 120,
    this.centerLum = 120,
    this.faceBgDelta = 0,
    this.lumaHist = const [],
    this.rHist = const [],
    this.gHist = const [],
    this.bHist = const [],
    this.zebraGrid = const [],
    this.peakingGrid = const [],
    this.gridW = 24,
    this.gridH = 16,
    this.faces = const [],
    this.headphonesConnected = false,
    this.bluetoothConnected = false,
    this.externalMicConnected = false,
    this.activeMicLabel = 'INT MIC',
    this.audioPeak = 0.0,
    this.audioDb = -60.0,
  });

  factory LiveTelemetry.fromMap(Map<dynamic, dynamic> m) {
    List<double> toDoubleList(dynamic raw) {
      if (raw is List) return raw.map((e) => (e as num).toDouble()).toList();
      return const [];
    }

    List<int> toIntList(dynamic raw) {
      if (raw is List) return raw.map((e) => (e as num).toInt()).toList();
      return const [];
    }

    final rawFaces = (m['faces'] as List<dynamic>?)
            ?.whereType<Map<dynamic, dynamic>>()
            .map(DetectedFace.fromMap)
            .toList() ??
        const [];

    return LiveTelemetry(
      avgLum: (m['avgLum'] as num?)?.toDouble() ?? 120,
      p95Lum: (m['p95Lum'] as num?)?.toDouble() ?? 185,
      p99Lum: (m['p99Lum'] as num?)?.toDouble() ?? 210,
      brightBlob: m['brightBlob'] == true,
      suggestedEv: (m['suggestedEv'] as num?)?.toDouble() ?? -0.3,
      contrast: (m['contrast'] as num?)?.toDouble() ?? 40,
      highlightClipPct: (m['highlightClipPct'] as num?)?.toDouble() ?? 0,
      shadowClipPct: (m['shadowClipPct'] as num?)?.toDouble() ?? 0,
      estimatedKelvin: (m['estimatedKelvin'] as num?)?.toInt() ?? 5200,
      edgeClutterScore: (m['edgeClutterScore'] as num?)?.toDouble() ?? 25,
      focusSharpness: (m['focusSharpness'] as num?)?.toDouble() ?? 35,
      brightestQuadrant: (m['brightestQuadrant'] ?? 'Center').toString(),
      leftLum: (m['leftLum'] as num?)?.toDouble() ?? 120,
      rightLum: (m['rightLum'] as num?)?.toDouble() ?? 120,
      topLum: (m['topLum'] as num?)?.toDouble() ?? 120,
      bottomLum: (m['bottomLum'] as num?)?.toDouble() ?? 120,
      centerLum: (m['centerLum'] as num?)?.toDouble() ?? 120,
      faceBgDelta: (m['faceBgDelta'] as num?)?.toDouble() ?? 0,
      lumaHist: toDoubleList(m['lumaHist']),
      rHist: toDoubleList(m['rHist']),
      gHist: toDoubleList(m['gHist']),
      bHist: toDoubleList(m['bHist']),
      zebraGrid: toIntList(m['zebraGrid']),
      peakingGrid: toIntList(m['peakingGrid']),
      gridW: (m['gridW'] as num?)?.toInt() ?? 24,
      gridH: (m['gridH'] as num?)?.toInt() ?? 16,
      faces: rawFaces,
      headphonesConnected: m['headphonesConnected'] == true,
      bluetoothConnected: m['bluetoothConnected'] == true,
      externalMicConnected: m['externalMicConnected'] == true,
      activeMicLabel: (m['activeMicLabel'] ?? 'INT MIC').toString(),
      audioPeak: (m['audioPeak'] as num?)?.toDouble() ?? 0.0,
      audioDb: (m['audioDb'] as num?)?.toDouble() ?? -60.0,
    );
  }

  FrameMetrics toFrameMetrics() => FrameMetrics(
        avgLuminance: avgLum,
        contrastStdDev: contrast,
        highlightClipPct: highlightClipPct,
        shadowClipPct: shadowClipPct,
        estimatedKelvin: estimatedKelvin,
        edgeClutterScore: edgeClutterScore,
        brightestQuadrant: brightestQuadrant,
        leftLum: leftLum,
        rightLum: rightLum,
      );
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

class PanSample {
  final double yawDeg; // 0..360° relative to scout start
  final FrameMetrics metrics;
  final Uint8List? jpegBytes;
  final int faceCount;
  final double primaryFaceLum;
  final DateTime timestamp;

  PanSample({
    required this.yawDeg,
    required this.metrics,
    this.jpegBytes,
    this.faceCount = 0,
    this.primaryFaceLum = -1,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();
}

class SurroundingsMap {
  final int sampleCount;
  final double sweepCoverageDeg;
  final double keyLightYawDeg;
  final double cleanestBgYawDeg;
  final double recommendedCameraYawDeg;
  final double maxLuminance;
  final double minLuminance;
  final double avgClutter;
  final bool hasFaceDetected;
  final List<double> sectorLuminance; // 12 sectors (30° each)
  final List<double> sectorClutter; // 12 sectors (30° each)

  const SurroundingsMap({
    required this.sampleCount,
    required this.sweepCoverageDeg,
    required this.keyLightYawDeg,
    required this.cleanestBgYawDeg,
    required this.recommendedCameraYawDeg,
    required this.maxLuminance,
    required this.minLuminance,
    required this.avgClutter,
    required this.hasFaceDetected,
    required this.sectorLuminance,
    required this.sectorClutter,
  });
}

class ProCameraSettings {
  final bool manualMode;
  final int fps;
  final String shutterLabel; // e.g. "1/50s"
  final int shutterNs;
  final int iso;
  final String wbMode; // "auto" | "preset" | "manual"
  final bool rawSensorWb; // Opt-in ONLY on verified LEVEL_3 devices
  final int whiteBalanceKelvin;
  final double tint; // -50..+50
  final double exposureCompensationEv;
  final String afMode; // "auto" | "locked" | "manual"
  final double focusDistance; // 0.0 infinity .. 1.0 macro
  final bool aeLocked;
  final bool awbLocked;
  final bool torchOn;
  final bool stabilizationOn;
  final double zoomRatio;
  final String recordQuality; // "720p" | "1080p" | "4k"
  final CineLut lut;
  final String lensRecommendation;
  final String focusMode;
  final String colorProfile;
  final bool antiFlicker50Hz;

  const ProCameraSettings({
    this.manualMode = false,
    required this.fps,
    required this.shutterLabel,
    required this.shutterNs,
    required this.iso,
    this.wbMode = 'auto',
    this.rawSensorWb = false,
    required this.whiteBalanceKelvin,
    this.tint = 0.0,
    required this.exposureCompensationEv,
    this.afMode = 'auto',
    this.focusDistance = 0.0,
    this.aeLocked = false,
    this.awbLocked = false,
    this.torchOn = false,
    this.stabilizationOn = true,
    this.zoomRatio = 1.0,
    this.recordQuality = '1080p',
    this.lut = CineLut.natural,
    required this.lensRecommendation,
    required this.focusMode,
    required this.colorProfile,
    this.antiFlicker50Hz = true,
  });

  ProCameraSettings copyWith({
    bool? manualMode,
    int? fps,
    String? shutterLabel,
    int? shutterNs,
    int? iso,
    String? wbMode,
    bool? rawSensorWb,
    int? whiteBalanceKelvin,
    double? tint,
    double? exposureCompensationEv,
    String? afMode,
    double? focusDistance,
    bool? aeLocked,
    bool? awbLocked,
    bool? torchOn,
    bool? stabilizationOn,
    double? zoomRatio,
    String? recordQuality,
    CineLut? lut,
    String? lensRecommendation,
    String? focusMode,
    String? colorProfile,
    bool? antiFlicker50Hz,
  }) {
    return ProCameraSettings(
      manualMode: manualMode ?? this.manualMode,
      fps: fps ?? this.fps,
      shutterLabel: shutterLabel ?? this.shutterLabel,
      shutterNs: shutterNs ?? this.shutterNs,
      iso: iso ?? this.iso,
      wbMode: wbMode ?? this.wbMode,
      rawSensorWb: rawSensorWb ?? this.rawSensorWb,
      whiteBalanceKelvin: whiteBalanceKelvin ?? this.whiteBalanceKelvin,
      tint: tint ?? this.tint,
      exposureCompensationEv:
          exposureCompensationEv ?? this.exposureCompensationEv,
      afMode: afMode ?? this.afMode,
      focusDistance: focusDistance ?? this.focusDistance,
      aeLocked: aeLocked ?? this.aeLocked,
      awbLocked: awbLocked ?? this.awbLocked,
      torchOn: torchOn ?? this.torchOn,
      stabilizationOn: stabilizationOn ?? this.stabilizationOn,
      zoomRatio: zoomRatio ?? this.zoomRatio,
      recordQuality: recordQuality ?? this.recordQuality,
      lut: lut ?? this.lut,
      lensRecommendation: lensRecommendation ?? this.lensRecommendation,
      focusMode: focusMode ?? this.focusMode,
      colorProfile: colorProfile ?? this.colorProfile,
      antiFlicker50Hz: antiFlicker50Hz ?? this.antiFlicker50Hz,
    );
  }

  Map<String, dynamic> toNativeMap() => {
        'manualMode': manualMode,
        'fps': fps,
        'shutterNs': shutterNs,
        'iso': iso,
        'wbMode': wbMode,
        'rawSensorWb': rawSensorWb,
        'whiteBalanceKelvin': whiteBalanceKelvin,
        'tint': tint,
        'exposureCompensationEv': exposureCompensationEv,
        'afMode': afMode,
        'focusDistance': focusDistance,
        'aeLocked': aeLocked,
        'awbLocked': awbLocked,
        'antiFlicker50Hz': antiFlicker50Hz,
        'torchOn': torchOn,
        'stabilizationOn': stabilizationOn,
        'zoomRatio': zoomRatio,
        'recordQuality': recordQuality,
      };
}

class DirectorTrick {
  final String category;
  final String title;
  final String detail;

  const DirectorTrick({
    required this.category,
    required this.title,
    required this.detail,
  });
}

class DirectorCue {
  final String message;
  final String severity; // "ok" | "warn" | "alert"
  final String direction; // "none" | "left" | "right" | "up" | "down"

  const DirectorCue({
    required this.message,
    this.severity = 'warn',
    this.direction = 'none',
  });
}

class FrameMetrics {
  final double avgLuminance;
  final double contrastStdDev;
  final double highlightClipPct;
  final double shadowClipPct;
  final int estimatedKelvin;
  final double edgeClutterScore;
  final String brightestQuadrant;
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
  final String engineUsed;
  final String sceneType;
  final int cinemaScore;
  final String headlineAdvice;
  final String voiceSummary;
  final ProCameraSettings settings;
  final List<DirectorTrick> tricks;
  final FrameMetrics? subjectMetrics;
  final SurroundingsMap? surroundingsMap;

  const ScenePlan({
    required this.engineUsed,
    required this.sceneType,
    required this.cinemaScore,
    required this.headlineAdvice,
    this.voiceSummary = '',
    required this.settings,
    required this.tricks,
    this.subjectMetrics,
    this.surroundingsMap,
  });
}

class RecordedClip {
  final String name;
  final String path;
  final String galleryUri;
  final int durationSec;
  final double sizeMb;
  final int fps;
  final String resolution;

  const RecordedClip({
    required this.name,
    required this.path,
    required this.galleryUri,
    required this.durationSec,
    required this.sizeMb,
    required this.fps,
    required this.resolution,
  });

  factory RecordedClip.fromMap(Map<dynamic, dynamic> m) => RecordedClip(
        name: (m['name'] ?? 'clip.mp4').toString(),
        path: (m['path'] ?? '').toString(),
        galleryUri: (m['galleryUri'] ?? '').toString(),
        durationSec: (m['durationSec'] as num?)?.toInt() ?? 0,
        sizeMb: (m['sizeMb'] as num?)?.toDouble() ?? 0.0,
        fps: (m['fps'] as num?)?.toInt() ?? 24,
        resolution: (m['resolution'] ?? '1920x1080').toString(),
      );
}
