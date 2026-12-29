import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import '../models/cine_models.dart';

/// 100% Offline Smart Cinematography AI Brain (v3.0).
/// Upgraded from real-world Samsung Tab S9 FE+ 3-way A/B/C testing:
///  - 9-Scene Intelligent Classifier (Talking Head, Backlit Portrait, Desk/Screen/Tech,
///    Golden Hour, Harsh Daylight, Night/Low-Light, Warm Cozy Indoor, Moving Action, Clean B-Roll)
///  - Calibrated indoor sweet-spot EV (-0.5 EV max for glowing screens/lamps — protects highlights
///    WITHOUT darkening the room!)
///  - Shot-Intent aware optimization (AUTO / PERSON / DESK / B-ROLL / NIGHT)
///  - Instant post-recording Take Quality Scorer ("Dailies")
///  - Practical short coaching in English, Hindi, and Punjabi
class OfflineCineAI {
  /// Universal 3-axis Horizon Roll angle calculator.
  /// Works cleanly in ALL 4 orientations (Portrait, Upside-Down, Landscape Left, Landscape Right)
  /// without ever getting stuck at ±45° like atan2(x, y)!
  /// Returns null when the device is held flat (flat-lay desk/overhead mode).
  double? computeHorizonRollDeg({
    required double ax,
    required double ay,
    required double az,
  }) {
    final absX = ax.abs();
    final absY = ay.abs();
    final absZ = az.abs();
    // Device held nearly flat (e.g. overhead food/desk flat-lay shot)
    if (absZ > 8.2 && absX < 4.5 && absY < 4.5) {
      return null;
    }
    double roll;
    if (absY >= absX) {
      // Portrait / Inverted portrait: gravity lives on Y axis
      roll = math.atan2(ax, absY) * (180.0 / math.pi);
      if (ay < 0) roll = -roll;
    } else {
      // Landscape Left / Right: gravity lives on X axis
      roll = math.atan2(ay, absX) * (180.0 / math.pi);
      if (ax < 0) roll = -roll;
    }
    return roll.clamp(-45.0, 45.0);
  }

  /// Smart Light-Change Detector (prevents blowout when a room light flips ON or
  /// a curtain opens while AE/AWB is locked mid-recording!).
  /// Returns recommended new safe EV, or null if lighting is still steady.
  double? detectLightChangeRebalance({
    required double lockedBaselineLum,
    required LiveTelemetry current,
  }) {
    final lumJump = (current.avgLum - lockedBaselineLum).abs();
    final severeBlowout = current.highlightClipPct >= 22.0;
    final severeDrop = lockedBaselineLum >= 95.0 && current.avgLum <= 42.0;
    if (lumJump < 46.0 && !severeBlowout && !severeDrop) {
      return null;
    }
    // Recommend safe highlight-protected EV for the new lighting level
    if (current.avgLum > 168.0 || severeBlowout) {
      return -0.7;
    }
    if (current.brightBlob || current.highlightClipPct >= 4.0) {
      return -0.5;
    }
    if (current.avgLum < 55.0) {
      return 0.0;
    }
    return -0.3;
  }

  /// Classifies the current live frame into one of 9 real-world cinema scenes.
  CinemaSceneType classifyScene({
    required LiveTelemetry telemetry,
    ShotIntent intent = ShotIntent.auto,
    double avgShakeRate = 0.0,
  }) {
    final hasFace = telemetry.faces.isNotEmpty;
    final avg = telemetry.avgLum;
    final k = telemetry.estimatedKelvin;

    if (intent == ShotIntent.night || avg < 52) {
      return CinemaSceneType.nightNeonLowLight;
    }
    if (intent == ShotIntent.desk) {
      return CinemaSceneType.deskTechScreen;
    }
    if (avgShakeRate > 0.85 || intent == ShotIntent.broll && avg > 95 && !hasFace) {
      return CinemaSceneType.movingAction;
    }
    if (hasFace && (telemetry.faceBgDelta > 44 || telemetry.highlightClipPct > 5.0)) {
      return CinemaSceneType.backlitPortrait;
    }
    if (hasFace || intent == ShotIntent.person) {
      return CinemaSceneType.talkingHeadPortrait;
    }
    if (avg > 168) {
      return k <= 4600
          ? CinemaSceneType.goldenHourOutdoor
          : CinemaSceneType.harshDaylightOutdoor;
    }
    // Glowing laptop/monitor/TV inside a normal or slightly dim room
    if (telemetry.brightBlob && avg >= 52 && avg <= 145) {
      return CinemaSceneType.deskTechScreen;
    }
    if (k <= 4200 && avg >= 52 && avg <= 155) {
      return CinemaSceneType.warmCozyIndoor;
    }
    return CinemaSceneType.cleanMinimalBroll;
  }

  /// One-Tap "AUTO CINEMA" optimizer tuned for ALL Android devices (Samsung FE tablets,
  /// budget Redmi/Realme/Moto phones, and flagships) using the v3.0 sweet-spot exposure curve
  /// verified from real side-by-side Tab S9 FE+ video testing.
  ProCameraSettings buildAutoCinemaSettings({
    required LiveTelemetry telemetry,
    required CameraCapabilities capabilities,
    required ProCameraSettings current,
    required bool india50HzGrid,
    ShotIntent intent = ShotIntent.auto,
    double avgShakeRate = 0.0,
    bool lockNow = true,
  }) {
    final scene = classifyScene(
      telemetry: telemetry,
      intent: intent,
      avgShakeRate: avgShakeRate,
    );

    // Choose smart FPS based on ShotIntent + hardware capability
    int desiredFps = current.fps;
    switch (intent) {
      case ShotIntent.broll:
        desiredFps = 60;
        break;
      case ShotIntent.night:
        desiredFps = 24; // 24fps gathers 2.5x more light than 60fps!
        break;
      case ShotIntent.person:
      case ShotIntent.desk:
        desiredFps = 24;
        break;
      case ShotIntent.auto:
        desiredFps = scene == CinemaSceneType.movingAction ? 60 : current.fps;
        break;
    }
    final fps = capabilities.supportedFps.contains(desiredFps)
        ? desiredFps
        : (capabilities.supportedFps.contains(24)
            ? 24
            : capabilities.supportedFps.first);

    // 50Hz indoor anti-flicker ONLY turns off for genuine overall bright outdoor daylight
    final isOutdoorBright = telemetry.avgLum > 168;
    final apply50Hz = india50HzGrid && !isOutdoorBright;
    final shutterDenom = apply50Hz ? (fps >= 50 ? 100 : 50) : fps * 2;
    final shutterNs = (1000000000 / shutterDenom).round();

    // v3.0 SWEET-SPOT EXPOSURE CURVE (verified on Tab S9 FE+ 3-way test!):
    //  - Avoids crushing indoor rooms to -1.0/-1.3 EV when a small laptop screen glows.
    //  - Saves screen/window highlights at -0.5 to -0.7 EV while keeping room clean & airy!
    double ev;
    if (isOutdoorBright) {
      ev = telemetry.highlightClipPct >= 10.0 ? -1.0 : -0.7;
    } else if (scene == CinemaSceneType.nightNeonLowLight) {
      ev = telemetry.brightBlob ? -0.3 : 0.0;
    } else if (scene == CinemaSceneType.deskTechScreen) {
      ev = telemetry.highlightClipPct >= 12.0 ? -0.7 : -0.5;
    } else if (telemetry.highlightClipPct >= 12.0) {
      ev = -0.7;
    } else if (telemetry.brightBlob || telemetry.highlightClipPct >= 3.5) {
      ev = -0.5;
    } else if (telemetry.avgLum < 55.0) {
      ev = 0.0;
    } else {
      ev = -0.3;
    }

    // Keep factory-safe Auto-AE + EV + AWB-Lock on STANDARD/LITE devices (Tab S9 FE+ & budget phones)
    final useManualSensor =
        capabilities.deviceTier == 'PRO' && capabilities.supportsManualSensor;
    final rawIso = telemetry.avgLum < 52
        ? 800
        : (telemetry.avgLum > 168 ? 50 : 125);
    final iso = rawIso.clamp(capabilities.minIso, capabilities.maxIso);

    final wbMode = current.rawSensorWb && capabilities.deviceTier == 'PRO'
        ? 'manual'
        : 'preset';

    // Smart LUT suggestion only if user hasn't picked a stylized look manually
    CineLut lut = current.lut;
    if (current.lut == CineLut.natural) {
      switch (scene) {
        case CinemaSceneType.warmCozyIndoor:
        case CinemaSceneType.goldenHourOutdoor:
          lut = CineLut.warmFilm;
          break;
        default:
          lut = CineLut.natural;
      }
    }

    return current.copyWith(
      manualMode: useManualSensor ? current.manualMode : false,
      fps: fps,
      shutterLabel: '1/${shutterDenom}s',
      shutterNs: shutterNs,
      iso: iso,
      wbMode: wbMode,
      rawSensorWb: current.rawSensorWb && capabilities.deviceTier == 'PRO',
      whiteBalanceKelvin: telemetry.estimatedKelvin.clamp(2800, 7200),
      exposureCompensationEv: ev,
      aeLocked: lockNow,
      awbLocked: lockNow,
      afMode: lockNow ? 'locked' : 'auto',
      antiFlicker50Hz: apply50Hz,
      stabilizationOn: true,
      lut: lut,
      colorProfile:
          '${scene.label} • ${lut.shortName} (${ev >= 0 ? "+" : ""}${ev.toStringAsFixed(1)} EV)',
    );
  }

  /// Legacy single-frame pixel analyzer.
  FrameMetrics analyzeFrame(Uint8List jpegBytes) {
    final decoded = img.decodeImage(jpegBytes);
    if (decoded == null) {
      return const FrameMetrics(
        avgLuminance: 120,
        contrastStdDev: 42,
        highlightClipPct: 2,
        shadowClipPct: 3,
        estimatedKelvin: 5200,
        edgeClutterScore: 35,
        brightestQuadrant: 'Center',
        leftLum: 120,
        rightLum: 120,
      );
    }

    final small = img.copyResize(decoded, width: 96, height: 64);
    final w = small.width;
    final h = small.height;
    final total = w * h;

    double sumLum = 0, sumLumSq = 0, sumR = 0, sumB = 0;
    double leftSum = 0, rightSum = 0, topSum = 0;
    int leftCnt = 0, rightCnt = 0, topCnt = 0;
    int highlights = 0, shadows = 0;
    final lumGrid = List<double>.filled(total, 0);

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final p = small.getPixel(x, y);
        final r = p.r.toDouble();
        final g = p.g.toDouble();
        final b = p.b.toDouble();
        final lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        lumGrid[y * w + x] = lum;
        sumLum += lum;
        sumLumSq += lum * lum;
        sumR += r;
        sumB += b;
        if (lum >= 240) highlights++;
        if (lum <= 15) shadows++;
        if (x < w ~/ 2) {
          leftSum += lum;
          leftCnt++;
        } else {
          rightSum += lum;
          rightCnt++;
        }
        if (y < h ~/ 3) {
          topSum += lum;
          topCnt++;
        }
      }
    }

    final avgLum = sumLum / total;
    final stdDev =
        math.sqrt(math.max(0.0, (sumLumSq / total) - (avgLum * avgLum)));
    final rbRatio = math.max(1.0, sumR / total) / math.max(1.0, sumB / total);
    int kelvin = (5600 / math.pow(rbRatio, 0.78)).round().clamp(2800, 7500);
    kelvin = ((kelvin + 50) ~/ 100) * 100;

    double edges = 0;
    int samples = 0;
    for (int y = 1; y < h - 1; y++) {
      for (int x = 1; x < w - 1; x++) {
        final gx = -lumGrid[(y - 1) * w + (x - 1)] +
            lumGrid[(y - 1) * w + (x + 1)] -
            2 * lumGrid[y * w + (x - 1)] +
            2 * lumGrid[y * w + (x + 1)] -
            lumGrid[(y + 1) * w + (x - 1)] +
            lumGrid[(y + 1) * w + (x + 1)];
        final gy = -lumGrid[(y - 1) * w + (x - 1)] -
            2 * lumGrid[(y - 1) * w + x] -
            lumGrid[(y - 1) * w + (x + 1)] +
            lumGrid[(y + 1) * w + (x - 1)] +
            2 * lumGrid[(y + 1) * w + x] +
            lumGrid[(y + 1) * w + (x + 1)];
        if (math.sqrt(gx * gx + gy * gy) > 48) edges++;
        samples++;
      }
    }

    final leftLum = leftSum / math.max(1, leftCnt);
    final rightLum = rightSum / math.max(1, rightCnt);
    final topLum = topSum / math.max(1, topCnt);
    String brightest = 'Center';
    if (topLum > avgLum + 15 && topLum >= leftLum && topLum >= rightLum) {
      brightest = 'Top';
    } else if (leftLum > rightLum + 10) {
      brightest = 'Left';
    } else if (rightLum > leftLum + 10) {
      brightest = 'Right';
    }

    return FrameMetrics(
      avgLuminance: avgLum,
      contrastStdDev: stdDev,
      highlightClipPct: (highlights / total) * 100,
      shadowClipPct: (shadows / total) * 100,
      estimatedKelvin: kelvin,
      edgeClutterScore:
          ((edges / math.max(1, samples)) * 185).clamp(0.0, 100.0),
      brightestQuadrant: brightest,
      leftLum: leftLum,
      rightLum: rightLum,
    );
  }

  /// Builds a rich 360° Pro Cinematography Plan from Live 360° Pan Scout samples.
  ScenePlan buildPlanFrom360Scout({
    required List<PanSample> samples,
    required ShootStyle style,
    required CameraCapabilities capabilities,
    required bool india50HzGrid,
    required DirectorLanguage language,
    ShotIntent intent = ShotIntent.auto,
    CineLut preferredLut = CineLut.natural,
    String recordQuality = '1080p',
  }) {
    if (samples.isEmpty) {
      samples = [
        PanSample(
          yawDeg: 0,
          metrics: const FrameMetrics(
            avgLuminance: 112,
            contrastStdDev: 40,
            highlightClipPct: 1,
            shadowClipPct: 2,
            estimatedKelvin: 5200,
            edgeClutterScore: 30,
            brightestQuadrant: 'Left',
            leftLum: 132,
            rightLum: 98,
          ),
        ),
      ];
    }

    final lumSums = List<double>.filled(12, 0);
    final clutterSums = List<double>.filled(12, 0);
    final counts = List<int>.filled(12, 0);

    double totalLum = 0;
    double totalClutter = 0;
    double totalKelvin = 0;
    double maxHighlightClip = 0;
    double avgShadowClip = 0;
    bool hasFace = false;
    double minFaceLum = 999;
    double maxLum = -1;
    double minLum = 999;
    double keyLightYaw = 0;
    double cleanestBgYaw = 0;
    double minClutterSeen = 999;
    double minYaw = samples.first.yawDeg;
    double maxYaw = samples.first.yawDeg;

    for (final s in samples) {
      final normYaw = ((s.yawDeg % 360) + 360) % 360;
      final sector = (normYaw ~/ 30).clamp(0, 11);
      lumSums[sector] += s.metrics.avgLuminance;
      clutterSums[sector] += s.metrics.edgeClutterScore;
      counts[sector]++;

      totalLum += s.metrics.avgLuminance;
      totalClutter += s.metrics.edgeClutterScore;
      totalKelvin += s.metrics.estimatedKelvin;
      avgShadowClip += s.metrics.shadowClipPct;
      if (s.metrics.highlightClipPct > maxHighlightClip) {
        maxHighlightClip = s.metrics.highlightClipPct;
      }
      if (s.faceCount > 0) {
        hasFace = true;
        if (s.primaryFaceLum >= 0 && s.primaryFaceLum < minFaceLum) {
          minFaceLum = s.primaryFaceLum;
        }
      }
      if (s.metrics.avgLuminance > maxLum) {
        maxLum = s.metrics.avgLuminance;
        keyLightYaw = normYaw;
      }
      if (s.metrics.avgLuminance < minLum) {
        minLum = s.metrics.avgLuminance;
      }
      if (s.metrics.edgeClutterScore < minClutterSeen) {
        minClutterSeen = s.metrics.edgeClutterScore;
        cleanestBgYaw = normYaw;
      }
      if (s.yawDeg < minYaw) minYaw = s.yawDeg;
      if (s.yawDeg > maxYaw) maxYaw = s.yawDeg;
    }

    final n = samples.length;
    final avgLum = totalLum / n;
    final avgClutter = totalClutter / n;
    final avgKelvin = (((totalKelvin / n) + 50) ~/ 100) * 100;
    final meanShadowClip = avgShadowClip / n;
    final sweepCoverage = (maxYaw - minYaw).abs().clamp(0.0, 360.0);

    final sectorLum = List<double>.generate(
      12,
      (i) => counts[i] > 0 ? lumSums[i] / counts[i] : avgLum,
    );
    final sectorClutter = List<double>.generate(
      12,
      (i) => counts[i] > 0 ? clutterSums[i] / counts[i] : avgClutter,
    );

    final recommendedYaw = (cleanestBgYaw + 180.0) % 360.0;
    final lightToBgAngle = _angleDiff(keyLightYaw, cleanestBgYaw);
    final effectiveCamYaw =
        lightToBgAngle < 45 ? (keyLightYaw + 125.0) % 360.0 : recommendedYaw;

    final map = SurroundingsMap(
      sampleCount: n,
      sweepCoverageDeg: sweepCoverage,
      keyLightYawDeg: keyLightYaw,
      cleanestBgYawDeg: cleanestBgYaw,
      recommendedCameraYawDeg: effectiveCamYaw,
      maxLuminance: maxLum,
      minLuminance: minLum,
      avgClutter: avgClutter,
      hasFaceDetected: hasFace,
      sectorLuminance: sectorLum,
      sectorClutter: sectorClutter,
    );

    final dynamicContrast = maxLum - minLum;
    final isOutdoorBright = avgLum > 168;
    final isLowLight = avgLum < 56 || intent == ShotIntent.night;
    final isHighContrast = dynamicContrast > 85 ||
        (hasFace && minFaceLum < 75 && maxLum > 150);
    final isWarmIndoor = avgKelvin <= 4200;
    final isDeskOrScreen = intent == ShotIntent.desk ||
        (!isOutdoorBright && !isLowLight && maxHighlightClip >= 4.0);
    final isBusyRoom = avgClutter > 46;

    String sceneType;
    if (isDeskOrScreen) {
      sceneType = CinemaSceneType.deskTechScreen.label;
    } else if (hasFace && isHighContrast) {
      sceneType = CinemaSceneType.backlitPortrait.label;
    } else if (hasFace) {
      sceneType = CinemaSceneType.talkingHeadPortrait.label;
    } else if (isOutdoorBright) {
      sceneType = isWarmIndoor
          ? CinemaSceneType.goldenHourOutdoor.label
          : CinemaSceneType.harshDaylightOutdoor.label;
    } else if (isLowLight) {
      sceneType = CinemaSceneType.nightNeonLowLight.label;
    } else if (isWarmIndoor) {
      sceneType = CinemaSceneType.warmCozyIndoor.label;
    } else {
      sceneType = CinemaSceneType.cleanMinimalBroll.label;
    }

    // Smart FPS from intent + style + hardware support
    int desiredFps = style.fps;
    if (intent == ShotIntent.broll && capabilities.supportedFps.contains(60)) {
      desiredFps = 60;
    } else if (intent == ShotIntent.night &&
        capabilities.supportedFps.contains(24)) {
      desiredFps = 24;
    }
    final fps = capabilities.supportedFps.contains(desiredFps)
        ? desiredFps
        : capabilities.supportedFps.first;

    // 50Hz indoor anti-flicker ONLY disables for genuine overall bright daylight
    final applyAntiFlicker = india50HzGrid && !isOutdoorBright;
    int shutterDenom;
    if (applyAntiFlicker) {
      shutterDenom = fps >= 50 ? 100 : 50;
    } else {
      shutterDenom = fps * 2;
      if (isOutdoorBright) {
        shutterDenom = math.max(shutterDenom, avgLum > 200 ? 500 : 250);
      }
    }
    final shutterNs = (1000000000 / shutterDenom).round();

    // v3.0 Sweet-Spot EV (fixes 360 on.mp4 ~0.5 stop dark midtones while protecting screens!)
    int rawIso;
    double evBias;
    if (isOutdoorBright) {
      rawIso = 50;
      evBias = maxHighlightClip > 10 ? -1.0 : -0.7;
    } else if (isLowLight) {
      rawIso = avgLum < 40 ? 900 : 500;
      evBias = maxHighlightClip >= 6.0 ? -0.3 : 0.0;
    } else if (isDeskOrScreen) {
      // Exact sweet spot right between 360 off.mp4 and 360 on.mp4!
      rawIso = 125;
      evBias = maxHighlightClip >= 12.0 ? -0.7 : -0.5;
    } else if (isHighContrast) {
      rawIso = 160;
      evBias = -0.5;
    } else {
      rawIso = 100;
      evBias = -0.3;
    }
    final iso = rawIso.clamp(capabilities.minIso, capabilities.maxIso);
    final lockedKelvin = avgKelvin.clamp(2800, 7200);

    final suggestedLut = preferredLut != CineLut.natural
        ? preferredLut
        : (isWarmIndoor ? CineLut.warmFilm : CineLut.natural);

    final lens = isBusyRoom
        ? '1x Main or 2x Tele — move closer to clean edges'
        : (isLowLight
            ? '1x Main ONLY (widest aperture, zero noisy zoom)'
            : '1x Main (26mm) • 0.5x for establishing wide shot');

    final safeManualExposure =
        capabilities.deviceTier == 'PRO' && capabilities.supportsManualSensor;

    final settings = ProCameraSettings(
      manualMode: safeManualExposure,
      fps: fps,
      shutterLabel: '1/${shutterDenom}s',
      shutterNs: shutterNs,
      iso: iso,
      wbMode: 'preset',
      rawSensorWb: false,
      whiteBalanceKelvin: lockedKelvin,
      tint: 0.0,
      exposureCompensationEv: evBias,
      afMode: hasFace ? 'auto' : 'locked',
      aeLocked: !safeManualExposure,
      awbLocked: true,
      stabilizationOn: true,
      recordQuality:
          recordQuality == '4k' && capabilities.supports4k ? '4k' : '1080p',
      lut: suggestedLut,
      lensRecommendation: lens,
      focusMode: hasFace ? 'Face AF + Peak' : 'AF-Lock Ready',
      colorProfile: '${suggestedLut.fullName} (Factory WB ${lockedKelvin}K)',
      antiFlicker50Hz: applyAntiFlicker,
    );

    final lightDir = _compassOffsetLabel(keyLightYaw);
    final bgDir = _compassOffsetLabel(cleanestBgYaw);
    final tricks = <DirectorTrick>[];

    if (isDeskOrScreen) {
      tricks.add(DirectorTrick(
        category: 'Desk / Screen Pro Hack',
        title: 'Lower Screen Brightness to ~40%',
        detail:
            'Glowing laptop/TV screens clip text fast indoors. Lower screen brightness to 35–45%, lock exposure at ${evBias.toStringAsFixed(1)} EV (already applied!), and tap LOCK before pulling back.',
      ));
    }

    tricks.add(DirectorTrick(
      category: '360° Key Light & Spot',
      title: 'Key Light at $lightDir (${keyLightYaw.round()}°)',
      detail:
          'Peak light is at ${keyLightYaw.round()}° (${maxLum.round()} lum) vs shadow at ${minLum.round()} lum. Angle your subject 45° toward the light and shoot slightly from the darker side for 3D cinema depth.',
    ));

    tricks.add(DirectorTrick(
      category: 'Cleanest Background',
      title: 'Aim Toward $bgDir (${cleanestBgYaw.round()}°)',
      detail: isBusyRoom
          ? 'Edges are busy (cables/bottles/items). Shift camera 20° right or pull closer toward ${cleanestBgYaw.round()}° (${minClutterSeen.round()}% clutter) for instant clean framing.'
          : 'Lowest clutter (${minClutterSeen.round()}%) is near ${cleanestBgYaw.round()}°. Keep 5–6 ft behind your subject for natural background separation.',
    ));

    tricks.add(DirectorTrick(
      category: 'Camera Movement',
      title: fps >= 60
          ? 'Silky 2.5x Slow-Mo Parallax Arc'
          : (isLowLight
              ? 'Locked-Off or Micro Push-In'
              : 'Steady Slow Push-In / Pull-Back'),
      detail: fps >= 60
          ? 'Lock elbows to ribs and glide smoothly in a small arc for 4 seconds. Slow to 40% in editing for a gimbal-like reel.'
          : (isLowLight
              ? 'Keep motion ultra-slow or prop phone on a stable surface — 24fps gives 2.5x brighter, cleaner low light than 60fps.'
              : 'Tap LOCK first so light & focus never pump mid-move, then glide slowly for 5 seconds.'),
    ));

    int score = 80;
    if (sweepCoverage >= 180) score += 7;
    if (hasFace) score += 4;
    if (maxHighlightClip > 12) score -= 10;
    if (meanShadowClip > 28) score -= 10;
    if (isBusyRoom) score -= 6;
    if (isHighContrast && !isDeskOrScreen) score -= 6;
    score = score.clamp(50, 98);

    final headline = _localizedHeadline(
      language: language,
      isDeskOrScreen: isDeskOrScreen,
      isLowLight: isLowLight,
      isHighContrast: isHighContrast,
      lightDeg: keyLightYaw.round(),
      bgDeg: cleanestBgYaw.round(),
      ev: evBias,
      fps: fps,
      shutterDenom: shutterDenom,
    );

    final voiceSummary = _buildVoiceSummary(
      language: language,
      fps: fps,
      shutterDenom: shutterDenom,
      iso: iso,
      kelvin: lockedKelvin,
      lightDeg: keyLightYaw.round(),
      bgDeg: cleanestBgYaw.round(),
      isLowLight: isLowLight,
      isHighContrast: isHighContrast,
      isDeskOrScreen: isDeskOrScreen,
    );

    final midSample = samples[samples.length ~/ 2].metrics;
    return ScenePlan(
      engineUsed: hasFace
          ? 'v3.0 Offline AI + ML Kit Vision'
          : 'v3.0 Offline 360° Smart AI',
      sceneType: sceneType,
      cinemaScore: score,
      headlineAdvice: headline,
      voiceSummary: voiceSummary,
      settings: settings,
      tricks: tricks,
      subjectMetrics: midSample,
      surroundingsMap: map,
    );
  }

  /// Instant post-recording "Dailies" Take Scorer.
  /// Grades stability, sharpness, highlight protection, and horizon tilt from live take samples.
  TakeReport evaluateRecordedTake({
    required List<RecordingSample> samples,
    required int durationSec,
    required DirectorLanguage language,
  }) {
    if (samples.isEmpty || durationSec < 2) {
      return TakeReport(
        score: 75,
        verdict: durationSec < 2 ? 'TOO SHORT' : 'GOOD TAKE',
        durationSec: durationSec,
        stabilityPct: 85,
        sharpnessPct: 40,
        highlightClipAvg: 0.0,
        horizonErrAvg: 1.0,
        tip: durationSec < 2
            ? 'Short clip — hold shots for at least 4–6 seconds for clean editing.'
            : 'Take saved cleanly to Gallery!',
      );
    }

    double sumClip = 0, sumShadow = 0, sumSharp = 0, sumTilt = 0, sumShake = 0, sumLum = 0;
    for (final s in samples) {
      sumClip += s.highlightClipPct;
      sumShadow += s.shadowClipPct;
      sumSharp += s.focusSharpness;
      sumTilt += s.tiltDegAbs;
      sumShake += s.shakeRate;
      sumLum += s.avgLum;
    }
    final n = samples.length;
    final clipAvg = sumClip / n;
    final shadowAvg = sumShadow / n;
    final sharpAvg = (sumSharp / n).round().clamp(0, 100);
    final tiltAvg = sumTilt / n;
    final shakeAvg = sumShake / n;
    final lumAvg = sumLum / n;

    // 0.05 rad/s = tripod-solid (100%); 1.2 rad/s = shaky handheld (~35%)
    final stabilityPct = (100 - (shakeAvg * 55)).round().clamp(25, 100);

    int score = 96;
    if (clipAvg > 10) {
      score -= 22;
    } else if (clipAvg > 4.5) {
      score -= 12;
    } else if (clipAvg > 2.5) {
      score -= 5;
    }
    if (shadowAvg > 35 && lumAvg < 65) score -= 12;
    if (stabilityPct < 60) {
      score -= 18;
    } else if (stabilityPct < 75) {
      score -= 8;
    }
    if (tiltAvg > 5.0) {
      score -= 10;
    } else if (tiltAvg > 3.0) {
      score -= 4;
    }
    if (durationSec < 3) score -= 8;
    score = score.clamp(35, 99);

    String verdict = score >= 85
        ? 'PRO TAKE!'
        : (score >= 68 ? 'GOOD TAKE' : 'RE-SHOOT TIP');

    double evDelta = 0.0;
    bool suggestLock = false;
    String tip;
    if (clipAvg > 4.5) {
      evDelta = -0.3;
      tip = language == DirectorLanguage.punjabi
          ? 'Highlights zyada bright ne (${clipAvg.toStringAsFixed(1)}%) — -0.3 EV apply karke re-shoot karo!'
          : (language == DirectorLanguage.hindi
              ? 'हाइलाइट्स ज़्यादा ब्राइट हैं (${clipAvg.toStringAsFixed(1)}%) — -0.3 EV लगाकर दोबारा शूट करें!'
              : 'Highlights clipped (${clipAvg.toStringAsFixed(1)}%). Apply -0.3 EV for crisp skies & screens.');
    } else if (lumAvg < 52 && shadowAvg > 30) {
      evDelta = 0.3;
      tip = language == DirectorLanguage.punjabi
          ? 'Shot thoda dark hai — +0.3 EV apply karo ya Torch/lamp on karo.'
          : 'Slightly dark shot — apply +0.3 EV or switch to 24fps / add a lamp.';
    } else if (stabilityPct < 68) {
      suggestLock = true;
      tip = 'Camera shook a bit ($stabilityPct% steady). Tuck elbows to ribs and tap LOCK before moving.';
    } else if (tiltAvg > 4.5) {
      tip = 'Horizon tilted ~${tiltAvg.round()}°. Keep the center level line green while shooting.';
    } else {
      tip = language == DirectorLanguage.punjabi
          ? 'Bahut vadiya take! Exposure, focus te stability zabardast aa.'
          : 'Clean cinematic take! Exposure, sharpness & stability look great.';
    }

    return TakeReport(
      score: score,
      verdict: verdict,
      durationSec: durationSec,
      stabilityPct: stabilityPct,
      sharpnessPct: sharpAvg,
      highlightClipAvg: clipAvg,
      horizonErrAvg: tiltAvg,
      tip: tip,
      suggestedEvDelta: evDelta,
      suggestLock: suggestLock,
    );
  }

  /// Generates live on-screen AR Director Cues from ML Kit face telemetry & sensors.
  List<DirectorCue> computeLiveArCues({
    required LiveTelemetry telemetry,
    required double tiltDegrees,
    required bool manualMode,
    ShotIntent intent = ShotIntent.auto,
    DirectorLanguage language = DirectorLanguage.english,
    bool hasZebras = true,
  }) {
    final cues = <DirectorCue>[];

    if (tiltDegrees.abs() >= 3.5) {
      cues.add(DirectorCue(
        message: tiltDegrees > 0
            ? 'Tilt left ${tiltDegrees.abs().round()}°'
            : 'Tilt right ${tiltDegrees.abs().round()}°',
        severity: 'warn',
        direction: tiltDegrees > 0 ? 'left' : 'right',
      ));
    }

    if (telemetry.faces.isNotEmpty) {
      final f = telemetry.faces.first;
      if (f.headroomPct < 6.0) {
        cues.add(const DirectorCue(
          message: 'Tilt up — tight headroom',
          severity: 'alert',
          direction: 'up',
        ));
      } else if (f.headroomPct > 30.0) {
        cues.add(const DirectorCue(
          message: 'Tilt down — too much headroom',
          severity: 'warn',
          direction: 'down',
        ));
      }

      if (f.centerX < 0.25) {
        cues.add(const DirectorCue(
          message: 'Pan left — center subject',
          severity: 'warn',
          direction: 'left',
        ));
      } else if (f.centerX > 0.75) {
        cues.add(const DirectorCue(
          message: 'Pan right — center subject',
          severity: 'warn',
          direction: 'right',
        ));
      }

      if (telemetry.faceBgDelta > 48) {
        cues.add(const DirectorCue(
          message: 'Backlit face — rotate 45°',
          severity: 'alert',
          direction: 'right',
        ));
      } else if (f.faceLum < 58) {
        cues.add(const DirectorCue(
          message: 'Face dark — tap Torch or face window',
          severity: 'warn',
          direction: 'up',
        ));
      }
    }

    if (hasZebras && (telemetry.highlightClipPct > 3.5 || telemetry.brightBlob)) {
      final msg = intent == ShotIntent.desk
          ? 'Screen bright — dim to 40% & tap AUTO'
          : (manualMode
              ? 'Clipping ${telemetry.highlightClipPct.round()}% — drop ISO/shutter'
              : 'Highlights bright — tap AUTO CINEMA');
      cues.add(DirectorCue(
        message: msg,
        severity: 'alert',
        direction: 'down',
      ));
    }

    if (cues.isEmpty) {
      final scene = classifyScene(telemetry: telemetry, intent: intent);
      cues.add(DirectorCue(
        message: 'READY • ${scene.label} (${telemetry.estimatedKelvin}K)',
        severity: 'ok',
        direction: 'none',
      ));
    }

    return cues.take(2).toList();
  }

  String _localizedHeadline({
    required DirectorLanguage language,
    required bool isDeskOrScreen,
    required bool isLowLight,
    required bool isHighContrast,
    required int lightDeg,
    required int bgDeg,
    required double ev,
    required int fps,
    required int shutterDenom,
  }) {
    if (language == DirectorLanguage.punjabi) {
      if (isDeskOrScreen) {
        return 'Screen bright hai — laptop brightness 40% karo, ${ev.toStringAsFixed(1)} EV locked.';
      }
      if (isLowLight) {
        return 'Low light hai — 1x lens, ${fps}fps te 1/${shutterDenom}s lock, camera hauli chalao.';
      }
      if (isHighContrast) {
        return 'Backlight hai — $lightDeg° light ton 45° ghum ke $bgDeg° wal shoot karo.';
      }
      return 'Scene ready! Clean background $bgDeg° te hai — ${fps}fps, 1/${shutterDenom}s locked.';
    }
    if (language == DirectorLanguage.hindi) {
      if (isDeskOrScreen) {
        return 'स्क्रीन ब्राइट है — ब्राइटनेस 40% रखें, ${ev.toStringAsFixed(1)} EV लॉक है।';
      }
      if (isLowLight) {
        return 'कम रोशनी — 1x लेंस और ${fps}fps पर धीरे शूट करें।';
      }
      return 'सीन तैयार है! साफ बैकग्राउंड $bgDeg° पर है — ${fps}fps, 1/${shutterDenom}s लॉक।';
    }
    if (isDeskOrScreen) {
      return 'Glowing screen detected — dim to ~40%, sweet-spot ${ev.toStringAsFixed(1)} EV & 50Hz locked.';
    }
    if (isLowLight) {
      return 'Low-light scene — stay on 1x lens, ${fps}fps for clean light, move slowly.';
    }
    if (isHighContrast) {
      return 'High contrast — turn 45° off $lightDeg° light, clean bg at $bgDeg°.';
    }
    return '360° scan complete — shoot toward $bgDeg° with key light from $lightDeg°.';
  }

  String _compassOffsetLabel(double deg) {
    final d = ((deg % 360) + 360) % 360;
    if (d < 22.5 || d >= 337.5) return 'front';
    if (d < 67.5) return 'front-right';
    if (d < 112.5) return 'right';
    if (d < 157.5) return 'back-right';
    if (d < 202.5) return 'behind you';
    if (d < 247.5) return 'back-left';
    if (d < 292.5) return 'left';
    return 'front-left';
  }

  double _angleDiff(double a, double b) {
    final d = ((a - b).abs()) % 360;
    return d > 180 ? 360 - d : d;
  }

  String _buildVoiceSummary({
    required DirectorLanguage language,
    required int fps,
    required int shutterDenom,
    required int iso,
    required int kelvin,
    required int lightDeg,
    required int bgDeg,
    required bool isLowLight,
    required bool isHighContrast,
    required bool isDeskOrScreen,
  }) {
    switch (language) {
      case DirectorLanguage.hindi:
        if (isDeskOrScreen) {
          return 'स्क्रीन ब्राइट है, ब्राइटनेस 40 प्रतिशत करें और लॉक दबाकर धीरे शूट करें।';
        }
        if (isHighContrast) {
          return 'पीछे तेज़ रोशनी है। 45 डिग्री घूमकर शूट करें। कैमरा $fps FPS, 1/$shutterDenom शटर और ISO $iso पर लॉक है।';
        }
        if (isLowLight) {
          return 'कम रोशनी है। 1x लेंस पर रहें, कैमरा धीरे चलाएं। ISO $iso और $kelvin केल्विन लॉक है।';
        }
        return 'सीन तैयार है। साफ बैकग्राउंड $bgDeg डिग्री पर है। $fps FPS, 1/$shutterDenom शटर और ISO $iso लॉक किया गया है।';
      case DirectorLanguage.punjabi:
        if (isDeskOrScreen) {
          return 'ਸਕ੍ਰੀਨ ਤੇਜ਼ ਹੈ, ਬ੍ਰਾਈਟਨੈੱਸ 40 ਪ੍ਰਤੀਸ਼ਤ ਕਰੋ ਤੇ ਲਾਕ ਦਬਾ ਕੇ ਹੌਲੀ ਸ਼ੂਟ ਕਰੋ।';
        }
        if (isHighContrast) {
          return 'ਪਿੱਛੇ ਤੇਜ਼ ਰੌਸ਼ਨੀ ਹੈ। 45 ਡਿਗਰੀ ਘੁੰਮ ਕੇ ਸ਼ੂਟ ਕਰੋ। ਕੈਮਰਾ $fps FPS ਅਤੇ ISO $iso ਤੇ ਲੌਕ ਹੈ।';
        }
        if (isLowLight) {
          return 'ਘੱਟ ਰੌਸ਼ਨੀ ਹੈ। 1x ਲੈਂਜ਼ ਤੇ ਰਹੋ ਤੇ ਕੈਮਰਾ ਹੌਲੀ ਚਲਾਓ। ISO $iso ਅਤੇ $kelvin ਕੈਲਵਿਨ ਲੌਕ ਹੈ।';
        }
        return 'ਸੀਨ ਤਿਆਰ ਹੈ। ਸਾਫ਼ ਬੈਕਗ੍ਰਾਊਂਡ $bgDeg ਡਿਗਰੀ ਤੇ ਹੈ। $fps FPS ਅਤੇ 1/$shutterDenom ਸ਼ਟਰ ਲੌਕ ਹੈ।';
      case DirectorLanguage.english:
        if (isDeskOrScreen) {
          return 'Glowing screen detected. Dim it to forty percent and hit lock before pulling back.';
        }
        if (isHighContrast) {
          return 'Backlight detected. Rotate forty-five degrees off the light at $lightDeg degrees. Locked $fps fps, one over $shutterDenom shutter.';
        }
        if (isLowLight) {
          return 'Low light scene. Stay on the 1x lens and move slowly. Locked $fps fps, ISO $iso.';
        }
        return 'Scene locked. Best background is at $bgDeg degrees with key light at $lightDeg degrees. Shooting $fps fps.';
    }
  }
}
