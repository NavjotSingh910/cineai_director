import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'engine/cinema_rules_engine.dart';
import 'engine/hybrid_ai_service.dart';
import 'engine/offline_cine_ai.dart';
import 'models/cine_models.dart';
import 'services/camera_hardware_bridge.dart';
import 'services/voice_director_service.dart';
import 'widgets/cinema_overlays.dart';
import 'widgets/director_sheets.dart';
import 'widgets/pro_wheel_slider.dart';
import 'widgets/take_report_banner.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFF0A0B0E),
    ),
  );
  runApp(const CineAIDirectorApp());
}

class CineAIDirectorApp extends StatelessWidget {
  const CineAIDirectorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CineAI Director',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF080A0D),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFFFB020),
          secondary: Color(0xFF38BDF8),
          surface: Color(0xFF12161F),
        ),
      ),
      home: const CinemaHomeScreen(),
    );
  }
}

enum _WheelControl { none, fps, shutter, iso, wb, ev, focus, lut }

class CinemaHomeScreen extends StatefulWidget {
  const CinemaHomeScreen({super.key});

  @override
  State<CinemaHomeScreen> createState() => _CinemaHomeScreenState();
}

class _CinemaHomeScreenState extends State<CinemaHomeScreen>
    with WidgetsBindingObserver {
  final OfflineCineAI _offlineAI = OfflineCineAI();
  final CinemaRulesEngine _rulesEngine = CinemaRulesEngine();
  final HybridAIService _hybridAI = HybridAIService();
  final CameraHardwareBridge _hw = CameraHardwareBridge();
  final VoiceDirectorService _voice = VoiceDirectorService();

  static const List<int> _isoSteps = [
    50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200
  ];
  static const List<int> _shutterDenoms = [
    24, 25, 30, 48, 50, 60, 96, 100, 120, 160, 200, 250, 320, 500, 750, 1000, 2000
  ];
  static const List<int> _kelvinSteps = [
    2800, 3000, 3200, 3400, 3600, 3800, 4000, 4200, 4400, 4600, 4800, 5000,
    5200, 5400, 5600, 5800, 6000, 6200, 6500, 6800, 7200, 7500
  ];
  static const List<double> _evSteps = [
    -2.0, -1.7, -1.3, -1.0, -0.7, -0.3, 0.0, 0.3, 0.7, 1.0, 1.3, 1.7, 2.0
  ];

  // Permissions & Hardware
  bool _permissionsGranted = false;
  CameraCapabilities _caps = const CameraCapabilities();
  ProCameraSettings _settings = const ProCameraSettings(
    manualMode: false,
    fps: 24,
    shutterLabel: '1/50s',
    shutterNs: 20000000,
    iso: 100,
    wbMode: 'auto',
    rawSensorWb: false,
    whiteBalanceKelvin: 5200,
    exposureCompensationEv: -0.3,
    aeLocked: false,
    awbLocked: false,
    lensRecommendation: '1x Main',
    focusMode: 'AF-C / Lock',
    colorProfile: 'Natural Rec.709 (Factory Safe)',
  );
  bool _proControlsExpanded = false;
  String _activeLens = '1x';
  String _hwStatus = 'Initializing Camera2 Pro...';

  // Hybrid AI + Preferences (Offline by default!)
  bool _hybridEnabled = false;
  String _geminiApiKey = '';
  bool _india50Hz = true;
  bool _voiceEnabled = false;
  bool _autoAdaptLight = true;
  bool _earpieceAutoMonitor = true;
  AudioCaptureMode _audioMode = AudioCaptureMode.studio;
  DirectorLanguage _language = DirectorLanguage.english;
  List<CinemaRuleResult> _lastRules = const [];

  // Viewfinder Overlays
  bool _showGrid = true;
  bool _showAnamorphic = false;
  bool _showZebras = true;
  int _zebraThreshold = 232; // ~91% highlight
  bool _showPeaking = false;
  bool _showFaces = true;
  bool _rgbHistogram = true;
  _WheelControl _activeWheel = _WheelControl.none;

  // Live Telemetry & Sensors
  LiveTelemetry _telemetry = const LiveTelemetry();
  StreamSubscription<LiveTelemetry>? _telemetrySub;
  StreamSubscription<AccelerometerEvent>? _accelSub;
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  double _tiltDegrees = 0.0;
  bool _isFlatLay = false;
  DateTime? _lastGyroTime;

  // Smart Light-Change Auto-Rebalance tracker (prevents blowout when room light turns ON mid-shot!)
  double? _lockedBaselineLum;
  int _lightJumpTicks = 0;
  DateTime _lastRebalanceAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Tap-to-Focus Reticle
  Offset? _focusTapPoint;
  Timer? _focusHideTimer;
  double _basePinchZoom = 1.0;

  // Live 360° Pan Scout
  bool _isScouting = false;
  bool _isAnalyzing = false;
  double _scoutYawDeg = 0.0;
  double _scoutLastSampleYaw = -999.0;
  DateTime? _scoutStartTime;
  final List<PanSample> _panSamples = [];
  final List<double> _liveSectorLum = List<double>.filled(12, 110);
  final List<int> _liveSectorCnt = List<int>.filled(12, 0);
  Timer? _scoutTimer;
  ScenePlan? _activePlan;

  // Recording + v3.0 Smart Take Scoring & Timer
  bool _isRecording = false;
  int _recordSeconds = 0;
  Timer? _recordTimer;
  Timer? _takeSampleTimer;
  final List<RecordingSample> _takeSamples = [];
  TakeReport? _lastTakeReport;
  int _countdownSec = 0; // 0 = off, 3s, 5s
  int _countdownLeft = 0;
  Timer? _countdownTimer;
  double _liveShakeRate = 0.0;
  ShotIntent _shotIntent = ShotIntent.auto;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initAll();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _hw.pauseCamera();
    } else if (state == AppLifecycleState.resumed && _permissionsGranted) {
      _hw.resumeCamera();
    }
  }

  Future<void> _initAll() async {
    await _loadPrefs();
    await _voice.init(_language);
    _initSensors();
    await _requestPermissionsAndBoot();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final langIdx = (prefs.getInt('voice_lang') ?? 0)
        .clamp(0, DirectorLanguage.values.length - 1);
    setState(() {
      _hybridEnabled = prefs.getBool('hybrid_enabled') ?? false;
      _geminiApiKey = prefs.getString('gemini_api_key') ?? '';
      _india50Hz = prefs.getBool('india_50hz') ?? true;
      _voiceEnabled = prefs.getBool('voice_enabled') ?? false;
      _autoAdaptLight = prefs.getBool('auto_adapt') ?? true;
      _earpieceAutoMonitor = prefs.getBool('earpiece_monitor') ?? true;
      _language = DirectorLanguage.values[langIdx];
      _zebraThreshold = prefs.getInt('zebra_thresh') ?? 232;
      final aIdx = (prefs.getInt('audio_mode') ?? 0)
          .clamp(0, AudioCaptureMode.values.length - 1);
      _audioMode = AudioCaptureMode.values[aIdx];
    });
  }

  Future<void> _savePrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hybrid_enabled', _hybridEnabled);
    await prefs.setString('gemini_api_key', _geminiApiKey);
    await prefs.setBool('india_50hz', _india50Hz);
    await prefs.setBool('voice_enabled', _voiceEnabled);
    await prefs.setBool('auto_adapt', _autoAdaptLight);
    await prefs.setBool('earpiece_monitor', _earpieceAutoMonitor);
    await prefs.setInt('audio_mode', _audioMode.index);
    await prefs.setInt('voice_lang', _language.index);
    await prefs.setInt('zebra_thresh', _zebraThreshold);
  }

  Future<void> _requestPermissionsAndBoot() async {
    final statuses = await [Permission.camera, Permission.microphone].request();
    final camOk = statuses[Permission.camera]?.isGranted ?? false;
    if (!mounted) return;
    setState(() => _permissionsGranted = camOk);
    if (!camOk) {
      setState(() => _hwStatus = 'Camera permission required to shoot');
      return;
    }

    _telemetrySub?.cancel();
    _telemetrySub = _hw.telemetryStream.listen((t) {
      if (!mounted) return;
      final rules = _rulesEngine.evaluateAll(
        telemetry: t,
        settings: _settings,
        tiltDegrees: _tiltDegrees,
        isFlatLay: _isFlatLay,
        activeLens: _activeLens,
        language: _language,
        useHindiFallbackForPunjabi: _voice.usingFallbackForPunjabi,
      );
      setState(() {
        _telemetry = t;
        _lastRules = rules;
      });
      _checkSmartLightChange(t);
      _maybeSpeakEarpieceRule(t, rules);
    });

    final caps = await _hw.getHardwareCapabilities();
    if (!mounted) return;
    setState(() {
      _caps = caps;
      _settings = _settings.copyWith(
        // Default to Factory-Safe Auto Cinema so Samsung FE / budget phones look clean immediately!
        manualMode: false,
        wbMode: 'auto',
        rawSensorWb: false,
        fps: caps.supportedFps.contains(24) ? 24 : caps.supportedFps.first,
      );
      _hwStatus =
          'Camera2 ${caps.hardwareLevel} (${caps.deviceTier}) • FACTORY-SAFE COLOR READY';
    });

    await _hw.resumeCamera();
    await _syncAnalysisConfig();
    await _applyCurrentSettings();
  }

  void _initSensors() {
    _accelSub = accelerometerEventStream().listen((e) {
      final roll = _offlineAI.computeHorizonRollDeg(
        ax: e.x,
        ay: e.y,
        az: e.z,
      );
      if (!mounted) return;
      if (roll == null) {
        if (!_isFlatLay) setState(() => _isFlatLay = true);
        return;
      }
      // Butter-smooth low-pass filter across ALL 4 orientations (Portrait & Landscape!)
      final smoothed = _tiltDegrees + (roll - _tiltDegrees) * 0.28;
      if (_isFlatLay || (smoothed - _tiltDegrees).abs() > 0.22) {
        setState(() {
          _isFlatLay = false;
          _tiltDegrees = smoothed.clamp(-45.0, 45.0);
        });
      }
    });

    _gyroSub = gyroscopeEventStream().listen((e) {
      final now = DateTime.now();
      if (_lastGyroTime == null) {
        _lastGyroTime = now;
        return;
      }
      final dt = now.difference(_lastGyroTime!).inMicroseconds / 1000000.0;
      _lastGyroTime = now;
      if (!_isScouting || dt <= 0 || dt > 0.25) return;

      // Dominant horizontal pan axis across portrait/landscape
      final rotRate = math.max(e.y.abs(), e.x.abs());
      _liveShakeRate = (_liveShakeRate * 0.65) +
          (math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z) * 0.35);
      if (!_isScouting || rotRate < 0.08) return; // Ignore sensor noise floor
      final deltaDeg = rotRate * dt * (180.0 / math.pi);
      setState(() {
        _scoutYawDeg = (_scoutYawDeg + deltaDeg).clamp(0.0, 360.0);
      });
      if ((_scoutYawDeg - _scoutLastSampleYaw).abs() >= 24.0) {
        _capturePanSample(_scoutYawDeg);
      }
    });
  }

  Future<void> _syncAnalysisConfig() async {
    await _hw.setAnalysisConfig(
      zebras: _showZebras,
      peaking: _showPeaking || _settings.afMode == 'manual',
      faceDetection: _showFaces,
    );
  }

  Future<void> _applyCurrentSettings() async {
    if (_settings.aeLocked || _settings.manualMode) {
      _lockedBaselineLum = _telemetry.avgLum;
      _lightJumpTicks = 0;
    } else {
      _lockedBaselineLum = null;
      _lightJumpTicks = 0;
    }
    final msg = await _hw.applySettings(_settings);
    if (mounted) {
      setState(() => _hwStatus = msg);
    }
  }

  /// Automatically rescues exposure/WB if someone turns a room light ON/OFF or sun breaks out
  /// while AE/AWB is locked (fixes total white blowout seen in Tab S9 FE+ light-switch test!).
  Future<void> _checkSmartLightChange(LiveTelemetry t) async {
    if (_isScouting || !_autoAdaptLight) return;
    // Allow continuous smooth adaptation when lighting shifts significantly
    final baseline = _lockedBaselineLum ?? t.avgLum;
    _lockedBaselineLum ??= t.avgLum;
    final now = DateTime.now();
    if (now.difference(_lastRebalanceAt).inMilliseconds < 1500) return;

    final newEv = _offlineAI.detectLightChangeRebalance(
      lockedBaselineLum: baseline,
      current: t,
    );
    if (newEv != null) {
      _lightJumpTicks++;
      if (_lightJumpTicks >= 2) {
        _lightJumpTicks = 0;
        _lastRebalanceAt = now;
        _lockedBaselineLum = t.avgLum;
        final msg = await _hw.rebalanceExposure(ev: newEv, relock: false);
        if (!mounted) return;
        setState(() {
          _settings = _settings.copyWith(
            manualMode: false,
            aeLocked: false,
            awbLocked: false,
            wbMode: 'auto',
            rawSensorWb: false,
            exposureCompensationEv: newEv,
          );
          _hwStatus = '⚡ Auto-Adapted • $msg';
        });
      }
    } else {
      _lightJumpTicks = 0;
    }
  }

  /// Headphone Earpiece Live Director:
  /// Silently whispers the #1 cinematography rule fix into connected headphones/BT earbuds.
  /// SMART MIC GUARD: While recording, ONLY speaks when headphones/BT are connected so
  /// speaker sound NEVER leaks into the video's microphone track!
  void _maybeSpeakEarpieceRule(
    LiveTelemetry t,
    List<CinemaRuleResult> rules,
  ) {
    if (_isScouting || _isAnalyzing) return;
    final hpConnected = t.headphonesConnected;
    final shouldSpeakWhileRecording = hpConnected && _earpieceAutoMonitor;
    final shouldSpeakIdle =
        (hpConnected && _earpieceAutoMonitor) || _voiceEnabled;
    if (_isRecording && !shouldSpeakWhileRecording) return;
    if (!_isRecording && !shouldSpeakIdle) return;

    final topIssue = _rulesEngine.pickTopPriorityIssue(rules);
    if (topIssue != null) {
      _voice.speakEarpieceCue(topIssue.spokenTip, cueKey: topIssue.id);
    }
  }

  Future<void> _handleDoubleTapReset() async {
    HapticFeedback.mediumImpact();
    _lockedBaselineLum = null;
    _lightJumpTicks = 0;
    final msg = await _hw.resetToAuto();
    if (!mounted) return;
    setState(() {
      _settings = _settings.copyWith(
        manualMode: false,
        aeLocked: false,
        awbLocked: false,
        wbMode: 'auto',
        rawSensorWb: false,
        afMode: 'auto',
        exposureCompensationEv: -0.3,
        zoomRatio: 1.0,
      );
      _activeLens = '1x';
      _focusTapPoint = null;
      _hwStatus = msg;
    });
  }

  /// One-Tap AUTO CINEMA: Sets Highlight-Priority EV, Factory-Safe WB Lock, 50Hz Anti-Flicker,
  /// 24fps cadence, and locks exposure/focus so pull-backs never flicker or turn green.
  Future<void> _applyAutoCinema() async {
    HapticFeedback.mediumImpact();
    final tuned = _offlineAI.buildAutoCinemaSettings(
      telemetry: _telemetry,
      capabilities: _caps,
      current: _settings,
      india50HzGrid: _india50Hz,
      intent: _shotIntent,
      avgShakeRate: _liveShakeRate,
      lockNow: true,
    );
    setState(() => _settings = tuned);
    await _applyCurrentSettings();
    if (_voiceEnabled) {
      _voice.speak(
        '${_shotIntent.fullLabel} locked at ${tuned.exposureCompensationEv.toStringAsFixed(1)} EV, ${tuned.fps} fps.',
        force: true,
      );
    }
  }

  Future<void> _selectShotIntent(ShotIntent intent) async {
    HapticFeedback.selectionClick();
    setState(() => _shotIntent = intent);
    final tuned = _offlineAI.buildAutoCinemaSettings(
      telemetry: _telemetry,
      capabilities: _caps,
      current: _settings,
      india50HzGrid: _india50Hz,
      intent: intent,
      avgShakeRate: _liveShakeRate,
      lockNow: false,
    );
    setState(() => _settings = tuned);
    await _applyCurrentSettings();
  }

  void _cycleCountdown() {
    HapticFeedback.selectionClick();
    setState(() {
      _countdownSec = _countdownSec == 0 ? 3 : (_countdownSec == 3 ? 5 : 0);
    });
  }

  /// One-Tap AE/AF/AWB LOCK toggle right on the viewfinder rail.
  Future<void> _toggleExposureLock() async {
    HapticFeedback.selectionClick();
    final nextLock = !_settings.aeLocked;
    setState(() {
      _settings = _settings.copyWith(
        aeLocked: nextLock,
        awbLocked: nextLock,
        afMode: nextLock ? 'locked' : 'auto',
      );
    });
    await _applyCurrentSettings();
  }

  // --- LIVE 360° PAN SCOUT ---
  void _start360Scout() {
    if (_isRecording) return;
    HapticFeedback.mediumImpact();
    _panSamples.clear();
    for (int i = 0; i < 12; i++) {
      _liveSectorLum[i] = 110;
      _liveSectorCnt[i] = 0;
    }
    setState(() {
      _activeWheel = _WheelControl.none;
      _isScouting = true;
      _scoutYawDeg = 0.0;
      _scoutLastSampleYaw = -999.0;
      _scoutStartTime = DateTime.now();
      _hwStatus = 'Slowly pan phone 360° around your location...';
    });
    if (_voiceEnabled) {
      _voice.speak('Slowly rotate in a circle to scan your surroundings',
          force: true);
    }

    // Grab initial sample right away
    _capturePanSample(0.0);

    // Fallback timed auto-sampler (also advances if phone lacks gyroscope)
    _scoutTimer?.cancel();
    _scoutTimer = Timer.periodic(const Duration(milliseconds: 450), (_) {
      if (!_isScouting || !mounted) return;
      final elapsed =
          DateTime.now().difference(_scoutStartTime!).inMilliseconds / 1000.0;
      if (_scoutYawDeg < 10 && elapsed > 0.8) {
        setState(() {
          _scoutYawDeg = (elapsed * 55.0).clamp(0.0, 360.0);
        });
      }
      if ((_scoutYawDeg - _scoutLastSampleYaw).abs() >= 22.0) {
        _capturePanSample(_scoutYawDeg);
      }
      if (_scoutYawDeg >= 330.0 || elapsed >= 7.5 || _panSamples.length >= 14) {
        _finish360Scout();
      }
    });
  }

  Future<void> _capturePanSample(double yaw) async {
    _scoutLastSampleYaw = yaw;
    final jpeg = await _hw.captureScoutFrame(maxWidth: 640, quality: 75);
    final metrics = _telemetry.toFrameMetrics();
    final faceCount = _telemetry.faces.length;
    final faceLum =
        faceCount > 0 ? _telemetry.faces.first.faceLum : -1.0;

    final sector = (((yaw % 360) + 360) % 360 ~/ 30).clamp(0, 11);
    _liveSectorCnt[sector]++;
    _liveSectorLum[sector] =
        ((_liveSectorLum[sector] * (_liveSectorCnt[sector] - 1)) +
                metrics.avgLuminance) /
            _liveSectorCnt[sector];

    _panSamples.add(PanSample(
      yawDeg: yaw,
      metrics: metrics,
      jpegBytes: jpeg,
      faceCount: faceCount,
      primaryFaceLum: faceLum,
    ));
  }

  Future<void> _finish360Scout() async {
    _scoutTimer?.cancel();
    if (!_isScouting) return;
    HapticFeedback.heavyImpact();
    setState(() {
      _isScouting = false;
      _isAnalyzing = true;
      _hwStatus = _hybridEnabled
          ? 'Building plan (Offline ML + Hybrid Gemini Vision)...'
          : 'Building plan (100% Offline ML + 360° Sensor)...';
    });

    final style = ShootStyle.values.firstWhere(
      (s) => s.fps == _settings.fps,
      orElse: () => ShootStyle.cinematic24,
    );

    final offlinePlan = _offlineAI.buildPlanFrom360Scout(
      samples: List<PanSample>.from(_panSamples),
      style: style,
      capabilities: _caps,
      india50HzGrid: _india50Hz,
      language: _language,
      intent: _shotIntent,
      preferredLut: _settings.lut,
      recordQuality: _settings.recordQuality,
    );

    ScenePlan finalPlan = offlinePlan;
    if (_hybridEnabled && _geminiApiKey.trim().isNotEmpty) {
      final hybrid = await _hybridAI.enhanceWithCloudVision(
        apiKey: _geminiApiKey,
        panSamples: _panSamples,
        offlineBaseline: offlinePlan,
        intent: _shotIntent,
        language: _language,
      );
      if (hybrid != null) {
        finalPlan = hybrid;
      }
    }

    setState(() {
      _settings = finalPlan.settings;
      _activePlan = finalPlan;
      _isAnalyzing = false;
    });
    await _applyCurrentSettings();

    if (_voiceEnabled && finalPlan.voiceSummary.isNotEmpty) {
      _voice.speak(finalPlan.voiceSummary, force: true);
    }

    if (!mounted) return;
    showDirectorPlanSheet(
      context: context,
      plan: finalPlan,
      liveRules: _lastRules,
      onSpeakPlan: () => _voice.speak(finalPlan.voiceSummary, force: true),
    );
  }

  void _cancelScout() {
    _scoutTimer?.cancel();
    setState(() {
      _isScouting = false;
      _hwStatus = 'Scout cancelled';
    });
  }

  // --- RECORDING (with Countdown Timer + Live Stability Sampling + Instant Take Report) ---
  Future<void> _toggleRecording() async {
    if (_countdownLeft > 0) {
      _countdownTimer?.cancel();
      setState(() => _countdownLeft = 0);
      return;
    }
    HapticFeedback.mediumImpact();
    if (_isRecording) {
      _recordTimer?.cancel();
      _takeSampleTimer?.cancel();
      final recordedDur = _recordSeconds;
      final res = await _hw.stopRecording();
      final name = (res['name'] ?? 'clip.mp4').toString();
      final report = _offlineAI.evaluateRecordedTake(
        samples: List<RecordingSample>.from(_takeSamples),
        durationSec: recordedDur,
        language: _language,
      );
      setState(() {
        _isRecording = false;
        _recordSeconds = 0;
        // Native stopRecording resets AE/AWB locks cleanly to avoid Samsung green chroma leak
        _settings = _settings.copyWith(
          aeLocked: false,
          awbLocked: false,
          rawSensorWb: false,
          wbMode: 'auto',
        );
        _lockedBaselineLum = null;
        _lastTakeReport = res['ok'] == true ? report : null;
        _hwStatus = res['ok'] == true
            ? 'Saved: $name (Score ${report.score}/100)'
            : 'Stop warning: ${res['error'] ?? 'check clip'}';
      });
      if (_voiceEnabled && res['ok'] == true) {
        _voice.speak('Take score ${report.score} out of 100. ${report.verdict}.',
            force: true);
      }
    } else if (_countdownSec > 0) {
      setState(() {
        _countdownLeft = _countdownSec;
        _lastTakeReport = null;
      });
      _countdownTimer?.cancel();
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        HapticFeedback.selectionClick();
        if (_countdownLeft <= 1) {
          t.cancel();
          setState(() => _countdownLeft = 0);
          _beginActualRecording();
        } else {
          setState(() => _countdownLeft--);
        }
      });
    } else {
      await _beginActualRecording();
    }
  }

  Future<void> _beginActualRecording() async {
    _takeSamples.clear();
    final res = await _hw.startRecording(
      quality: _settings.recordQuality,
      fps: _settings.fps,
      audioMode: _audioMode.nativeKey,
    );
    if (res['ok'] == true) {
      setState(() {
        _isRecording = true;
        _recordSeconds = 0;
        _lastTakeReport = null;
        _activeWheel = _WheelControl.none;
      });
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _recordSeconds++);
      });
      _takeSampleTimer =
          Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (!_isRecording) return;
        _takeSamples.add(RecordingSample(
          highlightClipPct: _telemetry.highlightClipPct,
          shadowClipPct: _telemetry.shadowClipPct,
          avgLum: _telemetry.avgLum,
          focusSharpness: _telemetry.focusSharpness,
          tiltDegAbs: _tiltDegrees.abs(),
          shakeRate: _liveShakeRate,
        ));
      });
    } else {
      setState(() => _hwStatus = 'REC failed: ${res['error'] ?? 'unknown'}');
    }
  }

  Future<void> _applyTakeFix() async {
    final report = _lastTakeReport;
    if (report == null) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _settings = _settings.copyWith(
        exposureCompensationEv:
            (_settings.exposureCompensationEv + report.suggestedEvDelta)
                .clamp(-2.0, 2.0),
        aeLocked: report.suggestLock ? true : _settings.aeLocked,
        awbLocked: report.suggestLock ? true : _settings.awbLocked,
      );
      _lastTakeReport = null;
    });
    await _applyCurrentSettings();
  }

  // --- LENS / FOCUS / ZOOM ---
  Future<void> _switchLens(String role) async {
    HapticFeedback.selectionClick();
    final res = await _hw.switchLens(role);
    if (res['ok'] == true) {
      setState(() {
        _activeLens = role;
        _settings = _settings.copyWith(
          zoomRatio: (res['zoom'] as num?)?.toDouble() ?? 1.0,
        );
      });
      await _applyCurrentSettings();
    } else if (res['reason'] != null) {
      setState(() => _hwStatus = res['reason'].toString());
    }
  }

  Future<void> _handleTapToFocus(TapUpDetails details, BoxConstraints box) async {
    final nx = (details.localPosition.dx / box.maxWidth).clamp(0.05, 0.95);
    final ny = (details.localPosition.dy / box.maxHeight).clamp(0.05, 0.95);
    setState(() {
      _focusTapPoint = Offset(nx, ny);
      _settings = _settings.copyWith(afMode: 'auto');
    });
    await _hw.setFocusPoint(nx, ny);
    _focusHideTimer?.cancel();
    _focusHideTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _focusTapPoint = null);
    });
  }

  void _toggleHybridQuick() {
    HapticFeedback.selectionClick();
    final next = !_hybridEnabled;
    setState(() {
      _hybridEnabled = next;
      _hwStatus = next
          ? (_geminiApiKey.trim().isEmpty
              ? 'HYBRID ON — Add free Gemini key in Settings for cloud boost'
              : 'HYBRID AI ON — Offline ML + Gemini Vision')
          : '100% OFFLINE AI — Zero internet mode';
    });
    _savePrefs();
    if (next && _geminiApiKey.trim().isEmpty) {
      _openSettingsSheet();
    }
  }

  Future<void> _openClipsSheet() async {
    final clips = await _hw.getLastClips();
    if (!mounted) return;
    showClipsSheet(context: context, clips: clips);
  }

  void _openSettingsSheet() {
    final keyCtrl = TextEditingController(text: _geminiApiKey);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF10131A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModal) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 18,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'CineAI Pro Settings',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Hybrid Cloud AI (Gemini 2.5 Flash)'),
                      subtitle: Text(
                        _hybridEnabled
                            ? 'ON — Boosts offline ML with cloud vision Coaching'
                            : 'OFF — 100% Offline Inbuilt AI only',
                        style:
                            const TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      value: _hybridEnabled,
                      activeColor: const Color(0xFF38BDF8),
                      onChanged: (v) {
                        setModal(() => _hybridEnabled = v);
                        setState(() => _hybridEnabled = v);
                        _savePrefs();
                      },
                    ),
                    if (_hybridEnabled) ...[
                      TextField(
                        controller: keyCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Free Gemini API Key (Google AI Studio)',
                          hintText: 'AIza...',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (v) {
                          _geminiApiKey = v.trim();
                          _savePrefs();
                        },
                      ),
                      const SizedBox(height: 8),
                    ],
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('50Hz Anti-Flicker (India LEDs)'),
                      subtitle: const Text(
                        'Locks 1/50s or 1/100s indoors to stop tube-light bands',
                        style: TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      value: _india50Hz,
                      activeColor: const Color(0xFFFFB020),
                      onChanged: (v) {
                        setModal(() => _india50Hz = v);
                        setState(() {
                          _india50Hz = v;
                          _settings = _settings.copyWith(antiFlicker50Hz: v);
                        });
                        _savePrefs();
                        _applyCurrentSettings();
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Continuous Auto-Adapt Lighting'),
                      subtitle: const Text(
                        'Automatically re-balances EV & WB whenever room lights turn on/off',
                        style: TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      value: _autoAdaptLight,
                      activeColor: const Color(0xFF10B981),
                      onChanged: (v) {
                        setModal(() => _autoAdaptLight = v);
                        setState(() => _autoAdaptLight = v);
                        _savePrefs();
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Headphone Live Director'),
                      subtitle: Text(
                        _telemetry.headphonesConnected
                            ? 'Connected (${_telemetry.activeMicLabel}) — whispers tips silently while recording'
                            : 'Auto-activates whenever wired or Bluetooth headphones connect',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.white60),
                      ),
                      value: _earpieceAutoMonitor,
                      activeColor: const Color(0xFF38BDF8),
                      onChanged: (v) {
                        setModal(() => _earpieceAutoMonitor = v);
                        setState(() => _earpieceAutoMonitor = v);
                        _savePrefs();
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Spoken Voice Director (Speaker/Idle)'),
                      subtitle: const Text(
                        'Always stays silent during REC unless headphones are connected',
                        style: TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      value: _voiceEnabled,
                      activeColor: const Color(0xFFFFB020),
                      onChanged: (v) {
                        setModal(() => _voiceEnabled = v);
                        setState(() => _voiceEnabled = v);
                        _savePrefs();
                      },
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Voice Language',
                            style: TextStyle(fontSize: 14)),
                        DropdownButton<DirectorLanguage>(
                          value: _language,
                          dropdownColor: const Color(0xFF171C26),
                          items: DirectorLanguage.values
                              .map((l) => DropdownMenuItem(
                                    value: l,
                                    child: Text(l.label,
                                        style: const TextStyle(fontSize: 13)),
                                  ))
                              .toList(),
                          onChanged: (val) async {
                            if (val == null) return;
                            await _voice.setLanguage(val);
                            setModal(() => _language = val);
                            setState(() => _language = val);
                            _savePrefs();
                          },
                        ),
                      ],
                    ),
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF171C26),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Active Voice: ${_voice.activeVoiceSummary}',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.white70),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () => _voice.speakTestSample(),
                                icon: const Icon(Icons.volume_up, size: 15),
                                label: const Text('Test Voice',
                                    style: TextStyle(fontSize: 11.5)),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => _hw.openTtsSettings(),
                                icon: const Icon(Icons.download, size: 15),
                                label: const Text('Install Punjabi/Hindi',
                                    style: TextStyle(fontSize: 11.5)),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Audio Recording Mode',
                            style: TextStyle(fontSize: 14)),
                        DropdownButton<AudioCaptureMode>(
                          value: _audioMode,
                          dropdownColor: const Color(0xFF171C26),
                          items: AudioCaptureMode.values
                              .map((m) => DropdownMenuItem(
                                    value: m,
                                    child: Text(m.label,
                                        style: const TextStyle(fontSize: 12.5)),
                                  ))
                              .toList(),
                          onChanged: (val) {
                            if (val == null) return;
                            setModal(() => _audioMode = val);
                            setState(() => _audioMode = val);
                            _savePrefs();
                          },
                        ),
                      ],
                    ),
                    const Divider(color: Colors.white12, height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (_caps.deviceTier == 'PRO' &&
                            _caps.supportsManualPostProc)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Advanced Raw Sensor WB (LEVEL_3)'),
                            subtitle: const Text(
                              'OFF recommended for natural color on Samsung/budget devices',
                              style: TextStyle(
                                  fontSize: 12, color: Colors.white60),
                            ),
                            value: _settings.rawSensorWb,
                            activeColor: const Color(0xFFFFB020),
                            onChanged: (v) {
                              setModal(() => _settings = _settings.copyWith(
                                  rawSensorWb: v,
                                  wbMode: v ? 'manual' : 'preset'));
                              setState(() {});
                              _applyCurrentSettings();
                            },
                          ),
                        const Text('Video Resolution',
                            style: TextStyle(fontSize: 14)),
                        SegmentedButton<String>(
                          segments: [
                            const ButtonSegment(
                                value: '720p', label: Text('720p')),
                            const ButtonSegment(
                                value: '1080p', label: Text('1080p')),
                            ButtonSegment(
                              value: '4k',
                              enabled: _caps.supports4k,
                              label: const Text('4K'),
                            ),
                          ],
                          selected: {_settings.recordQuality},
                          onSelectionChanged: (sel) {
                            setModal(() => _settings =
                                _settings.copyWith(recordQuality: sel.first));
                            setState(() {});
                            _applyCurrentSettings();
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('2.39:1 CinemaScope Frame Guide'),
                      value: _showAnamorphic,
                      activeColor: const Color(0xFFFFB020),
                      onChanged: (v) {
                        setModal(() => _showAnamorphic = v);
                        setState(() => _showAnamorphic = v);
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('OIS / EIS Stabilization'),
                      value: _settings.stabilizationOn,
                      activeColor: const Color(0xFFFFB020),
                      onChanged: (v) {
                        setModal(() => _settings =
                            _settings.copyWith(stabilizationOn: v));
                        setState(() {});
                        _applyCurrentSettings();
                      },
                    ),
                    Row(
                      children: [
                        const Text('Zebra Level',
                            style: TextStyle(fontSize: 13)),
                        Expanded(
                          child: Slider(
                            min: 215,
                            max: 248,
                            divisions: 33,
                            value: _zebraThreshold.toDouble(),
                            activeColor: const Color(0xFFFFB020),
                            onChanged: (v) {
                              setModal(() => _zebraThreshold = v.round());
                              setState(() => _zebraThreshold = v.round());
                              _savePrefs();
                            },
                          ),
                        ),
                        Text(
                          '${((_zebraThreshold / 255.0) * 100).round()}%',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // Hardware Capability Diagnostics Card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF171C26),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Text(
                        'Camera2 Level: ${_caps.hardwareLevel} (${_caps.deviceTier})  •  Manual Sensor: ${_caps.supportsManualSensor ? "YES" : "NO"}\n'
                        'AE/AWB Lock: ${_caps.supportsAeLock ? "YES" : "NO"}/${_caps.supportsAwbLock ? "YES" : "NO"}  •  ISO: ${_caps.minIso}–${_caps.maxIso}\n'
                        'FPS: ${_caps.supportedFps.join("/")}  •  4K: ${_caps.supports4k ? "YES" : "NO"}  •  Lenses: ${_caps.lenses.length}',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.white70, height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildActiveWheel() {
    switch (_activeWheel) {
      case _WheelControl.fps:
        final fpsList = _caps.supportedFps.isNotEmpty
            ? _caps.supportedFps
            : [24, 30, 60];
        final idx = fpsList.indexOf(_settings.fps).clamp(0, fpsList.length - 1);
        return ProWheelSlider(
          label: 'FPS',
          displayValue: '${_settings.fps} fps',
          stepLabels: fpsList.map((f) => '$f').toList(),
          selectedIndex: idx,
          onChanged: (i) {
            final fps = fpsList[i];
            final shutterDenom = _india50Hz ? (fps >= 50 ? 100 : 50) : fps * 2;
            setState(() {
              _settings = _settings.copyWith(
                fps: fps,
                shutterLabel: '1/${shutterDenom}s',
                shutterNs: (1000000000 / shutterDenom).round(),
              );
            });
            _applyCurrentSettings();
          },
          onClose: () => setState(() => _activeWheel = _WheelControl.none),
        );

      case _WheelControl.shutter:
        final curDenom = _settings.shutterNs > 0
            ? (1000000000 / _settings.shutterNs).round()
            : 50;
        final idx = _closestIndex(_shutterDenoms, curDenom);
        return ProWheelSlider(
          label: 'SHUTTER',
          displayValue: _settings.shutterLabel,
          stepLabels: _shutterDenoms.map((d) => '1/$d').toList(),
          selectedIndex: idx,
          isAuto: !_settings.manualMode,
          onToggleAuto: () {
            setState(() => _settings =
                _settings.copyWith(manualMode: !_settings.manualMode));
            _applyCurrentSettings();
          },
          onChanged: (i) {
            final d = _shutterDenoms[i];
            setState(() {
              _settings = _settings.copyWith(
                manualMode: true,
                shutterLabel: '1/${d}s',
                shutterNs: (1000000000 / d).round(),
              );
            });
            _applyCurrentSettings();
          },
          onClose: () => setState(() => _activeWheel = _WheelControl.none),
        );

      case _WheelControl.iso:
        final allowed = _isoSteps
            .where((v) => v >= _caps.minIso && v <= _caps.maxIso)
            .toList();
        final list = allowed.isNotEmpty ? allowed : _isoSteps;
        final idx = _closestIndex(list, _settings.iso);
        return ProWheelSlider(
          label: 'ISO',
          displayValue: 'ISO ${_settings.iso}',
          stepLabels: list.map((v) => '$v').toList(),
          selectedIndex: idx,
          isAuto: !_settings.manualMode,
          onToggleAuto: () {
            setState(() => _settings =
                _settings.copyWith(manualMode: !_settings.manualMode));
            _applyCurrentSettings();
          },
          onChanged: (i) {
            setState(() => _settings =
                _settings.copyWith(manualMode: true, iso: list[i]));
            _applyCurrentSettings();
          },
          onClose: () => setState(() => _activeWheel = _WheelControl.none),
        );

      case _WheelControl.wb:
        final idx = _closestIndex(_kelvinSteps, _settings.whiteBalanceKelvin);
        return ProWheelSlider(
          label: 'WB KELVIN',
          displayValue: _settings.wbMode == 'auto'
              ? 'AWB'
              : '${_settings.whiteBalanceKelvin}K',
          stepLabels: _kelvinSteps.map((k) => '${k}K').toList(),
          selectedIndex: idx,
          isAuto: _settings.wbMode == 'auto',
          onToggleAuto: () {
            setState(() => _settings = _settings.copyWith(
                  wbMode: _settings.wbMode == 'auto' ? 'manual' : 'auto',
                ));
            _applyCurrentSettings();
          },
          onChanged: (i) {
            setState(() => _settings = _settings.copyWith(
                  wbMode: 'manual',
                  whiteBalanceKelvin: _kelvinSteps[i],
                ));
            _applyCurrentSettings();
          },
          onClose: () => setState(() => _activeWheel = _WheelControl.none),
        );

      case _WheelControl.ev:
        int idx = 6;
        double best = 999;
        for (int i = 0; i < _evSteps.length; i++) {
          final d = (_evSteps[i] - _settings.exposureCompensationEv).abs();
          if (d < best) {
            best = d;
            idx = i;
          }
        }
        return ProWheelSlider(
          label: 'EV BIAS',
          displayValue:
              '${_settings.exposureCompensationEv >= 0 ? "+" : ""}${_settings.exposureCompensationEv.toStringAsFixed(1)} EV',
          stepLabels: _evSteps
              .map((v) => v == 0 ? '0' : (v > 0 ? '+$v' : '$v'))
              .toList(),
          selectedIndex: idx,
          isAuto: !_settings.manualMode,
          onToggleAuto: () {
            setState(() => _settings =
                _settings.copyWith(manualMode: !_settings.manualMode));
            _applyCurrentSettings();
          },
          onChanged: (i) {
            setState(() => _settings = _settings.copyWith(
                  manualMode: false,
                  exposureCompensationEv: _evSteps[i],
                ));
            _applyCurrentSettings();
          },
          onClose: () => setState(() => _activeWheel = _WheelControl.none),
        );

      case _WheelControl.focus:
        final steps = List<String>.generate(
            21, (i) => i == 0 ? '∞' : (i == 20 ? 'MAC' : '${(i * 5)}%'));
        final idx = (_settings.focusDistance * 20).round().clamp(0, 20);
        return ProWheelSlider(
          label: 'FOCUS',
          displayValue: _settings.afMode == 'manual'
              ? 'MF ${(_settings.focusDistance * 100).round()}%'
              : 'AF-C',
          stepLabels: steps,
          selectedIndex: idx,
          isAuto: _settings.afMode != 'manual',
          onToggleAuto: () {
            setState(() {
              _settings = _settings.copyWith(
                afMode: _settings.afMode == 'manual' ? 'auto' : 'manual',
              );
              if (_settings.afMode == 'manual') _showPeaking = true;
            });
            _syncAnalysisConfig();
            _applyCurrentSettings();
          },
          onChanged: (i) {
            setState(() {
              _settings = _settings.copyWith(
                afMode: 'manual',
                focusDistance: i / 20.0,
              );
              _showPeaking = true;
            });
            _syncAnalysisConfig();
            _applyCurrentSettings();
          },
          onClose: () => setState(() => _activeWheel = _WheelControl.none),
        );

      case _WheelControl.lut:
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF0E1117).withOpacity(0.92),
            borderRadius: BorderRadius.circular(14),
            border:
                Border.all(color: const Color(0xFFFFB020).withOpacity(0.45)),
          ),
          child: Row(
            children: [
              const Text(
                'LUT',
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFFFB020)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: CineLut.values.map((lut) {
                      final active = _settings.lut == lut;
                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _settings = _settings.copyWith(lut: lut));
                        },
                        child: Container(
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: active
                                ? const Color(0xFFFFB020)
                                : const Color(0xFF1B202C),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            lut.fullName,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: active ? Colors.black : Colors.white,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
              GestureDetector(
                onTap: () => setState(() => _activeWheel = _WheelControl.none),
                child: const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.close, size: 18, color: Colors.white54),
                ),
              ),
            ],
          ),
        );

      case _WheelControl.none:
        return const SizedBox.shrink();
    }
  }

  int _closestIndex(List<int> list, int value) {
    int bestIdx = 0;
    int bestDiff = 999999;
    for (int i = 0; i < list.length; i++) {
      final d = (list[i] - value).abs();
      if (d < bestDiff) {
        bestDiff = d;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordTimer?.cancel();
    _takeSampleTimer?.cancel();
    _countdownTimer?.cancel();
    _scoutTimer?.cancel();
    _focusHideTimer?.cancel();
    _telemetrySub?.cancel();
    _accelSub?.cancel();
    _gyroSub?.cancel();
    _voice.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cues = _offlineAI.computeLiveArCues(
      telemetry: _telemetry,
      tiltDegrees: _tiltDegrees,
      manualMode: _settings.manualMode,
      intent: _shotIntent,
      language: _language,
      hasZebras: _showZebras,
    );
    final topCue = cues.first;

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          return Stack(
            fit: StackFit.expand,
            children: [
              // Layer 0: Native Android Camera2 Pro PlatformView with Live GPU LUT Preview
              if (_permissionsGranted &&
                  defaultTargetPlatform == TargetPlatform.android)
                GestureDetector(
                  onTapUp: (d) => _handleTapToFocus(d, constraints),
                  onDoubleTap: _handleDoubleTapReset,
                  onScaleStart: (_) => _basePinchZoom = _settings.zoomRatio,
                  onScaleUpdate: (d) {
                    if ((d.scale - 1.0).abs() > 0.04) {
                      final next = (_basePinchZoom * d.scale).clamp(
                          _caps.minZoom, _caps.maxZoom.clamp(1.0, 8.0));
                      setState(() =>
                          _settings = _settings.copyWith(zoomRatio: next));
                      _hw.setZoom(next);
                    }
                  },
                  child: ColorFiltered(
                    colorFilter: ColorFilter.matrix(_settings.lut.matrix),
                    child: const AndroidView(
                      viewType: CameraHardwareBridge.viewType,
                      creationParamsCodec: StandardMessageCodec(),
                    ),
                  ),
                )
              else if (!_permissionsGranted)
                Container(
                  color: const Color(0xFF0A0C12),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.videocam_off,
                            size: 48, color: Color(0xFFFFB020)),
                        const SizedBox(height: 12),
                        const Text(
                          'Camera & Mic permissions required',
                          style: TextStyle(fontSize: 16),
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: _requestPermissionsAndBoot,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFFFB020),
                            foregroundColor: Colors.black,
                          ),
                          child: const Text('Grant Permissions'),
                        ),
                      ],
                    ),
                  ),
                )
              else
                const ColoredBox(
                  color: Color(0xFF0D1017),
                  child: Center(
                    child: Text(
                      'Camera2 Native View ready on Android device\n(iOS AVFoundation bridge prepared)',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54),
                    ),
                  ),
                ),

              // Layer 1: Real Zebras + Focus Peaking + ML Kit Face Brackets + Horizon Level
              IgnorePointer(
                child: CustomPaint(
                  painter: CinemaOverlaysPainter(
                    telemetry: _telemetry,
                    tiltDegrees: _tiltDegrees,
                    isFlatLay: _isFlatLay,
                    isRecording: _isRecording,
                    showGrid: _showGrid,
                    showAnamorphic: _showAnamorphic,
                    showZebras: _showZebras,
                    zebraThreshold: _zebraThreshold,
                    showPeaking: _showPeaking || _settings.afMode == 'manual',
                    showFaces: _showFaces,
                    focusTapPoint: _focusTapPoint,
                  ),
                ),
              ),

              // Layer 2: Safe-Area HUD
              SafeArea(
                child: Column(
                  children: [
                    // Top Blackmagic Telemetry Strip
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                      child: Row(
                        children: [
                          // Hybrid ON/OFF Quick Toggle Pill
                          GestureDetector(
                            onTap: _toggleHybridQuick,
                            onLongPress: _openSettingsSheet,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: _hybridEnabled
                                    ? const Color(0xFF0284C7).withOpacity(0.9)
                                    : Colors.black.withOpacity(0.75),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: _hybridEnabled
                                      ? const Color(0xFF38BDF8)
                                      : const Color(0xFFFFB020),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _hybridEnabled
                                        ? Icons.cloud_done
                                        : Icons.offline_bolt,
                                    size: 13,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    _hybridEnabled ? 'HYBRID ON' : 'OFFLINE AI',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          // REC / Resolution / 50Hz Status Badges
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.72),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _isRecording
                                  ? '● ${(_recordSeconds ~/ 60).toString().padLeft(2, '0')}:${(_recordSeconds % 60).toString().padLeft(2, '0')} • ${_liveShakeRate < 0.25 ? "STEADY" : (_liveShakeRate < 0.7 ? "MOVING" : "SHAKE!")}'
                                  : '${_settings.recordQuality.toUpperCase()} • ${_india50Hz ? "50Hz" : "60Hz"}',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: _isRecording
                                    ? (_liveShakeRate >= 0.7
                                        ? const Color(0xFFFFB020)
                                        : Colors.redAccent)
                                    : Colors.white,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (_telemetry.headphonesConnected)
                            Container(
                              margin: const EdgeInsets.only(right: 4),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 5),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0284C7).withOpacity(0.85),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.headphones,
                                      size: 11, color: Colors.white),
                                  const SizedBox(width: 3),
                                  Text(
                                    _telemetry.bluetoothConnected ? 'BT' : 'HP',
                                    style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          GestureDetector(
                            onTap: _cycleCountdown,
                            child: Container(
                              margin: const EdgeInsets.only(right: 2),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 7),
                              decoration: BoxDecoration(
                                color: _countdownSec > 0
                                    ? const Color(0xFFFFB020).withOpacity(0.28)
                                    : Colors.black.withOpacity(0.65),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: _countdownSec > 0
                                      ? const Color(0xFFFFB020)
                                      : Colors.white24,
                                ),
                              ),
                              child: Text(
                                _countdownSec == 0 ? '0s' : '${_countdownSec}s',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.bold,
                                  color: _countdownSec > 0
                                      ? const Color(0xFFFFB020)
                                      : Colors.white70,
                                ),
                              ),
                            ),
                          ),
                          _topIcon(
                            icon: _voiceEnabled
                                ? Icons.record_voice_over
                                : Icons.voice_over_off,
                            active: _voiceEnabled,
                            onTap: () {
                              setState(() => _voiceEnabled = !_voiceEnabled);
                              _savePrefs();
                            },
                          ),
                          _topIcon(
                            icon: _settings.torchOn
                                ? Icons.flashlight_on
                                : Icons.flashlight_off,
                            active: _settings.torchOn,
                            onTap: () {
                              setState(() => _settings = _settings.copyWith(
                                  torchOn: !_settings.torchOn));
                              _applyCurrentSettings();
                            },
                          ),
                          _topIcon(
                            icon: Icons.video_library_outlined,
                            active: false,
                            onTap: _openClipsSheet,
                          ),
                          _topIcon(
                            icon: Icons.tune,
                            active: false,
                            onTap: _openSettingsSheet,
                          ),
                        ],
                      ),
                    ),

                    // AR Live Director Cue Pill + Live Histogram Row
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (!_isScouting) _buildArCuePill(topCue),
                                const SizedBox(height: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withOpacity(0.55),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    _hwStatus,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      color: Colors.white70,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              LiveHistogramWidget(
                                telemetry: _telemetry,
                                rgbMode: _rgbHistogram,
                                onToggleMode: () => setState(
                                    () => _rgbHistogram = !_rgbHistogram),
                              ),
                              const SizedBox(height: 3),
                              _buildLiveEvBar(),
                              const SizedBox(height: 3),
                              _buildLiveAudioMeter(),
                            ],
                          ),
                        ],
                      ),
                    ),

                    // Right-Edge Quick Overlay Rail + Center 360° Scout Radar
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned(
                            right: 10,
                            top: 14,
                            child: Column(
                              children: [
                                _railToggle('ADAPT', _autoAdaptLight, () {
                                  setState(
                                      () => _autoAdaptLight = !_autoAdaptLight);
                                  _savePrefs();
                                }),
                                _railToggle('LOCK', _settings.aeLocked,
                                    _toggleExposureLock),
                                _railToggle('ZEB', _showZebras, () {
                                  setState(() => _showZebras = !_showZebras);
                                  _syncAnalysisConfig();
                                }),
                                _railToggle(
                                    'PEAK',
                                    _showPeaking ||
                                        _settings.afMode == 'manual', () {
                                  setState(() => _showPeaking = !_showPeaking);
                                  _syncAnalysisConfig();
                                }),
                                _railToggle('FACE', _showFaces, () {
                                  setState(() => _showFaces = !_showFaces);
                                  _syncAnalysisConfig();
                                }),
                                _railToggle('GRID', _showGrid, () {
                                  setState(() => _showGrid = !_showGrid);
                                }),
                              ],
                            ),
                          ),

                          // Live 360° Pan Scout Radar Overlay
                          if (_isScouting)
                            Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 22, vertical: 18),
                                decoration: BoxDecoration(
                                  color:
                                      const Color(0xFF0E1117).withOpacity(0.9),
                                  borderRadius: BorderRadius.circular(22),
                                  border: Border.all(
                                      color: const Color(0xFFFFB020),
                                      width: 1.5),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'LIVE 360° PAN SCOUT',
                                      style: TextStyle(
                                        color: Color(0xFFFFB020),
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        letterSpacing: 1.1,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    ScoutRadarWidget(
                                      progressDeg: _scoutYawDeg,
                                      currentYawDeg: _scoutYawDeg,
                                      sectorLuminance: _liveSectorLum,
                                      size: 132,
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      '${_scoutYawDeg.round()}° / 360°  •  ${_panSamples.length} frames',
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      'Rotate slowly to map light, shadows & background',
                                      style: TextStyle(
                                          fontSize: 11, color: Colors.white60),
                                    ),
                                    const SizedBox(height: 12),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        TextButton(
                                          onPressed: _cancelScout,
                                          child: const Text('Cancel'),
                                        ),
                                        const SizedBox(width: 8),
                                        ElevatedButton(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor:
                                                const Color(0xFFFFB020),
                                            foregroundColor: Colors.black,
                                          ),
                                          onPressed: _finish360Scout,
                                          child: const Text('Analyze Now'),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),

                          if (_countdownLeft > 0)
                            Center(
                              child: Text(
                                '$_countdownLeft',
                                style: TextStyle(
                                  fontSize: 112,
                                  fontWeight: FontWeight.w900,
                                  color:
                                      const Color(0xFFFFB020).withOpacity(0.92),
                                  shadows: const [
                                    Shadow(
                                      color: Colors.black87,
                                      blurRadius: 24,
                                    ),
                                  ],
                                ),
                              ),
                            ),

                          if (_lastTakeReport != null &&
                              !_isRecording &&
                              !_isScouting)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 8,
                              child: TakeReportBanner(
                                report: _lastTakeReport!,
                                onDismiss: () =>
                                    setState(() => _lastTakeReport = null),
                                onApplyFix: _applyTakeFix,
                              ),
                            ),

                          if (_isAnalyzing)
                            Center(
                              child: Container(
                                padding: const EdgeInsets.all(22),
                                decoration: BoxDecoration(
                                  color: Colors.black87,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: const Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircularProgressIndicator(
                                        color: Color(0xFFFFB020)),
                                    SizedBox(height: 12),
                                    Text(
                                      'Analyzing 360° scene...',
                                      style: TextStyle(fontSize: 13),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),

                    // Bottom Pro Console (Lens Bar + Wheel Slider + Readouts + Shutter Row)
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            Colors.black.withOpacity(0.95),
                            Colors.black.withOpacity(0.55),
                            Colors.transparent,
                          ],
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // v3.0 Smart Shot-Intent Strip (1-tap AI tuning for exact shot type!)
                          if (_activeWheel == _WheelControl.none &&
                              !_isScouting &&
                              !_isRecording)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: ShotIntent.values.map((intent) {
                                    final active = _shotIntent == intent;
                                    return GestureDetector(
                                      onTap: () => _selectShotIntent(intent),
                                      child: Container(
                                        margin: const EdgeInsets.symmetric(
                                            horizontal: 3),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 9, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: active
                                              ? const Color(0xFF38BDF8)
                                              : Colors.black.withOpacity(0.55),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                            color: active
                                                ? const Color(0xFF38BDF8)
                                                : Colors.white24,
                                          ),
                                        ),
                                        child: Text(
                                          intent.shortLabel,
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.bold,
                                            color: active
                                                ? Colors.black
                                                : Colors.white70,
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                            ),

                          // One-Tap Beginner Simple Bar: AUTO CINEMA | Lens Pills | PRO Wheels Toggle
                          if (_activeWheel == _WheelControl.none && !_isScouting)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  GestureDetector(
                                    onTap: _applyAutoCinema,
                                    child: Container(
                                      margin: const EdgeInsets.only(right: 8),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 11, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF10B981)
                                            .withOpacity(0.9),
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.auto_awesome,
                                              size: 12, color: Colors.black),
                                          SizedBox(width: 4),
                                          Text(
                                            'AUTO CINEMA',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.black,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  ...['0.5x', '1x', '2x', 'front'].map((role) {
                                    final active = _activeLens == role;
                                    return GestureDetector(
                                      onTap: () => _switchLens(role),
                                      child: Container(
                                        margin: const EdgeInsets.symmetric(
                                            horizontal: 3),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 9, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: active
                                              ? const Color(0xFFFFB020)
                                              : Colors.black.withOpacity(0.65),
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          border: Border.all(
                                            color: active
                                                ? const Color(0xFFFFB020)
                                                : Colors.white24,
                                          ),
                                        ),
                                        child: Text(
                                          role == 'front' ? 'FLIP' : role,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: active
                                                ? Colors.black
                                                : Colors.white,
                                          ),
                                        ),
                                      ),
                                    );
                                  }),
                                  GestureDetector(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      setState(() => _proControlsExpanded =
                                          !_proControlsExpanded);
                                    },
                                    child: Container(
                                      margin: const EdgeInsets.only(left: 8),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: _proControlsExpanded
                                            ? const Color(0xFFFFB020)
                                                .withOpacity(0.25)
                                            : Colors.black.withOpacity(0.65),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: _proControlsExpanded
                                              ? const Color(0xFFFFB020)
                                              : Colors.white24,
                                        ),
                                      ),
                                      child: Text(
                                        'PRO',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: _proControlsExpanded
                                              ? const Color(0xFFFFB020)
                                              : Colors.white70,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                                ),
                              ),
                            ),

                          // Expandable Pro Tactile Wheel Slider
                          _buildActiveWheel(),

                          // Blackmagic-style Clickable Telemetry Strip (shown when PRO is expanded or a wheel is active)
                          if (_proControlsExpanded ||
                              _activeWheel != _WheelControl.none)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 5),
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10141D).withOpacity(0.88),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.white12),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceAround,
                              children: [
                                _paramChip('FPS', '${_settings.fps}',
                                    _WheelControl.fps),
                                _paramChip('SHT', _settings.shutterLabel,
                                    _WheelControl.shutter),
                                _paramChip('ISO', '${_settings.iso}',
                                    _WheelControl.iso),
                                _paramChip(
                                  'WB',
                                  _settings.wbMode == 'auto'
                                      ? 'AWB'
                                      : '${_settings.whiteBalanceKelvin}K',
                                  _WheelControl.wb,
                                ),
                                _paramChip(
                                  'EV',
                                  _settings.exposureCompensationEv
                                      .toStringAsFixed(1),
                                  _WheelControl.ev,
                                ),
                                _paramChip(
                                  'FOC',
                                  _settings.afMode == 'manual' ? 'MF' : 'AF',
                                  _WheelControl.focus,
                                ),
                                _paramChip('LUT', _settings.lut.shortName,
                                    _WheelControl.lut),
                              ],
                            ),
                          ),

                          // Main Action Row: 360° Scout | Cinema REC | Director Tricks
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF1B2130),
                                  foregroundColor: const Color(0xFFFFB020),
                                  side: const BorderSide(
                                      color: Color(0xFFFFB020)),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 13, vertical: 11),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: _isRecording || _isScouting
                                    ? null
                                    : _start360Scout,
                                icon: const Icon(Icons.radar, size: 18),
                                label: const Text(
                                  '360° SCOUT',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11.5),
                                ),
                              ),

                              // Cinema Record Trigger
                              GestureDetector(
                                onTap: _toggleRecording,
                                child: Container(
                                  width: 70,
                                  height: 70,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                        color: _isRecording
                                            ? Colors.redAccent
                                            : Colors.white,
                                        width: 3.5),
                                  ),
                                  padding: const EdgeInsets.all(6),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFE11D48),
                                      borderRadius: BorderRadius.circular(
                                          _isRecording ? 8 : 30),
                                    ),
                                  ),
                                ),
                              ),

                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF1B2130),
                                  foregroundColor: Colors.white,
                                  side:
                                      const BorderSide(color: Colors.white24),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 13, vertical: 11),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: _activePlan == null
                                    ? null
                                    : () => showDirectorPlanSheet(
                                          context: context,
                                          plan: _activePlan!,
                                          liveRules: _lastRules,
                                          onSpeakPlan: () => _voice.speak(
                                              _activePlan!.voiceSummary,
                                              force: true),
                                        ),
                                icon: const Icon(Icons.movie_filter, size: 18),
                                label: const Text(
                                  'DIRECTOR',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11.5),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLiveAudioMeter() {
    final peak = _telemetry.audioPeak.clamp(0.0, 1.0);
    final isClipping = peak >= 0.92;
    final barColor = isClipping
        ? const Color(0xFFEF4444)
        : (peak >= 0.72
            ? const Color(0xFFFFB020)
            : const Color(0xFF22C55E));
    final micTag = _audioMode == AudioCaptureMode.mute
        ? 'MUTED'
        : _telemetry.activeMicLabel;

    return Container(
      width: 112,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.68),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isClipping ? const Color(0xFFEF4444) : Colors.white12,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: _isRecording ? peak : 0.0,
              minHeight: 4,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                micTag,
                style: const TextStyle(
                  fontSize: 7.5,
                  color: Colors.white60,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                _isRecording
                    ? '${_telemetry.audioDb.round()} dB'
                    : _audioMode.label.split(' ').first.toUpperCase(),
                style: TextStyle(
                  fontSize: 7.5,
                  color: isClipping ? const Color(0xFFEF4444) : Colors.white70,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveEvBar() {
    final norm =
        ((_settings.exposureCompensationEv + 2.0) / 4.0).clamp(0.0, 1.0);
    final label =
        '${_settings.exposureCompensationEv >= 0 ? "+" : ""}${_settings.exposureCompensationEv.toStringAsFixed(1)} EV';
    return Container(
      width: 112,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.68),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 8,
            width: double.infinity,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(height: 2, width: double.infinity, color: Colors.white24),
                Positioned(
                  left: 49,
                  child: Container(width: 1.5, height: 8, color: Colors.white60),
                ),
                Positioned(
                  left: (norm * 92).clamp(0.0, 92.0),
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFB020),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 1),
          Text(
            label,
            style: const TextStyle(
              fontSize: 8,
              color: Colors.white70,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildArCuePill(DirectorCue cue) {
    final Color bg;
    final Color accent;
    IconData icon;
    switch (cue.severity) {
      case 'ok':
        bg = const Color(0xFF064E3B).withOpacity(0.84);
        accent = const Color(0xFF4ADE80);
        icon = Icons.check_circle_outline;
        break;
      case 'alert':
        bg = const Color(0xFF7F1D1D).withOpacity(0.88);
        accent = const Color(0xFFFCA5A5);
        icon = Icons.warning_amber_rounded;
        break;
      default:
        bg = Colors.black.withOpacity(0.75);
        accent = const Color(0xFFFFB020);
        icon = Icons.assistant_navigation;
    }
    if (cue.direction == 'left') icon = Icons.arrow_back;
    if (cue.direction == 'right') icon = Icons.arrow_forward;
    if (cue.direction == 'up') icon = Icons.arrow_upward;
    if (cue.direction == 'down') icon = Icons.arrow_downward;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withOpacity(0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: accent),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              cue.message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
                color: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _topIcon({
    required IconData icon,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: active
                ? const Color(0xFFFFB020).withOpacity(0.28)
                : Colors.black.withOpacity(0.65),
            shape: BoxShape.circle,
            border: Border.all(
              color: active ? const Color(0xFFFFB020) : Colors.white24,
            ),
          ),
          child: Icon(
            icon,
            size: 16,
            color: active ? const Color(0xFFFFB020) : Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _railToggle(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        width: 44,
        margin: const EdgeInsets.only(bottom: 7),
        padding: const EdgeInsets.symmetric(vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? const Color(0xFFFFB020).withOpacity(0.88)
              : Colors.black.withOpacity(0.62),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? const Color(0xFFFFB020) : Colors.white24,
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.bold,
            color: active ? Colors.black : Colors.white70,
          ),
        ),
      ),
    );
  }

  Widget _paramChip(String label, String val, _WheelControl wheel) {
    final selected = _activeWheel == wheel;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          _activeWheel = selected ? _WheelControl.none : wheel;
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFFFFB020).withOpacity(0.22)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? const Color(0xFFFFB020) : Colors.transparent,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 8.5,
                color: selected ? const Color(0xFFFFB020) : Colors.white54,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              val,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
                color: selected ? const Color(0xFFFFB020) : Colors.white,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
