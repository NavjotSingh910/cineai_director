import 'package:flutter_tts/flutter_tts.dart';
import '../models/cine_models.dart';

/// Priority 4: Hands-Free Spoken Voice Director (100% Offline TTS).
/// Supports English (en-IN), Hindi (hi-IN), and Punjabi (pa-IN) with cooldown throttling
/// so spoken cues stay helpful and never spam while framing a shot.
class VoiceDirectorService {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;
  DateTime _lastSpeakAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastMessage = '';
  DirectorLanguage _language = DirectorLanguage.english;

  Future<void> init(DirectorLanguage language) async {
    _language = language;
    try {
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      await _tts.setSpeechRate(0.48);
      await _tts.setLanguage(language.locale);
      _initialized = true;
    } catch (_) {
      _initialized = false;
    }
  }

  Future<void> setLanguage(DirectorLanguage language) async {
    _language = language;
    if (!_initialized) {
      await init(language);
      return;
    }
    try {
      await _tts.setLanguage(language.locale);
    } catch (_) {}
  }

  DirectorLanguage get language => _language;

  Future<void> speak(String text, {bool force = false}) async {
    if (text.trim().isEmpty) return;
    if (!_initialized) {
      await init(_language);
    }
    final now = DateTime.now();
    if (!force &&
        (text == _lastMessage && now.difference(_lastSpeakAt).inSeconds < 12 ||
            now.difference(_lastSpeakAt).inSeconds < 5)) {
      return;
    }
    _lastMessage = text;
    _lastSpeakAt = now;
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
