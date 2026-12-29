import 'package:flutter/material.dart';
import '../models/cine_models.dart';
import 'cinema_overlays.dart';

/// Shows the full AI Director Plan sheet with 360° Polar Radar, Auto-Applied Camera2 Hardware Locks,
/// Director Tricks, and one-tap Voice Director playback.
void showDirectorPlanSheet({
  required BuildContext context,
  required ScenePlan plan,
  required VoidCallback onSpeakPlan,
  List<CinemaRuleResult> liveRules = const [],
}) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF10131A),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) {
      final map = plan.surroundingsMap;
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        minChildSize: 0.45,
        maxChildSize: 0.94,
        builder: (_, scrollCtrl) {
          return ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.all(20),
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFB020).withOpacity(0.16),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: const Color(0xFFFFB020).withOpacity(0.45)),
                      ),
                      child: Text(
                        plan.engineUsed,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFFFB020),
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4ADE80).withOpacity(0.16),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'SCORE ${plan.cinemaScore}/100',
                      style: const TextStyle(
                        color: Color(0xFF4ADE80),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                plan.sceneType,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                plan.headlineAdvice,
                style: const TextStyle(
                    fontSize: 13.5, color: Colors.white70, height: 1.35),
              ),
              const SizedBox(height: 16),

              // 360° Polar Radar Light & Background Map
              if (map != null)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF171C26),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    children: [
                      ScoutRadarWidget(
                        progressDeg: map.sweepCoverageDeg,
                        currentYawDeg: map.recommendedCameraYawDeg,
                        sectorLuminance: map.sectorLuminance,
                        keyLightYawDeg: map.keyLightYawDeg,
                        cleanestBgYawDeg: map.cleanestBgYawDeg,
                        size: 98,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '360° SURROUNDINGS MAP',
                              style: TextStyle(
                                fontSize: 10,
                                letterSpacing: 1.0,
                                color: Color(0xFFFFB020),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            _legendRow(
                              const Color(0xFFFFD166),
                              'Key Light: ${map.keyLightYawDeg.round()}° (${map.maxLuminance.round()} lum)',
                            ),
                            const SizedBox(height: 4),
                            _legendRow(
                              const Color(0xFF38BDF8),
                              'Cleanest BG: ${map.cleanestBgYawDeg.round()}°',
                            ),
                            const SizedBox(height: 4),
                            _legendRow(
                              Colors.white,
                              'Camera Facing: ${map.recommendedCameraYawDeg.round()}°',
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${map.sampleCount} samples • ${map.sweepCoverageDeg.round()}° sweep${map.hasFaceDetected ? " • Face ML ✓" : ""}',
                              style: const TextStyle(
                                  fontSize: 10, color: Colors.white54),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

              const SizedBox(height: 14),
              // Auto-Applied Hardware Settings Card
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF171C26),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'CAMERA2 HARDWARE LOCKED',
                          style: TextStyle(
                            fontSize: 10,
                            letterSpacing: 1.0,
                            color: Color(0xFFFFB020),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          plan.settings.manualMode ? 'MANUAL SENSOR' : 'AUTO-AE',
                          style: const TextStyle(
                            fontSize: 10,
                            color: Color(0xFF4ADE80),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _chip('FPS', '${plan.settings.fps}'),
                        _chip('SHUTTER', plan.settings.shutterLabel),
                        _chip('ISO', '${plan.settings.iso}'),
                        _chip('WB', '${plan.settings.whiteBalanceKelvin}K'),
                        _chip('EV',
                            plan.settings.exposureCompensationEv.toStringAsFixed(1)),
                        _chip('LUT', plan.settings.lut.shortName),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Lens: ${plan.settings.lensRecommendation}',
                      style:
                          const TextStyle(fontSize: 11.5, color: Colors.white70),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),
              if (liveRules.isNotEmpty) ...[
                const Text(
                  'LIVE CINEMATOGRAPHY RULES CHECKLIST',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 1.1,
                    color: Color(0xFF4ADE80),
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF151922),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    children: liveRules
                        .map((r) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  Icon(
                                    r.passed
                                        ? Icons.check_circle
                                        : Icons.warning_amber_rounded,
                                    size: 16,
                                    color: r.passed
                                        ? const Color(0xFF4ADE80)
                                        : const Color(0xFFFFB020),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${r.name}: ${r.tip}',
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          color: Colors.white70),
                                    ),
                                  ),
                                ],
                              ),
                            ))
                        .toList(),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'DIRECTOR TRICKS & BLOCKING',
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.1,
                      color: Color(0xFF38BDF8),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: onSpeakPlan,
                    icon: const Icon(Icons.volume_up, size: 16),
                    label: const Text('Speak', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              ...plan.tricks.map((t) => Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF151922),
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
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          t.title,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          t.detail,
                          style: const TextStyle(
                              fontSize: 12.5,
                              color: Colors.white70,
                              height: 1.35),
                        ),
                      ],
                    ),
                  )),
              const SizedBox(height: 8),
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
                    'LOCK & START SHOOTING',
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

Widget _legendRow(Color dotColor, String text) {
  return Row(
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          text,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, color: Colors.white70),
        ),
      ),
    ],
  );
}

Widget _chip(String k, String v) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: Colors.black45,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: Colors.white10),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(k, style: const TextStyle(fontSize: 9, color: Colors.white54)),
        Text(
          v,
          style: const TextStyle(
              fontSize: 12.5, fontWeight: FontWeight.bold, color: Colors.white),
        ),
      ],
    ),
  );
}

/// Shows Hybrid AI, 50Hz Anti-Flicker, Voice Director TTS, Recording Quality, Zebra threshold,
/// and live Camera2 Hardware Capability inspector.
void showClipsSheet({
  required BuildContext context,
  required List<RecordedClip> clips,
}) {
  showModalBottomSheet(
    context: context,
    backgroundColor: const Color(0xFF10131A),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.video_library, color: Color(0xFFFFB020), size: 20),
                SizedBox(width: 8),
                Text(
                  'Recent Cinema Clips',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Auto-saved to Gallery → Movies / CineAI Director',
              style: TextStyle(fontSize: 12, color: Colors.white54),
            ),
            const SizedBox(height: 14),
            if (clips.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    'No clips recorded yet in this session.',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: clips.length,
                  separatorBuilder: (_, __) =>
                      const Divider(color: Colors.white10, height: 1),
                  itemBuilder: (_, i) {
                    final c = clips[i];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: const Color(0xFF1D2330),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.movie, color: Color(0xFFFFB020)),
                      ),
                      title: Text(
                        c.name,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${c.resolution} • ${c.fps}fps • ${c.durationSec}s • ${c.sizeMb} MB',
                        style: const TextStyle(
                            fontSize: 11.5, color: Colors.white60),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      );
    },
  );
}
