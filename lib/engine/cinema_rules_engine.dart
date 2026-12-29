import '../models/cine_models.dart';

/// Master Cinematography Rulebook AI (10 classical film-school & Netflix DOP rules).
/// Runs 100% offline in real time (<0.2ms) to evaluate every frame and feed calm,
/// practical voice coaching straight into connected headphones!
class CinemaRulesEngine {
  List<CinemaRuleResult> evaluateAll({
    required LiveTelemetry telemetry,
    required ProCameraSettings settings,
    required double tiltDegrees,
    required bool isFlatLay,
    required String activeLens,
    required DirectorLanguage language,
    required bool useHindiFallbackForPunjabi,
  }) {
    final results = <CinemaRuleResult>[];
    final lang = (language == DirectorLanguage.punjabi && useHindiFallbackForPunjabi)
        ? DirectorLanguage.hindi
        : language;

    String tr({required String en, required String hi, required String pa}) {
      switch (lang) {
        case DirectorLanguage.punjabi:
          return pa;
        case DirectorLanguage.hindi:
          return hi;
        case DirectorLanguage.english:
          return en;
      }
    }

    // 1. 180° Shutter Rule (+ Punjab 50Hz indoor anti-flicker lock)
    final shutterDenom = settings.shutterNs > 0
        ? (1000000000 / settings.shutterNs).round()
        : 50;
    final idealDenom = settings.antiFlicker50Hz
        ? (settings.fps >= 50 ? 100 : 50)
        : settings.fps * 2;
    final shutterOk = (shutterDenom - idealDenom).abs() <= 12 ||
        telemetry.avgLum > 170;
    results.add(CinemaRuleResult(
      id: 'shutter_180',
      name: settings.antiFlicker50Hz ? '180° + 50Hz Shutter' : '180° Shutter Rule',
      passed: shutterOk,
      tip: shutterOk
          ? '1/${shutterDenom}s matches ${settings.fps}fps cleanly'
          : 'Set shutter near 1/${idealDenom}s for film motion blur',
      spokenTip: tr(
        en: 'Adjust shutter to one over $idealDenom for smooth film motion.',
        hi: 'स्मूथ मोशन के लिए शटर 1 बटा $idealDenom पर रखें।',
        pa: 'ਸਮੂਥ ਮੋਸ਼ਨ ਲਈ ਸ਼ਟਰ 1 ਬਟਾ $idealDenom ਤੇ ਰੱਖੋ।',
      ),
      priority: 2,
    ));

    // 2. Dynamic Range / Highlight Protection Rule
    final hlOk = telemetry.highlightClipPct <= 4.0 && !telemetry.brightBlob;
    results.add(CinemaRuleResult(
      id: 'highlights',
      name: 'Highlight Protection',
      passed: hlOk,
      tip: hlOk
          ? 'Highlights clean (${telemetry.highlightClipPct.toStringAsFixed(1)}% clip)'
          : 'Clipping ${telemetry.highlightClipPct.toStringAsFixed(1)}% — protect bright areas',
      spokenTip: tr(
        en: 'Highlights are too bright. Lower exposure slightly or dim nearby screen.',
        hi: 'रोशनी ज़्यादा तेज़ है। एक्सपोज़र थोड़ा कम करें या स्क्रीन की ब्राइटनेस घटाएं।',
        pa: 'ਰੌਸ਼ਨੀ ਜ਼ਿਆਦਾ ਤੇਜ਼ ਹੈ। ਐਕਸਪੋਜ਼ਰ ਥੋੜ੍ਹਾ ਘੱਟ ਕਰੋ ਜਾਂ ਸਕ੍ਰੀਨ ਮੱਧਮ ਕਰੋ।',
      ),
      priority: 5,
    ));

    // 3. Horizon Level Rule (skips when device is intentionally flat-lay overhead)
    final horizonOk = isFlatLay || tiltDegrees.abs() <= 2.8;
    results.add(CinemaRuleResult(
      id: 'horizon',
      name: 'Horizon Level',
      passed: horizonOk,
      tip: isFlatLay
          ? 'Flat-lay overhead angle active'
          : (horizonOk
              ? 'Level (${tiltDegrees.toStringAsFixed(1)}°)'
              : 'Tilted ${tiltDegrees.abs().round()}° — level the center line'),
      spokenTip: tr(
        en: tiltDegrees > 0
            ? 'Tilt slightly left to level the horizon.'
            : 'Tilt slightly right to level the horizon.',
        hi: tiltDegrees > 0
            ? 'फ्रेम सीधा करने के लिए थोड़ा बाएँ झुकाएं।'
            : 'फ्रेम सीधा करने के लिए थोड़ा दाएँ झुकाएं।',
        pa: tiltDegrees > 0
            ? 'ਫਰੇਮ ਸਿੱਧਾ ਕਰਨ ਲਈ ਥੋੜ੍ਹਾ ਖੱਬੇ ਝੁਕਾਓ।'
            : 'ਫਰੇਮ ਸਿੱਧਾ ਕਰਨ ਲਈ ਥੋੜ੍ਹਾ ਸੱਜੇ ਝੁਕਾਓ।',
      ),
      priority: 4,
    ));

    // 4. Key-to-Fill / Lighting Quality Rule
    final lumSideDiff = (telemetry.leftLum - telemetry.rightLum).abs();
    final isHarshBacklight = telemetry.faceBgDelta > 45;
    final lightingOk = !isHarshBacklight && telemetry.avgLum >= 48;
    results.add(CinemaRuleResult(
      id: 'lighting',
      name: 'Rembrandt / Key Light',
      passed: lightingOk,
      tip: isHarshBacklight
          ? 'Strong backlight — rotate 45° sideways'
          : (telemetry.avgLum < 48
              ? 'Too dark — add light or switch to 24fps'
              : (lumSideDiff >= 12
                  ? 'Nice directional cinema light!'
                  : 'Flat light — angle 45° toward window/lamp')),
      spokenTip: tr(
        en: isHarshBacklight
            ? 'Strong backlight behind subject. Turn forty-five degrees sideways.'
            : 'Scene is too dark. Move closer to light or turn on a lamp.',
        hi: isHarshBacklight
            ? 'पीछे तेज़ रोशनी है। 45 डिग्री साइड में घूम जाएं।'
            : 'रोशनी बहुत कम है। थोड़ा लाइट के पास आ जाएं।',
        pa: isHarshBacklight
            ? 'ਪਿੱਛੇ ਤੇਜ਼ ਰੌਸ਼ਨੀ ਹੈ। 45 ਡਿਗਰੀ ਸਾਈਡ ਤੇ ਘੁੰਮ ਜਾਓ।'
            : 'ਰੌਸ਼ਨੀ ਬਹੁਤ ਘੱਟ ਹੈ। ਥੋੜ੍ਹਾ ਲਾਈਟ ਦੇ ਨੇੜੇ ਆ ਜਾਓ।',
      ),
      priority: 5,
    ));

    // 5. Background Clutter & Separation Rule
    final bgOk = telemetry.edgeClutterScore <= 46;
    results.add(CinemaRuleResult(
      id: 'background',
      name: 'Clean Background',
      passed: bgOk,
      tip: bgOk
          ? 'Clean background (${telemetry.edgeClutterScore.round()}% clutter)'
          : 'Busy background — shift angle or step closer',
      spokenTip: tr(
        en: 'Background looks busy. Shift twenty degrees sideways or move closer.',
        hi: 'पीछे का बैकग्राउंड भरा हुआ है। थोड़ा साइड में हो जाएं या पास आएं।',
        pa: 'ਪਿੱਛੇ ਬੈਕਗ੍ਰਾਊਂਡ ਭਰਿਆ ਹੋਇਆ ਹੈ। ਥੋੜ੍ਹਾ ਸਾਈਡ ਤੇ ਹੋ ਜਾਓ ਜਾਂ ਨੇੜੇ ਆਓ।',
      ),
      priority: 3,
    ));

    // 6. Audio Clipping / Level Check
    final audioClip = telemetry.audioPeak >= 0.94;
    results.add(CinemaRuleResult(
      id: 'audio',
      name: 'Clean Audio Peak',
      passed: !audioClip,
      tip: audioClip
          ? 'Audio peaking! Move mic slightly back'
          : '${telemetry.activeMicLabel} (${telemetry.audioDb.round()} dB)',
      spokenTip: tr(
        en: 'Audio is clipping loud. Pull the microphone slightly back.',
        hi: 'आवाज़ बहुत तेज़ है और फट रही है। माइक थोड़ा दूर करें।',
        pa: 'ਆਵਾਜ਼ ਬਹੁਤ ਤੇਜ਼ ਹੈ। ਮਾਈਕ ਥੋੜ੍ਹਾ ਪਿੱਛੇ ਕਰੋ।',
      ),
      priority: 4,
    ));

    // Face-specific Classical Film Rules (7–10)
    if (telemetry.faces.isNotEmpty) {
      final f = telemetry.faces.first;

      // 7. Headroom Rule (8–22% ideal)
      final hrOk = f.headroomPct >= 6.0 && f.headroomPct <= 28.0;
      results.add(CinemaRuleResult(
        id: 'headroom',
        name: 'Headroom Rule',
        passed: hrOk,
        tip: hrOk
            ? 'Great headroom (${f.headroomPct.round()}%)'
            : (f.headroomPct < 6.0
                ? 'Tight headroom — tilt up'
                : 'Too much headroom — tilt down'),
        spokenTip: tr(
          en: f.headroomPct < 6.0
              ? 'Headroom is tight. Tilt the camera up slightly.'
              : 'Too much space above head. Tilt down slightly.',
          hi: f.headroomPct < 6.0
              ? 'सिर के ऊपर जगह कम है। कैमरा थोड़ा ऊपर करें।'
              : 'सिर के ऊपर जगह ज़्यादा है। कैमरा थोड़ा नीचे करें।',
          pa: f.headroomPct < 6.0
              ? 'ਸਿਰ ਦੇ ਉੱਪਰ ਜਗ੍ਹਾ ਘੱਟ ਹੈ। ਕੈਮਰਾ ਥੋੜ੍ਹਾ ਉੱਪਰ ਕਰੋ।'
              : 'ਸਿਰ ਦੇ ਉੱਪਰ ਜਗ੍ਹਾ ਜ਼ਿਆਦਾ ਹੈ। ਕੈਮਰਾ ਥੋੜ੍ਹਾ ਹੇਠਾਂ ਕਰੋ।',
        ),
        priority: 4,
      ));

      // 8. Eye-Line Rule (28–42% from top edge)
      final eyeOk = f.eyeLinePct >= 24.0 && f.eyeLinePct <= 46.0;
      results.add(CinemaRuleResult(
        id: 'eyeline',
        name: 'Upper-Third Eye-Line',
        passed: eyeOk,
        tip: eyeOk
            ? 'Eyes aligned near upper third (${f.eyeLinePct.round()}%)'
            : 'Place eyes near upper-third line',
        spokenTip: tr(
          en: 'Align subject eyes along the upper third line.',
          hi: 'सब्जेक्ट की आँखें ऊपर वाली लाइन पर रखें।',
          pa: 'ਅੱਖਾਂ ਨੂੰ ਉੱਪਰ ਵਾਲੀ ਤੀਜੀ ਲਾਈਨ ਤੇ ਰੱਖੋ।',
        ),
        priority: 3,
      ));

      // 9. Lead Room / Looking Room Rule (uses ML Kit head turn yawY!)
      final lookingRight = f.yawY < -14;
      final lookingLeft = f.yawY > 14;
      final badLeadRoom = (lookingRight && f.centerX > 0.62) ||
          (lookingLeft && f.centerX < 0.38);
      results.add(CinemaRuleResult(
        id: 'lead_room',
        name: 'Lead / Looking Room',
        passed: !badLeadRoom,
        tip: badLeadRoom
            ? 'Leave open space in the direction they face'
            : 'Natural looking room',
        spokenTip: tr(
          en: 'Give more open space on the side the subject is looking toward.',
          hi: 'जिस तरफ़ चेहरा मुड़ा है, उधर थोड़ी ज़्यादा खाली जगह रखें।',
          pa: 'ਜਿਸ ਪਾਸੇ ਚਿਹਰਾ ਮੁੜਿਆ ਹੈ, ਉੱਧਰ ਥੋੜ੍ਹੀ ਖਾਲੀ ਜਗ੍ਹਾ ਰੱਖੋ।',
        ),
        priority: 3,
      ));

      // 10. Lens Distortion Rule (avoid 0.5x ultra-wide close-up on faces!)
      final wideFaceWarn = activeLens == '0.5x' && f.heightFrac > 0.30;
      results.add(CinemaRuleResult(
        id: 'lens_distortion',
        name: 'Portrait Focal Length',
        passed: !wideFaceWarn,
        tip: wideFaceWarn
            ? '0.5x distorts faces close up — switch to 1x or 2x'
            : 'Flattering focal length ($activeLens)',
        spokenTip: tr(
          en: 'Switch from ultra wide to 1x lens so the face looks natural.',
          hi: 'चेहरे को नेचुरल रखने के लिए अल्ट्रा वाइड की जगह 1x लेंस यूज़ करें।',
          pa: 'ਚਿਹਰਾ ਨੈਚੁਰਲ ਰੱਖਣ ਲਈ 1x ਲੈਂਜ਼ ਤੇ ਆ ਜਾਓ।',
        ),
        priority: 4,
      ));
    }

    return results;
  }

  /// Overall Cinematography Rule Score (0..100).
  int computeRuleScore(List<CinemaRuleResult> results) {
    if (results.isEmpty) return 85;
    final passed = results.where((r) => r.passed).length;
    return ((passed / results.length) * 100).round().clamp(0, 100);
  }

  /// Picks the single highest-priority failing rule for calm earpiece voice coaching.
  CinemaRuleResult? pickTopPriorityIssue(List<CinemaRuleResult> results) {
    final failing = results.where((r) => !r.passed).toList();
    if (failing.isEmpty) return null;
    failing.sort((a, b) => b.priority.compareTo(a.priority));
    return failing.first;
  }
}
