import 'dart:async';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'engine/hybrid_ai_service.dart';
import 'engine/offline_cine_ai.dart';
import 'models/cine_models.dart';
import 'services/camera_hardware_bridge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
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
        scaffoldBackgroundColor: const Color(0xFF0A0B0E),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFFFB020),
          secondary: Color(0xFF38BDF8),
          surface: Color(0xFF14171F),
        ),
      ),
      home: const CinemaHomeScreen(),
    );
  }
}

class CinemaHomeScreen extends StatefulWidget {
  const CinemaHomeScreen({super.key});

  @override
  State<CinemaHomeScreen> createState() => _CinemaHomeScreenState();
}

class _CinemaHomeScreenState extends State<CinemaHomeScreen> {
  final OfflineCineAI _offlineAI = OfflineCineAI();
  final HybridAIService _hybridAI = HybridAIService();
  final CameraHardwareBridge _hwBridge = CameraHardwareBridge();

  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  bool _cameraReady = false;
  String _statusBanner = '100% Offline AI Ready — Tap SCOUT SCENE before shooting';

  // Hybrid ON/OFF state (default OFF = 100% Offline Inbuilt AI)
  bool _hybridEnabled = false;
  String _geminiApiKey = '';
  bool _india50Hz = true;
  bool _showGrid = true;

  // Shooting state
  ShootStyle _shootStyle = ShootStyle.cinematic24;
  bool _isScouting = false;
  int _scoutStepIndex = 0;
  final Map<ScoutAngle, ScoutFrame> _scoutFrames = {};
  bool _isAnalyzing = false;
  ScenePlan? _activePlan;

  // Recording state
  bool _isRecording = false;
  int _recordSeconds = 0;
  Timer? _recordTimer;

  // Live horizon tilt angle (degrees)
  double _tiltDegrees = 0.0;
  StreamSubscription<AccelerometerEvent>? _accelSub;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _initCamera();
    _initHorizonSensor();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _hybridEnabled = prefs.getBool('hybrid_enabled') ?? false;
      _geminiApiKey = prefs.getString('gemini_api_key') ?? '';
      _india50Hz = prefs.getBool('india_50hz') ?? true;
    });
  }

  Future<void> _savePrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hybrid_enabled', _hybridEnabled);
    await prefs.setString('gemini_api_key', _geminiApiKey);
    await prefs.setBool('india_50hz', _india50Hz);
  }

  void _initHorizonSensor() {
    _accelSub = accelerometerEventStream().listen((event) {
      final angle = math.atan2(event.x, event.y) * (180 / math.pi);
      if (mounted) {
        setState(() => _tiltDegrees = angle.clamp(-45.0, 45.0));
      }
    });
  }

  Future<void> _initCamera() async {
    await [Permission.camera, Permission.microphone].request();
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() => _statusBanner = 'No camera detected on this device');
        return;
      }
      final backCam = _cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => _cameras.first,
      );
      _cameraController = CameraController(
        backCam,
        ResolutionPreset.high,
        enableAudio: true,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await _cameraController!.initialize();
      if (mounted) {
        setState(() => _cameraReady = true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusBanner = 'Camera init failed: $e');
      }
    }
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _accelSub?.cancel();
    _cameraController?.dispose();
    super.dispose();
  }

  void _startScoutWizard() async {
    await _hwBridge.unlockAuto(_cameraController);
    setState(() {
      _isScouting = true;
      _scoutStepIndex = 0;
      _scoutFrames.clear();
      _statusBanner = 'Scout Step 1/4: ${ScoutAngle.values[0].title}';
    });
  }

  Future<void> _captureScoutStep() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      return;
    }
    try {
      final xFile = await _cameraController!.takePicture();
      final bytes = await xFile.readAsBytes();
      final currentAngle = ScoutAngle.values[_scoutStepIndex];
      _scoutFrames[currentAngle] = ScoutFrame(
        angle: currentAngle,
        jpegBytes: bytes,
      );

      if (_scoutStepIndex < ScoutAngle.values.length - 1) {
        setState(() {
          _scoutStepIndex++;
          _statusBanner =
              'Scout Step ${_scoutStepIndex + 1}/4: ${ScoutAngle.values[_scoutStepIndex].title}';
        });
      } else {
        setState(() {
          _isScouting = false;
          _isAnalyzing = true;
          _statusBanner = _hybridEnabled
              ? 'Analyzing surroundings (Offline Sensor + Hybrid AI)...'
              : 'Analyzing surroundings (100% Offline Inbuilt AI)...';
        });
        await _runAIAnalysis();
      }
    } catch (e) {
      setState(() => _statusBanner = 'Capture error: $e');
    }
  }

  Future<void> _runAIAnalysis() async {
    // Step 1: Always run 100% Offline Inbuilt AI first (<80ms, zero internet)
    final offlinePlan = _offlineAI.buildOfflinePlan(
      scoutFrames: _scoutFrames,
      style: _shootStyle,
      india50HzGrid: _india50Hz,
    );

    ScenePlan finalPlan = offlinePlan;

    // Step 2: If Hybrid toggle is ON and API key is set, boost with Gemini Vision
    if (_hybridEnabled && _geminiApiKey.trim().isNotEmpty) {
      final hybridPlan = await _hybridAI.enhanceWithCloudVision(
        apiKey: _geminiApiKey,
        scoutFrames: _scoutFrames,
        offlineBaseline: offlinePlan,
      );
      if (hybridPlan != null) {
        finalPlan = hybridPlan;
      }
    }

    // Step 3: Automatically apply Pro Camera Settings to hardware
    final hwMsg = await _hwBridge.applySettings(
      controller: _cameraController,
      settings: finalPlan.settings,
    );

    if (!mounted) return;
    setState(() {
      _activePlan = finalPlan;
      _isAnalyzing = false;
      _statusBanner = hwMsg;
    });

    _showDirectorPlanSheet(finalPlan);
  }

  Future<void> _toggleRecording() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      return;
    }
    if (_isRecording) {
      final file = await _cameraController!.stopVideoRecording();
      _recordTimer?.cancel();
      setState(() {
        _isRecording = false;
        _recordSeconds = 0;
        _statusBanner = 'Saved cinema clip: ${file.name}';
      });
    } else {
      await _cameraController!.startVideoRecording();
      setState(() {
        _isRecording = true;
        _recordSeconds = 0;
      });
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _recordSeconds++);
      });
    }
  }

  void _openHybridSettingsSheet() {
    final keyController = TextEditingController(text: _geminiApiKey);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF14171F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'AI Engine & Cinema Settings',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Hybrid Cloud AI Boost'),
                    subtitle: Text(
                      _hybridEnabled
                          ? 'ON — Offline Sensor + Free Gemini Vision coaching (auto-falls back offline)'
                          : 'OFF — 100% Offline Inbuilt AI only (zero internet)',
                      style: const TextStyle(fontSize: 12, color: Colors.white70),
                    ),
                    value: _hybridEnabled,
                    activeColor: const Color(0xFFFFB020),
                    onChanged: (v) {
                      setModalState(() => _hybridEnabled = v);
                      setState(() => _hybridEnabled = v);
                      _savePrefs();
                    },
                  ),
                  if (_hybridEnabled) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: keyController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Optional Free Gemini API Key (Google AI Studio)',
                        hintText: 'AIza...',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (val) {
                        _geminiApiKey = val.trim();
                        _savePrefs();
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('50Hz Anti-Flicker (India Indoor LEDs)'),
                    subtitle: const Text(
                      'Locks shutter to 1/50s or 1/100s indoors so tube lights never flicker',
                      style: TextStyle(fontSize: 12, color: Colors.white70),
                    ),
                    value: _india50Hz,
                    activeColor: const Color(0xFFFFB020),
                    onChanged: (v) {
                      setModalState(() => _india50Hz = v);
                      setState(() => _india50Hz = v);
                      _savePrefs();
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Rule-of-Thirds Grid & Horizon Level'),
                    value: _showGrid,
                    activeColor: const Color(0xFFFFB020),
                    onChanged: (v) {
                      setModalState(() => _showGrid = v);
                      setState(() => _showGrid = v);
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showDirectorPlanSheet(ScenePlan plan) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF12151D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.92,
          builder: (_, scrollCtrl) {
            return ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.all(20),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFB020).withOpacity(0.18),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        plan.engineUsed,
                        style: const TextStyle(
                          color: Color(0xFFFFB020),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      'Cinema Score: ${plan.cinemaScore}/100',
                      style: const TextStyle(
                        color: Color(0xFF4ADE80),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  plan.sceneType,
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(
                  plan.headlineAdvice,
                  style: const TextStyle(fontSize: 14, color: Colors.white70),
                ),
                const SizedBox(height: 16),
                // Auto-Applied Camera Settings Grid
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1B202C),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'AUTO-APPLIED PRO CAMERA SETTINGS',
                        style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 1.1,
                          color: Color(0xFFFFB020),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        children: [
                          _settingChip('FPS', '${plan.settings.fps}'),
                          _settingChip('SHUTTER', plan.settings.shutterLabel),
                          _settingChip('ISO', '${plan.settings.iso}'),
                          _settingChip('WB', '${plan.settings.whiteBalanceKelvin}K'),
                          _settingChip(
                              'EV', '${plan.settings.exposureCompensationEv}'),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Lens: ${plan.settings.lensRecommendation}',
                        style:
                            const TextStyle(fontSize: 12, color: Colors.white70),
                      ),
                      Text(
                        'Look: ${plan.settings.colorProfile}',
                        style:
                            const TextStyle(fontSize: 12, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'DIRECTOR TRICKS — WHERE & HOW TO SHOOT',
                  style: TextStyle(
                    fontSize: 12,
                    letterSpacing: 1.1,
                    color: Color(0xFF38BDF8),
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 10),
                ...plan.tricks.map((t) => Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF171B24),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.category.toUpperCase(),
                            style: const TextStyle(
                              fontSize: 10,
                              color: Color(0xFFFFB020),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            t.title,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            t.detail,
                            style: const TextStyle(
                                fontSize: 13, color: Colors.white70, height: 1.35),
                          ),
                        ],
                      ),
                    )),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFFB020),
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.videocam),
                    label: const Text(
                      'GOT IT — START SHOOTING',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _settingChip(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black45,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          Text(label,
              style: const TextStyle(fontSize: 10, color: Colors.white54)),
          Text(value,
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Colors.white)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isLevel = _tiltDegrees.abs() < 2.0;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Live Camera Viewfinder
          if (_cameraReady && _cameraController != null)
            CameraPreview(_cameraController!)
          else
            const Center(
              child: CircularProgressIndicator(color: Color(0xFFFFB020)),
            ),

          // 2. Rule of Thirds Grid + Horizon Spirit Level
          if (_showGrid)
            IgnorePointer(
              child: CustomPaint(
                painter: _CinemaGridPainter(
                  tiltDegrees: _tiltDegrees,
                  isLevel: isLevel,
                ),
              ),
            ),

          // 3. Top Pro HUD Bar
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      // Hybrid ON/OFF Pill
                      GestureDetector(
                        onTap: _openHybridSettingsSheet,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: _hybridEnabled
                                ? const Color(0xFF0EA5E9).withOpacity(0.85)
                                : Colors.black.withOpacity(0.7),
                            borderRadius: BorderRadius.circular(20),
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
                                size: 15,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _hybridEnabled
                                    ? 'HYBRID: ON'
                                    : 'OFFLINE AI',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Shoot Style Dropdown Pill
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.65),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<ShootStyle>(
                              value: _shootStyle,
                              isExpanded: true,
                              dropdownColor: const Color(0xFF14171F),
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.white),
                              items: ShootStyle.values
                                  .map((s) => DropdownMenuItem(
                                        value: s,
                                        child: Text(s.label,
                                            overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() => _shootStyle = val);
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black.withOpacity(0.65),
                        ),
                        onPressed: _openHybridSettingsSheet,
                        icon: const Icon(Icons.tune, color: Colors.white),
                      ),
                    ],
                  ),
                ),

                // Status Banner
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 14),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.68),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _isRecording
                        ? 'REC  ${(_recordSeconds ~/ 60).toString().padLeft(2, '0')}:${(_recordSeconds % 60).toString().padLeft(2, '0')}'
                        : _statusBanner,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: _isRecording
                          ? Colors.redAccent
                          : const Color(0xFFFFB020),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),

                const Spacer(),

                // 4. Pre-Shot Surroundings Scout Wizard Overlay
                if (_isScouting)
                  Container(
                    margin: const EdgeInsets.all(16),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF14171F).withOpacity(0.92),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFFFB020)),
                    ),
                    child: Column(
                      children: [
                        Text(
                          'SURROUNDINGS SCOUT (${_scoutStepIndex + 1}/4): ${ScoutAngle.values[_scoutStepIndex].title.toUpperCase()}',
                          style: const TextStyle(
                            color: Color(0xFFFFB020),
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          ScoutAngle.values[_scoutStepIndex].instruction,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            TextButton(
                              onPressed: () =>
                                  setState(() => _isScouting = false),
                              child: const Text('Cancel'),
                            ),
                            const SizedBox(width: 12),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFFFB020),
                                foregroundColor: Colors.black,
                              ),
                              onPressed: _captureScoutStep,
                              icon: const Icon(Icons.camera_alt),
                              label: Text(
                                _scoutStepIndex == 3
                                    ? 'Scan & Build Plan'
                                    : 'Capture View ${_scoutStepIndex + 1}',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                if (_isAnalyzing)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: CircularProgressIndicator(color: Color(0xFFFFB020)),
                  ),

                // 5. Bottom Cinema Controls & Auto Settings Bar
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Colors.black.withOpacity(0.92),
                        Colors.black.withOpacity(0.0),
                      ],
                    ),
                  ),
                  child: Column(
                    children: [
                      if (_activePlan != null)
                        GestureDetector(
                          onTap: () => _showDirectorPlanSheet(_activePlan!),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1A1F2B).withOpacity(0.9),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.white12),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceAround,
                              children: [
                                _miniHud('FPS', '${_activePlan!.settings.fps}'),
                                _miniHud(
                                    'SHT', _activePlan!.settings.shutterLabel),
                                _miniHud('ISO', '${_activePlan!.settings.iso}'),
                                _miniHud('WB',
                                    '${_activePlan!.settings.whiteBalanceKelvin}K'),
                                _miniHud('EV',
                                    '${_activePlan!.settings.exposureCompensationEv}'),
                                const Icon(Icons.auto_awesome,
                                    size: 16, color: Color(0xFFFFB020)),
                              ],
                            ),
                          ),
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          // Scout Scene Button
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1E2433),
                              foregroundColor: const Color(0xFFFFB020),
                              side: const BorderSide(color: Color(0xFFFFB020)),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 12),
                            ),
                            onPressed: _isRecording ? null : _startScoutWizard,
                            icon: const Icon(Icons.radar, size: 18),
                            label: const Text(
                              'SCOUT SCENE',
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),

                          // Cinema Record Button
                          GestureDetector(
                            onTap: _toggleRecording,
                            child: Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border:
                                    Border.all(color: Colors.white, width: 4),
                              ),
                              padding: const EdgeInsets.all(6),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.redAccent,
                                  borderRadius: BorderRadius.circular(
                                      _isRecording ? 8 : 30),
                                ),
                              ),
                            ),
                          ),

                          // View Director Tricks Button
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1E2433),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 12),
                            ),
                            onPressed: _activePlan == null
                                ? null
                                : () => _showDirectorPlanSheet(_activePlan!),
                            icon: const Icon(Icons.movie_filter, size: 18),
                            label: const Text(
                              'TRICKS',
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 12),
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
      ),
    );
  }

  Widget _miniHud(String label, String val) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 9, color: Colors.white54)),
        Text(val,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Colors.white)),
      ],
    );
  }
}

class _CinemaGridPainter extends CustomPainter {
  final double tiltDegrees;
  final bool isLevel;

  _CinemaGridPainter({required this.tiltDegrees, required this.isLevel});

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = Colors.white.withOpacity(0.22)
      ..strokeWidth = 0.8;

    // Rule of thirds lines
    canvas.drawLine(
        Offset(size.width / 3, 0), Offset(size.width / 3, size.height), gridPaint);
    canvas.drawLine(Offset(size.width * 2 / 3, 0),
        Offset(size.width * 2 / 3, size.height), gridPaint);
    canvas.drawLine(Offset(0, size.height / 3),
        Offset(size.width, size.height / 3), gridPaint);
    canvas.drawLine(Offset(0, size.height * 2 / 3),
        Offset(size.width, size.height * 2 / 3), gridPaint);

    // Center Horizon Spirit Level
    final center = Offset(size.width / 2, size.height / 2);
    final levelPaint = Paint()
      ..color = isLevel ? const Color(0xFF4ADE80) : const Color(0xFFFFB020)
      ..strokeWidth = 2.0;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-tiltDegrees * (math.pi / 180));
    canvas.drawLine(const Offset(-36, 0), const Offset(-10, 0), levelPaint);
    canvas.drawLine(const Offset(10, 0), const Offset(36, 0), levelPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CinemaGridPainter oldDelegate) =>
      oldDelegate.tiltDegrees != tiltDegrees || oldDelegate.isLevel != isLevel;
}
