import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import '../models/cine_models.dart';

/// 100% Offline Inbuilt Cinematography AI Engine (v2).
/// Combines:
///  - Live 360° Pan Scout directional light & clutter mapping
///  - Real on-device ML Kit Face Detection telemetry (headroom, eye-line, face luminance)
///  - Exact 180° shutter math + 50Hz Punjab indoor LED anti-flicker rules
///  - Real-time AR Director Cues for viewfinder HUD
///  - Multilingual spoken summaries (English / Hindi / Punjabi)
class OfflineCineAI {
  /// Legacy single-frame pixel analyzer (kept as fallback when needed).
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
    double leftSum = 0, rightSum = 0, topSum = 0, centerSum = 0;
    int leftCnt = 0, rightCnt = 0, topCnt = 0, centerCnt = 0;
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
        if (x > w * 0.25 && x < w * 0.75 && y > h * 0.25 && y < h * 0.75) {
          centerSum += lum;
          centerCnt++;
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
    final centerLum = centerSum / math.max(1, centerCnt);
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

  /// One-Tap "AUTO CINEMA" optimizer tuned for ALL Android devices (Samsung FE tablets,
  /// budget Redmi/Realme/Moto phones, and flagships).
  /// Keeps factory-calibrated ISP color intact (no green/yellow tint!) and protects bright
  /// laptop screens/windows from blowing out using Highlight-Priority EV.
  ProCameraSettings buildAutoCinemaSettings({
    required LiveTelemetry telemetry,
    required CameraCapabilities capabilities,
    required ProCameraSettings current,
    required bool india50HzGrid,
    bool lockNow = true,
  }) {
    final fps = capabilities.supportedFps.contains(current.fps)
        ? current.fps
        : (capabilities.supportedFps.contains(24)
            ? 24
            : capabilities.supportedFps.first);
    // Only treat the scene as outdoor daylight (disabling 50Hz anti-flicker) when the
    // OVERALL frame is bright — a small bright laptop screen or bulb inside an indoor room
    // still needs 50Hz anti-flicker protection!
    final isVeryBright = telemetry.avgLum > 168;
    final apply50Hz = india50HzGrid && !isVeryBright;
    final shutterDenom = apply50Hz ? (fps >= 50 ? 100 : 50) : fps * 2;
    final shutterNs = (1000000000 / shutterDenom).round();

    // Highlight-Priority EV: protects laptop screens, windows & skies even in dark rooms
    double ev;
    if (telemetry.highlightClipPct >= 10.0) {
      ev = -1.3;
    } else if (telemetry.highlightClipPct >= 3.5 || telemetry.p95Lum >= 235.0) {
      ev = -1.0;
    } else if (telemetry.brightBlob || telemetry.avgLum > 160.0) {
      ev = -0.7;
    } else if (telemetry.avgLum < 52.0 && !telemetry.brightBlob) {
      ev = 0.0;
    } else {
      ev = -0.3;
    }

    // Use factory-safe Auto-AE + EV + AWB-Lock on STANDARD/LITE devices (like Tab S9 FE+ & budget phones)
    // so the device's own calibrated denoiser and Color Correction Matrix produce clean natural output!
    final useManualSensor =
        capabilities.deviceTier == 'PRO' && capabilities.supportsManualSensor;
    final rawIso = telemetry.avgLum < 55
        ? 800
        : (telemetry.avgLum > 165 ? 50 : 125);
    final iso = rawIso.clamp(capabilities.minIso, capabilities.maxIso);

    final wbMode = current.rawSensorWb && capabilities.deviceTier == 'PRO'
        ? 'manual'
        : 'auto';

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
      colorProfile:
          '${current.lut.fullName} (Safe ${wbMode == "auto" ? "AWB-L" : "${telemetry.estimatedKelvin}K"})',
    );
  }

  /// Builds a rich 360° Pro Cinematography Plan from Live 360° Pan Scout samples.
  ScenePlan buildPlanFrom360Scout({
    required List<PanSample> samples,
    required ShootStyle style,
    required CameraCapabilities capabilities,
    required bool india50HzGrid,
    required DirectorLanguage language,
    CineLut preferredLut = CineLut.natural,
    String recordQuality = '1080p',
  }) {
    if (samples.isEmpty) {
      samples = [
        PanSample(
          yawDeg: 0,
          metrics: const FrameMetrics(
            avgLuminance: 120,
            contrastStdDev: 40,
            highlightClipPct: 1,
            shadowClipPct: 2,
            estimatedKelvin: 5200,
            edgeClutterScore: 30,
            brightestQuadrant: 'Left',
            leftLum: 136,
            rightLum: 104,
          ),
        ),
      ];
    }

    // Build 12-sector (30° each) 360° surroundings map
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

    // Classic Rembrandt setup: place camera ~50° off key light axis on the shadow side
    final recommendedYaw = (cleanestBgYaw + 180.0) % 360.0;
    final lightToBgAngle = _angleDiff(keyLightYaw, cleanestBgYaw);
    final isKeyBacklightingCleanBg = lightToBgAngle < 45;
    final effectiveCamYaw =
        isKeyBacklightingCleanBg ? (keyLightYaw + 125.0) % 360.0 : recommendedYaw;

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
    final isVeryBright = avgLum > 168 || maxLum > 220;
    final isLowLight = avgLum < 68;
    final isHighContrast = dynamicContrast > 85 ||
        (hasFace && minFaceLum < 75 && maxLum > 150);
    final isWarmIndoor = avgKelvin <= 4300;
    final isBusyRoom = avgClutter > 46;

    String sceneType;
    if (isHighContrast && !isLowLight) {
      sceneType = hasFace
          ? 'High-Contrast Backlit Subject'
          : 'High Dynamic Range Scene';
    } else if (isVeryBright) {
      sceneType = 'Bright Outdoor Daylight';
    } else if (isLowLight) {
      sceneType =
          isWarmIndoor ? 'Low-Light Warm Indoor' : 'Night / Low-Light Scene';
    } else if (isWarmIndoor) {
      sceneType = 'Warm Indoor / Tungsten Mood';
    } else {
      sceneType = 'Balanced Soft Window Light';
    }

    // Exact 180° shutter rule + 50Hz Punjab anti-flicker lock
    final fps = capabilities.supportedFps.contains(style.fps)
        ? style.fps
        : capabilities.supportedFps.first;
    int shutterDenom;
    final applyAntiFlicker = india50HzGrid && !isVeryBright;
    if (applyAntiFlicker) {
      shutterDenom = fps >= 50 ? 100 : 50;
    } else {
      shutterDenom = fps * 2;
      if (isVeryBright) {
        shutterDenom = math.max(shutterDenom, avgLum > 200 ? 500 : 250);
      }
    }
    final shutterNs = (1000000000 / shutterDenom).round();

    // Calculate clamped real hardware ISO & Highlight-Priority EV
    int rawIso;
    double evBias;
    if (isVeryBright) {
      rawIso = 50;
      evBias = maxHighlightClip > 8 ? -1.0 : -0.7;
    } else if (maxHighlightClip >= 4.0) {
      // Bright laptop screen / window detected in a mostly normal/dark room
      rawIso = 125;
      evBias = -1.0;
    } else if (isLowLight) {
      rawIso = avgLum < 42 ? 1000 : 640;
      evBias = -0.3;
    } else if (isHighContrast) {
      rawIso = 160;
      evBias = -0.7;
    } else {
      rawIso = 100;
      evBias = -0.3;
    }
    final iso = rawIso.clamp(capabilities.minIso, capabilities.maxIso);
    final lockedKelvin = avgKelvin.clamp(2800, 7200);

    // Suggest LUT matching scene mood if user left Natural
    final suggestedLut = preferredLut != CineLut.natural
        ? preferredLut
        : (isWarmIndoor
            ? CineLut.warmFilm
            : (isHighContrast ? CineLut.moody : CineLut.natural));

    final lens = isBusyRoom
        ? '1x Main or 2x Tele — step closer for natural bokeh'
        : (isLowLight
            ? '1x Main Lens ONLY (widest aperture, cleanest ISO)'
            : '1x Main (26mm) for subjects • 0.5x for establishing reveal');

    // Use Factory-Safe Auto-AE + AWB Preset + Lock on tablets/budget phones (prevents green-yellow tint!)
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
      focusMode: hasFace ? 'Face AF + Focus Peaking' : 'AF-Lock Ready',
      colorProfile: '${suggestedLut.fullName} (Factory WB ${lockedKelvin}K)',
      antiFlicker50Hz: applyAntiFlicker,
    );

    final lightDir = _compassOffsetLabel(keyLightYaw);
    final bgDir = _compassOffsetLabel(cleanestBgYaw);
    final tricks = <DirectorTrick>[
      DirectorTrick(
        category: '360° Key Light & Spot',
        title: 'Place Key Light at $lightDir (${keyLightYaw.round()}°)',
        detail:
            'Your 360° scan mapped peak brightness at ${keyLightYaw.round()}° (${maxLum.round()} lum) vs shadow at ${minLum.round()} lum. Angle your subject 45° toward that bright source and stand slightly on the darker side for cinema contrast.',
      ),
      DirectorTrick(
        category: 'Cleanest Background',
        title: 'Aim Toward $bgDir (${cleanestBgYaw.round()}°)',
        detail:
            'Lowest visual clutter (${minClutterSeen.round()}%) was scanned near ${cleanestBgYaw.round()}°. Keep your subject 5–6 ft away from that background for genuine optical depth instead of shooting into cluttered walls.',
      ),
      DirectorTrick(
        category: 'Hardware Lock',
        title: applyAntiFlicker
            ? '50Hz Anti-Flicker Locked (1/${shutterDenom}s • ISO $iso)'
            : '180° Shutter Locked (1/${shutterDenom}s • ISO $iso)',
        detail: applyAntiFlicker
            ? 'Manual shutter locked at 1/${shutterDenom}s stops Indian LED/tubelight flicker bands completely, while ${lockedKelvin}K WB prevents auto color shifts mid-take.'
            : 'Locked ${fps}fps + 1/${shutterDenom}s + ${lockedKelvin}K WB delivers true cinema motion cadence and stable skin tones.',
      ),
      DirectorTrick(
        category: 'Camera Movement',
        title: fps >= 60
            ? 'Silky 2.5x Slow-Mo Parallax Arc'
            : (isLowLight
                ? 'Locked-Off or Micro Push-In'
                : 'Chest-Height Slow Push-In'),
        detail: fps >= 60
            ? 'Keep elbows tucked, bend knees, and orbit smoothly sideways for 4 seconds. Slow to 40% in editing for a gimbal-like reveal.'
            : (isLowLight
                ? 'Brace elbows or rest the phone on a solid edge and do a gentle 2-inch push-in to avoid low-light motion smear.'
                : 'Drop camera slightly below eye level, put subject eyes on the upper-third line, and glide forward slowly for 5 seconds.'),
      ),
    ];

    int score = 78;
    if (sweepCoverage >= 180) score += 8;
    if (hasFace) score += 4;
    if (maxHighlightClip > 10) score -= 12;
    if (meanShadowClip > 25) score -= 10;
    if (isBusyRoom) score -= 7;
    if (isHighContrast) score -= 8;
    if (!isLowLight && !isVeryBright && !isHighContrast) score += 8;
    score = score.clamp(45, 98);

    final headline = isHighContrast
        ? 'High contrast scanned — turn 45° off ${keyLightYaw.round()}° light, clean bg at ${cleanestBgYaw.round()}°.'
        : isLowLight
            ? 'Low-light scan — 1x main lens, ISO $iso, ${fps}fps at 1/${shutterDenom}s.'
            : '360° scan complete — shoot toward ${cleanestBgYaw.round()}° with key light from ${keyLightYaw.round()}°.';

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
    );

    final midSample = samples[samples.length ~/ 2].metrics;
    return ScenePlan(
      engineUsed: hasFace
          ? '100% Offline AI + ML Kit Vision'
          : '100% Offline 360° Sensor AI',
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

  /// Generates live on-screen AR Director Cues from ML Kit face telemetry & sensors.
  List<DirectorCue> computeLiveArCues({
    required LiveTelemetry telemetry,
    required double tiltDegrees,
    required bool manualMode,
    bool hasZebras = true,
  }) {
    final cues = <DirectorCue>[];

    // 1. Horizon Tilt Cue
    if (tiltDegrees.abs() >= 3.5) {
      cues.add(DirectorCue(
        message: tiltDegrees > 0
            ? 'Tilt left ${tiltDegrees.abs().round()}° to level'
            : 'Tilt right ${tiltDegrees.abs().round()}° to level',
        severity: 'warn',
        direction: tiltDegrees > 0 ? 'left' : 'right',
      ));
    }

    // 2. ML Kit Real-Time Face Composition Cues
    if (telemetry.faces.isNotEmpty) {
      final f = telemetry.faces.first;
      if (f.headroomPct < 6.0) {
        cues.add(const DirectorCue(
          message: 'Tight headroom — tilt up slightly',
          severity: 'alert',
          direction: 'up',
        ));
      } else if (f.headroomPct > 30.0) {
        cues.add(const DirectorCue(
          message: 'Too much headroom — tilt down',
          severity: 'warn',
          direction: 'down',
        ));
      }

      if (f.centerX < 0.25) {
        cues.add(const DirectorCue(
          message: 'Subject far left — pan left',
          severity: 'warn',
          direction: 'left',
        ));
      } else if (f.centerX > 0.75) {
        cues.add(const DirectorCue(
          message: 'Subject far right — pan right',
          severity: 'warn',
          direction: 'right',
        ));
      }

      if (telemetry.faceBgDelta > 48) {
        cues.add(const DirectorCue(
          message: 'Face backlit — rotate 45° sideways',
          severity: 'alert',
          direction: 'right',
        ));
      } else if (f.faceLum < 60) {
        cues.add(const DirectorCue(
          message: 'Face dark — raise ISO or enable Torch',
          severity: 'warn',
          direction: 'up',
        ));
      }
    }

    // 3. Highlight Clipping / Bright Screen Warning
    if (hasZebras && (telemetry.highlightClipPct > 3.5 || telemetry.brightBlob)) {
      cues.add(DirectorCue(
        message: manualMode
            ? 'Bright highlight (${telemetry.highlightClipPct.round()}%) — lower ISO/shutter or dim screen'
            : 'Highlights clipping — tap AUTO CINEMA or lower EV',
        severity: 'alert',
        direction: 'down',
      ));
    }

    // 4. Positive Confirmation when frame is cinema-ready!
    if (cues.isEmpty) {
      cues.add(DirectorCue(
        message: telemetry.faces.isNotEmpty
            ? 'CINEMA READY • Face well-framed & exposed'
            : 'FRAME LEVEL • Clean exposure (${telemetry.estimatedKelvin}K)',
        severity: 'ok',
        direction: 'none',
      ));
    }

    return cues.take(2).toList();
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
  }) {
    switch (language) {
      case DirectorLanguage.hindi:
        if (isHighContrast) {
          return 'पीछे तेज़ रोशनी है। 45 डिग्री घूमकर शूट करें। कैमरा $fps FPS, 1/$shutterDenom शटर और ISO $iso पर लॉक है।';
        }
        if (isLowLight) {
          return 'कम रोशनी है। 1x लेंस पर रहें, कैमरा धीरे चलाएं। ISO $iso और $kelvin केल्विन लॉक है।';
        }
        return 'सीन तैयार है। साफ बैकग्राउंड $bgDeg डिग्री पर है। $fps FPS, 1/$shutterDenom शटर और ISO $iso लॉक किया गया है।';
      case DirectorLanguage.punjabi:
        if (isHighContrast) {
          return 'ਪਿੱਛੇ ਤੇਜ਼ ਰੌਸ਼ਨੀ ਹੈ। 45 ਡਿਗਰੀ ਘੁੰਮ ਕੇ ਸ਼ੂਟ ਕਰੋ। ਕੈਮਰਾ $fps FPS ਅਤੇ ISO $iso ਤੇ ਲੌਕ ਹੈ।';
        }
        if (isLowLight) {
          return 'ਘੱਟ ਰੌਸ਼ਨੀ ਹੈ। 1x ਲੈਂਜ਼ ਤੇ ਰਹੋ ਤੇ ਕੈਮਰਾ ਹੌਲੀ ਚਲਾਓ। ISO $iso ਅਤੇ $kelvin ਕੈਲਵਿਨ ਲੌਕ ਹੈ।';
        }
        return 'ਸੀਨ ਤਿਆਰ ਹੈ। ਸਾਫ਼ ਬੈਕਗ੍ਰਾਊਂਡ $bgDeg ਡਿਗਰੀ ਤੇ ਹੈ। $fps FPS ਅਤੇ 1/$shutterDenom ਸ਼ਟਰ ਲੌਕ ਹੈ।';
      case DirectorLanguage.english:
        if (isHighContrast) {
          return 'Backlight detected. Rotate forty-five degrees off the light at $lightDeg degrees. Locked $fps fps, one over $shutterDenom shutter, ISO $iso.';
        }
        if (isLowLight) {
          return 'Low light scene. Stay on the 1x lens and move slowly. Locked $fps fps, ISO $iso, $kelvin Kelvin.';
        }
        return 'Scene locked. Best background is at $bgDeg degrees with key light at $lightDeg degrees. Shooting $fps fps, one over $shutterDenom, ISO $iso.';
    }
  }
}
