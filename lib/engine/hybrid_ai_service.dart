import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/cine_models.dart';

/// Optional Hybrid Cloud AI Booster (Gemini 2.5 Flash free tier).
/// Only runs when the user flips the "Hybrid AI" switch ON and supplies an API key.
/// Automatically falls back to the 100% Offline Inbuilt AI if offline or if any error occurs.
class HybridAIService {
  static const String _endpoint =
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent';

  Future<ScenePlan?> enhanceWithCloudVision({
    required String apiKey,
    required Map<ScoutAngle, ScoutFrame> scoutFrames,
    required ScenePlan offlineBaseline,
  }) async {
    if (apiKey.trim().isEmpty || scoutFrames.isEmpty) return null;

    try {
      final parts = <Map<String, dynamic>>[
        {
          'text': '''
You are a master mobile cinematographer and director.
The user scanned their surroundings before shooting a cinematic video.
Offline sensor baseline:
- Scene: ${offlineBaseline.sceneType}
- FPS: ${offlineBaseline.settings.fps}, Shutter: ${offlineBaseline.settings.shutterLabel}, ISO: ${offlineBaseline.settings.iso}, WB: ${offlineBaseline.settings.whiteBalanceKelvin}K, EV: ${offlineBaseline.settings.exposureCompensationEv}

Inspect the attached location photos and return STRICT JSON ONLY (no markdown fences) with this exact structure:
{
  "headlineAdvice": "One punchy 1-sentence director instruction naming actual things you see in the location",
  "cinemaScore": 85,
  "tricks": [
    {"category": "Where to Shoot", "title": "Short title", "detail": "Exact spot & direction based on what is visible in the photos"},
    {"category": "Camera Angle", "title": "Short title", "detail": "Exact height, lens, and framing trick"},
    {"category": "Camera Movement", "title": "Short title", "detail": "Exact movement that fits this space"},
    {"category": "Pro Hack", "title": "Short title", "detail": "One specific lighting, clutter, or foreground trick for this exact room/place"}
  ]
}
'''
        }
      ];

      for (final entry in scoutFrames.entries) {
        parts.add({'text': 'View: ${entry.key.title}'});
        parts.add({
          'inline_data': {
            'mime_type': 'image/jpeg',
            'data': base64Encode(entry.value.jpegBytes),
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
      final text = data['candidates']?[0]?['content']?['parts']?[0]?['text']
          as String?;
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
        engineUsed: 'Hybrid AI (Offline Sensor + Gemini Vision)',
        sceneType: offlineBaseline.sceneType,
        cinemaScore:
            (parsed['cinemaScore'] as num?)?.toInt().clamp(40, 99) ??
                offlineBaseline.cinemaScore,
        headlineAdvice: (parsed['headlineAdvice'] ?? offlineBaseline.headlineAdvice)
            .toString(),
        settings: offlineBaseline.settings,
        tricks: tricks.isNotEmpty ? tricks : offlineBaseline.tricks,
        subjectMetrics: offlineBaseline.subjectMetrics,
      );
    } catch (_) {
      // Seamless fallback to 100% offline plan
      return null;
    }
  }
}
