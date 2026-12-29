import 'package:flutter_tts/flutter_tts.dart';
import '../models/cine_models.dart';

/// Smart Neural Voice Director (v4.0) with:
///  - Real installed voice discovery (`getVoices` / `getLanguages`) — picks the clearest
///    Google/neural voice instead of robotic defaults!
///  - Bulletproof Punjabi fallback chain: `pa-IN` -> `pa` -> clear `hi-IN` -> `en-IN`
///    (NEVER stays silent on Samsung / budget tablets that don't ship Punjabi voice packs!)
///  - Headphone Earpiece live cue throttling (per-cue cooldown so it whispers calmly
///    like a real film director without ever repeating annoyingly).
class VoiceDirectorService {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;
  DirectorLanguage _language = DirectorLanguage.english;
  String _activeVoiceSummary = 'Default English';
  bool _usingFallbackForPunjabi = false;
  bool _punjabiInstalled = false;

  final Map<String, DateTime> _lastCueTimes = {};
  DateTime _lastAnySpeakAt = DateTime.fromMillisecondsSinceEpoch(0);

  String get activeVoiceSummary => _activeVoiceSummary;
  bool get usingFallbackForPunjabi => _usingFallbackForPunjabi;
  bool get punjabiInstalled => _punjabiInstalled;
  DirectorLanguage get language => _language;

  Future<void> init(DirectorLanguage language) async {
    _language = language;
    try {
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.02);
      await _tts.setSpeechRate(0.50);
      await _tts.awaitSpeakCompletion(false);
      await _configureBestVoice(language);
      _initialized = true;
    } catch (_) {
      _initialized = false;
      _activeVoiceSummary = 'TTS unavailable on device';
    }
  }

  Future<void> setLanguage(DirectorLanguage language) async {
    _language = language;
    if (!_initialized) {
      await init(language);
      return;
    }
    await _configureBestVoice(language);
  }

  Future<void> _configureBestVoice(DirectorLanguage target) async {
    try {
      final rawLangs = await _tts.getLanguages;
      final availableLangs = (rawLangs is List)
          ? rawLangs.map((e) => e.toString().toLowerCase()).toList()
          : <String>[];

      _punjabiInstalled = availableLangs.any(
        (l) => l.startsWith('pa-') || l == 'pa' || l.startsWith('pa_'),
      );

      final rawVoices = await _tts.getVoices;
      final voices = (rawVoices is List)
          ? rawVoices.whereType<Map<dynamic, dynamic>>().toList()
          : <Map<dynamic, dynamic>>[];

      // Build smart fallback order
      List<String> candidates;
      switch (target) {
        case DirectorLanguage.punjabi:
          candidates = ['pa-IN', 'pa_IN', 'pa', 'hi-IN', 'hi_IN', 'en-IN'];
          break;
        case DirectorLanguage.hindi:
          candidates = ['hi-IN', 'hi_IN', 'hi', 'en-IN'];
          break;
        case DirectorLanguage.english:
          candidates = ['en-IN', 'en-US', 'en-GB', 'en'];
          break;
      }

      Map<dynamic, dynamic>? bestVoice;
      String chosenLocale = candidates.first;

      for (final loc in candidates) {
        final normLoc = loc.toLowerCase().replaceAll('_', '-');
        final matching = voices.where((v) {
          final vLoc = (v['locale'] ?? '').toString().toLowerCase().replaceAll('_', '-');
          return vLoc == normLoc || vLoc.startsWith('$normLoc-');
        }).toList();

        if (matching.isNotEmpty) {
          // Prefer high-quality neural / Google / network voices over basic local voices
          matching.sort((a, b) => _voiceQualityScore(b).compareTo(_voiceQualityScore(a)));
          bestVoice = matching.first;
          chosenLocale = (bestVoice['locale'] ?? loc).toString();
          break;
        }
        if (availableLangs.any((l) => l.replaceAll('_', '-').startsWith(normLoc))) {
          chosenLocale = loc;
          break;
        }
      }

      _usingFallbackForPunjabi = target == DirectorLanguage.punjabi &&
          !chosenLocale.toLowerCase().startsWith('pa');

      if (bestVoice != null) {
        await _tts.setVoice({
          'name': bestVoice['name'].toString(),
          'locale': bestVoice['locale'].toString(),
        });
        await _tts.setLanguage(bestVoice['locale'].toString());
        final nameShort = bestVoice['name'].toString();
        _activeVoiceSummary = _usingFallbackForPunjabi
            ? 'Punjabi pack missing → using clear $chosenLocale ($nameShort)'
            : '$chosenLocale ($nameShort)';
      } else {
        await _tts.setLanguage(chosenLocale);
        _activeVoiceSummary = _usingFallbackForPunjabi
            ? 'Punjabi pack missing → using clear $chosenLocale'
            : chosenLocale;
      }
      await _tts.setSpeechRate(target == DirectorLanguage.english ? 0.50 : 0.48);
    } catch (_) {
      _usingFallbackForPunjabi = target == DirectorLanguage.punjabi;
      try {
        await _tts.setLanguage(
          _usingFallbackForPunjabi ? 'hi-IN' : target.locale,
        );
      } catch (_) {}
      _activeVoiceSummary = _usingFallbackForPunjabi
          ? 'Punjabi unavailable → Hindi fallback'
          : target.locale;
    }
  }

  int _voiceQualityScore(Map<dynamic, dynamic> voice) {
    final name = (voice['name'] ?? '').toString().toLowerCase();
    int score = 0;
    if (name.contains('network')) score += 40;
    if (name.contains('neural') || name.contains('wavenet')) score += 35;
    if (name.contains('google')) score += 20;
    if (name.contains('hie') || name.contains('hid') || name.contains('hia')) score += 10;
    if (name.contains('espeak')) score -= 50;
    return score;
  }

  /// Speaks a test sample immediately so user can verify Hindi/Punjabi/English audio.
  Future<void> speakTestSample() async {
    String text;
    if (_language == DirectorLanguage.punjabi && !_usingFallbackForPunjabi) {
      text = 'ਸਤਿ ਸ੍ਰੀ ਅਕਾਲ! ਸਿਨੇ ਏ ਆਈ ਡਾਇਰੈਕਟਰ ਤਿਆਰ ਹੈ। ਹੈੱਡਫੋਨ ਲਗਾਓ ਤੇ ਸ਼ਾਨਦਾਰ ਸ਼ੂਟ ਕਰੋ।';
    } else if (_language == DirectorLanguage.hindi || _usingFallbackForPunjabi) {
      text = 'नमस्ते! सिने ए आई डायरेक्टर तैयार है। हेडफोन लगाकर शूट करें, मैं लाइव गाइड करूंगी।';
    } else {
      text = 'Cine AI Director ready. Put on headphones for live cinematography coaching.';
    }
    await speak(text, force: true);
  }

  /// Calm earpiece director cue with smart per-cue cooldown (never spams!).
  Future<void> speakEarpieceCue(String text, {required String cueKey}) async {
    final now = DateTime.now();
    // Global minimum gap of 7 seconds between any two live cues
    if (now.difference(_lastAnySpeakAt).inSeconds < 7) return;
    // Per-rule minimum gap of 18 seconds so the same tip doesn't repeat annoyingly
    final lastKey = _lastCueTimes[cueKey];
    if (lastKey != null && now.difference(lastKey).inSeconds < 18) return;

    _lastCueTimes[cueKey] = now;
    await speak(text, force: true);
  }

  Future<void> speak(String text, {bool force = false}) async {
    if (text.trim().isEmpty) return;
    if (!_initialized) {
      await init(_language);
    }
    final now = DateTime.now();
    if (!force && now.difference(_lastAnySpeakAt).inSeconds < 6) {
      return;
    }
    _lastAnySpeakAt = now;
    try {
      await _tts.stop();
      await _tts.speak(text);
    } catch (_) {}
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
