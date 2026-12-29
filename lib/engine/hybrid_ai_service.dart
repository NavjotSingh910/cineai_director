import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/cine_models.dart';

/// Optional Hybrid Cloud AI Booster (Gemini 2.5 Flash free tier).
/// Only runs when the user flips the "Hybrid AI" switch ON and provides an API key.
/// Automatically falls back to the 100% Offline Inbuilt AI if offline or on any error.
class HybridAIService {
  static const String _endpoint =
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent';

  Future<ScenePlan?> enhanceWithCloudVision({
    required String apiKey,
    required List<PanSample> panSamples,
    required ScenePlan offlineBaseline,
    ShotIntent intent = ShotIntent.auto,
    DirectorLanguage language = DirectorLanguage.english,
  }) async {
    final frames = panSamples.where((s) => s.jpegBytes != null).toList();
    if (apiKey.trim().isEmpty || frames.isEmpty) return null;

    // Pick up to 4 evenly spaced keyframes across the 360° pan sweep
    final selected = <PanSample>[];
    if (frames.length <= 4) {
      selected.addAll(frames);
    } else {
      for (int i = 0; i < 4; i++) {
        final idx = ((i * (frames.length - 1)) / 3).round();
        selected.add(frames[idx]);
      }
    }

    try {
      final mapInfo = offlineBaseline.surroundingsMap;
      final parts = <Map<String, dynamic>>[
        {
          'text': '''
You are a master mobile cinematographer and practical video coach.
The user just performed a live 360° pan scout of their location.
Reply strictly in ${language.label} (keep short, punchy, practical—no jargon).
User Shot Intent: ${intent.fullLabel} (${intent.subtitle})
Offline on-device sensor + ML Kit summary:
- Scene: ${offlineBaseline.sceneType}
- Key Light angle: ${mapInfo?.keyLightYawDeg.round() ?? 0}°
- Cleanest Background angle: ${mapInfo?.cleanestBgYawDeg.round() ?? 0}°
- Face detected: ${mapInfo?.hasFaceDetected ?? false}
- Locked Hardware: ${offlineBaseline.settings.fps}fps, ${offlineBaseline.settings.shutterLabel}, ISO ${offlineBaseline.settings.iso}, WB ${offlineBaseline.settings.whiteBalanceKelvin}K, EV ${offlineBaseline.settings.exposureCompensationEv}

Inspect the attached 360° keyframe photos and return STRICT JSON ONLY (no markdown fences):
{
  "headlineAdvice": "One punchy 1-sentence director instruction naming actual objects/screens/windows you see",
  "cinemaScore": 86,
  "tricks": [
    {"category": "Where to Shoot", "title": "Short title", "detail": "Exact spot & angle using visible room/outdoor landmarks"},
    {"category": "Clutter & Lighting Fix", "title": "Short title", "detail": "Exact cables/bottles/glare/screen/lamp trick for THIS scene"},
    {"category": "Camera Movement", "title": "Short title", "detail": "Exact move (push-in, orbit, pull-back, lock-off) suited to this space"},
    {"category": "Pro Hack", "title": "Short title", "detail": "One memorable Netflix-style depth or framing trick for this shot"}
  ]
}
'''
        }
      ];

      for (final sample in selected) {
        parts.add({'text': 'Pan angle: ${sample.yawDeg.round()}°'});
        parts.add({
          'inline_data': {
            'mime_type': 'image/jpeg',
            'data': base64Encode(sample.jpegBytes!),
          }
        });
      }

      final response = await http
          .post(
            Uri.parse('$_endpoint?key=${apiKey.trim()}'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {'parts': parts}
              ],
              'generationConfig': {
                'temperature': 0.4,
                'responseMimeType': 'application/json',
              }
            }),
          )
          .timeout(const Duration(seconds: 12));

      if (response.statusCode != 200) return null;

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final text =
          data['candidates']?[0]?['content']?['parts']?[0]?['text'] as String?;
      if (text == null || text.isEmpty) return null;

      final parsed = jsonDecode(text) as Map<String, dynamic>;
      final rawTricks = (parsed['tricks'] as List<dynamic>? ?? []);
      final tricks = rawTricks
          .map((t) => DirectorTrick(
                category: (t['category'] ?? 'Pro Tip').toString(),
                title: (t['title'] ?? '').toString(),
                detail: (t['detail'] ?? '').toString(),
              ))
          .where((t) => t.title.isNotEmpty)
          .toList();

      return ScenePlan(
        engineUsed: 'Hybrid AI (Offline ML + Gemini Vision)',
        sceneType: offlineBaseline.sceneType,
        cinemaScore:
            (parsed['cinemaScore'] as num?)?.toInt().clamp(40, 99) ??
                offlineBaseline.cinemaScore,
        headlineAdvice:
            (parsed['headlineAdvice'] ?? offlineBaseline.headlineAdvice)
                .toString(),
        voiceSummary: offlineBaseline.voiceSummary,
        settings: offlineBaseline.settings,
        tricks: tricks.isNotEmpty ? tricks : offlineBaseline.tricks,
        subjectMetrics: offlineBaseline.subjectMetrics,
        surroundingsMap: offlineBaseline.surroundingsMap,
      );
    } catch (_) {
      return null;
    }
  }
}
