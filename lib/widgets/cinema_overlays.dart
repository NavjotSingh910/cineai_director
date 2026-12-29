import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/cine_models.dart';

/// Paints real-time pro cinema overlays directly onto the live viewfinder:
///  - Real Zebra Stripes (over actual highlight-clipped cells from Camera2 YUV)
///  - Real Focus Peaking (neon green edge indicators over sharp edges)
///  - Live ML Kit Face Brackets (headroom %, eye-line tick, backlight warning)
///  - Rule-of-Thirds & optional 2.39:1 anamorphic frame guides
///  - Gyroscope Horizon Spirit Level
class CinemaOverlaysPainter extends CustomPainter {
  final LiveTelemetry telemetry;
  final double tiltDegrees;
  final bool isFlatLay;
  final bool isRecording;
  final bool showGrid;
  final bool showAnamorphic;
  final bool showZebras;
  final int zebraThreshold; // 216..248
  final bool showPeaking;
  final bool showFaces;
  final Offset? focusTapPoint;
  final double focusPulse;

  CinemaOverlaysPainter({
    required this.telemetry,
    required this.tiltDegrees,
    this.isFlatLay = false,
    this.isRecording = false,
    required this.showGrid,
    required this.showAnamorphic,
    required this.showZebras,
    required this.zebraThreshold,
    required this.showPeaking,
    required this.showFaces,
    this.focusTapPoint,
    this.focusPulse = 0.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final gw = telemetry.gridW;
    final gh = telemetry.gridH;
    final cellW = size.width / math.max(1, gw);
    final cellH = size.height / math.max(1, gh);

    // 1. Real Zebra Highlight Clipping Stripes
    if (showZebras && telemetry.zebraGrid.length >= gw * gh) {
      final zebraPaint = Paint()
        ..color = const Color(0xFFFFB020).withOpacity(0.55)
        ..strokeWidth = 2.0;

      for (int gy = 0; gy < gh; gy++) {
        for (int gx = 0; gx < gw; gx++) {
          final v = telemetry.zebraGrid[gy * gw + gx];
          if (v >= zebraThreshold) {
            final left = gx * cellW;
            final top = gy * cellH;
            final rect = Rect.fromLTWH(left, top, cellW, cellH);
            canvas.save();
            canvas.clipRect(rect);
            // Diagonal warning stripes
            final step = 8.0;
            for (double dx = -cellH; dx < cellW + cellH; dx += step) {
              canvas.drawLine(
                Offset(left + dx, top + cellH),
                Offset(left + dx + cellH, top),
                zebraPaint,
              );
            }
            canvas.restore();
          }
        }
      }
    }

    // 2. Real Focus Peaking Edge Highlights (neon cinema green)
    if (showPeaking && telemetry.peakingGrid.length >= gw * gh) {
      for (int gy = 0; gy < gh; gy++) {
        for (int gx = 0; gx < gw; gx++) {
          final strength = telemetry.peakingGrid[gy * gw + gx];
          if (strength >= 115) {
            final alpha = ((strength - 105) / 150.0).clamp(0.18, 0.72);
            final peakPaint = Paint()
              ..color = const Color(0xFF22FF88).withOpacity(alpha)
              ..style = PaintingStyle.stroke
              ..strokeWidth = strength > 175 ? 2.2 : 1.2;
            final rect = Rect.fromLTWH(
              gx * cellW + 2,
              gy * cellH + 2,
              math.max(2, cellW - 4),
              math.max(2, cellH - 4),
            );
            canvas.drawRect(rect, peakPaint);
          }
        }
      }
    }

    // 3. Optional 2.39:1 CinemaScope Aspect Matte Lines
    if (showAnamorphic) {
      final targetHeight = size.width / 2.39;
      if (targetHeight < size.height) {
        final barH = (size.height - targetHeight) * 0.5;
        final barPaint = Paint()..color = Colors.black.withOpacity(0.55);
        canvas.drawRect(Rect.fromLTWH(0, 0, size.width, barH), barPaint);
        canvas.drawRect(
            Rect.fromLTWH(0, size.height - barH, size.width, barH), barPaint);
        final border = Paint()
          ..color = const Color(0xFFFFB020).withOpacity(0.5)
          ..strokeWidth = 1.0;
        canvas.drawLine(Offset(0, barH), Offset(size.width, barH), border);
        canvas.drawLine(Offset(0, size.height - barH),
            Offset(size.width, size.height - barH), border);
      }
    }

    // 4. Rule-of-Thirds Grid & Center Horizon Spirit Level
    if (showGrid) {
      final gridPaint = Paint()
        ..color = Colors.white.withOpacity(0.20)
        ..strokeWidth = 0.8;
      canvas.drawLine(Offset(size.width / 3, 0),
          Offset(size.width / 3, size.height), gridPaint);
      canvas.drawLine(Offset(size.width * 2 / 3, 0),
          Offset(size.width * 2 / 3, size.height), gridPaint);
      canvas.drawLine(Offset(0, size.height / 3),
          Offset(size.width, size.height / 3), gridPaint);
      canvas.drawLine(Offset(0, size.height * 2 / 3),
          Offset(size.width, size.height * 2 / 3), gridPaint);

      final center = Offset(size.width * 0.5, size.height * 0.5);
      if (isFlatLay) {
        // Overhead / Flat-lay crosshair level (desk/food shots!)
        final ringPaint = Paint()
          ..color = const Color(0xFF4ADE80).withOpacity(0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6;
        canvas.drawCircle(center, 16, ringPaint);
        canvas.drawLine(Offset(center.dx - 26, center.dy),
            Offset(center.dx + 26, center.dy), ringPaint);
        canvas.drawLine(Offset(center.dx, center.dy - 26),
            Offset(center.dx, center.dy + 26), ringPaint);
      } else {
        final isLevel = tiltDegrees.abs() < 1.8;
        final levelPaint = Paint()
          ..color = isLevel ? const Color(0xFF4ADE80) : const Color(0xFFFFB020)
          ..strokeWidth = isLevel ? 2.2 : 1.6;
        // Fixed reference ticks
        final refPaint = Paint()
          ..color = Colors.white.withOpacity(0.45)
          ..strokeWidth = 1.0;
        canvas.drawLine(
          Offset(center.dx - 52, center.dy),
          Offset(center.dx - 44, center.dy),
          refPaint,
        );
        canvas.drawLine(
          Offset(center.dx + 44, center.dy),
          Offset(center.dx + 52, center.dy),
          refPaint,
        );

        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(-tiltDegrees * (math.pi / 180.0));
        canvas.drawLine(const Offset(-36, 0), const Offset(-10, 0), levelPaint);
        canvas.drawLine(const Offset(10, 0), const Offset(36, 0), levelPaint);
        canvas.drawCircle(Offset.zero, isLevel ? 3.2 : 2.0, levelPaint);
        canvas.restore();
      }
    }

    // 4b. Blackmagic-style Red Tally Recording Frame Border
    if (isRecording) {
      final tallyPaint = Paint()
        ..color = const Color(0xFFEF4444).withOpacity(0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.0;
      canvas.drawRect(
        Rect.fromLTWH(2, 2, size.width - 4, size.height - 4),
        tallyPaint,
      );
    }

    // 5. Real On-Device ML Kit Face Brackets
    if (showFaces && telemetry.faces.isNotEmpty) {
      for (int i = 0; i < telemetry.faces.length; i++) {
        final f = telemetry.faces[i];
        final rect = Rect.fromLTRB(
          f.left * size.width,
          f.top * size.height,
          f.right * size.width,
          f.bottom * size.height,
        );
        final isIssue = f.headroomPct < 6.0 ||
            (i == 0 && telemetry.faceBgDelta > 48) ||
            f.faceLum < 58;
        final color = i == 0
            ? (isIssue ? const Color(0xFFEF4444) : const Color(0xFF4ADE80))
            : const Color(0xFF38BDF8);
        final bracketPaint = Paint()
          ..color = color.withOpacity(0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;

        final len = math.min(rect.width, rect.height) * 0.22;
        // Top-left
        canvas.drawLine(
            rect.topLeft, rect.topLeft + Offset(len, 0), bracketPaint);
        canvas.drawLine(
            rect.topLeft, rect.topLeft + Offset(0, len), bracketPaint);
        // Top-right
        canvas.drawLine(
            rect.topRight, rect.topRight + Offset(-len, 0), bracketPaint);
        canvas.drawLine(
            rect.topRight, rect.topRight + Offset(0, len), bracketPaint);
        // Bottom-left
        canvas.drawLine(
            rect.bottomLeft, rect.bottomLeft + Offset(len, 0), bracketPaint);
        canvas.drawLine(
            rect.bottomLeft, rect.bottomLeft + Offset(0, -len), bracketPaint);
        // Bottom-right
        canvas.drawLine(
            rect.bottomRight, rect.bottomRight + Offset(-len, 0), bracketPaint);
        canvas.drawLine(
            rect.bottomRight, rect.bottomRight + Offset(0, -len), bracketPaint);

        // Eye-line guide inside primary face box
        if (i == 0) {
          final eyeY = (f.eyeLinePct / 100.0) * size.height;
          final eyePaint = Paint()
            ..color = color.withOpacity(0.55)
            ..strokeWidth = 1.0;
          canvas.drawLine(
              Offset(rect.left + 4, eyeY), Offset(rect.right - 4, eyeY), eyePaint);
        }
      }
    }

    // 6. Tap-to-Focus Reticle
    if (focusTapPoint != null) {
      final pt = Offset(
        focusTapPoint!.dx * size.width,
        focusTapPoint!.dy * size.height,
      );
      final half = 28.0 + (focusPulse * 8.0);
      final p = Paint()
        ..color = const Color(0xFFFFB020)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8;
      canvas.drawRect(Rect.fromCenter(center: pt, width: half * 2, height: half * 2), p);
      canvas.drawCircle(pt, 3.0, Paint()..color = const Color(0xFFFFB020));
    }
  }

  @override
  bool shouldRepaint(covariant CinemaOverlaysPainter old) => true;
}

/// Compact Blackmagic-style live RGB / Luma Histogram widget.
class LiveHistogramWidget extends StatelessWidget {
  final LiveTelemetry telemetry;
  final bool rgbMode;
  final VoidCallback onToggleMode;

  const LiveHistogramWidget({
    super.key,
    required this.telemetry,
    required this.rgbMode,
    required this.onToggleMode,
  });

  @override
  Widget build(BuildContext context) {
    final clipWarn = telemetry.highlightClipPct > 5.0;
    return GestureDetector(
      onTap: onToggleMode,
      child: Container(
        width: 112,
        height: 52,
        padding: const EdgeInsets.fromLTRB(5, 4, 5, 3),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.68),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: clipWarn
                ? const Color(0xFFEF4444)
                : Colors.white.withOpacity(0.18),
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: CustomPaint(
                painter: _HistogramPainter(
                  telemetry: telemetry,
                  rgbMode: rgbMode,
                ),
              ),
            ),
            const SizedBox(height: 1),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  rgbMode ? 'RGB' : 'LUMA',
                  style: const TextStyle(
                    fontSize: 8,
                    color: Colors.white70,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.6,
                  ),
                ),
                Text(
                  'CLIP ${telemetry.highlightClipPct.toStringAsFixed(0)}%',
                  style: TextStyle(
                    fontSize: 8,
                    color: clipWarn ? const Color(0xFFEF4444) : Colors.white54,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HistogramPainter extends CustomPainter {
  final LiveTelemetry telemetry;
  final bool rgbMode;

  _HistogramPainter({required this.telemetry, required this.rgbMode});

  @override
  void paint(Canvas canvas, Size size) {
    if (rgbMode && telemetry.rHist.isNotEmpty) {
      _drawCurve(canvas, size, telemetry.rHist,
          const Color(0xFFEF4444).withOpacity(0.75));
      _drawCurve(canvas, size, telemetry.gHist,
          const Color(0xFF22C55E).withOpacity(0.75));
      _drawCurve(canvas, size, telemetry.bHist,
          const Color(0xFF3B82F6).withOpacity(0.8));
    } else if (telemetry.lumaHist.isNotEmpty) {
      _drawFilled(
          canvas, size, telemetry.lumaHist, Colors.white.withOpacity(0.65));
    } else {
      final flat = Paint()
        ..color = Colors.white24
        ..strokeWidth = 1;
      canvas.drawLine(
          Offset(0, size.height), Offset(size.width, size.height), flat);
    }
  }

  void _drawCurve(Canvas canvas, Size size, List<double> bins, Color color) {
    if (bins.isEmpty) return;
    final path = Path();
    for (int i = 0; i < bins.length; i++) {
      final x = (i / math.max(1, bins.length - 1)) * size.width;
      final y = size.height - (bins[i].clamp(0.0, 1.0) * size.height);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    canvas.drawPath(path, paint);
  }

  void _drawFilled(Canvas canvas, Size size, List<double> bins, Color color) {
    if (bins.isEmpty) return;
    final path = Path()..moveTo(0, size.height);
    for (int i = 0; i < bins.length; i++) {
      final x = (i / math.max(1, bins.length - 1)) * size.width;
      final y = size.height - (bins[i].clamp(0.0, 1.0) * size.height);
      path.lineTo(x, y);
    }
    path.lineTo(size.width, size.height);
    path.close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _HistogramPainter old) => true;
}

/// 360° Polar Radar visualizing live Pan Scout sweep or completed surroundings light/clutter map.
class ScoutRadarWidget extends StatelessWidget {
  final double progressDeg;
  final double currentYawDeg;
  final List<double> sectorLuminance;
  final double? keyLightYawDeg;
  final double? cleanestBgYawDeg;
  final double size;

  const ScoutRadarWidget({
    super.key,
    required this.progressDeg,
    required this.currentYawDeg,
    required this.sectorLuminance,
    this.keyLightYawDeg,
    this.cleanestBgYawDeg,
    this.size = 132,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RadarPainter(
          progressDeg: progressDeg,
          currentYawDeg: currentYawDeg,
          sectorLuminance: sectorLuminance,
          keyLightYawDeg: keyLightYawDeg,
          cleanestBgYawDeg: cleanestBgYawDeg,
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  final double progressDeg;
  final double currentYawDeg;
  final List<double> sectorLuminance;
  final double? keyLightYawDeg;
  final double? cleanestBgYawDeg;

  _RadarPainter({
    required this.progressDeg,
    required this.currentYawDeg,
    required this.sectorLuminance,
    this.keyLightYawDeg,
    this.cleanestBgYawDeg,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width * 0.5, size.height * 0.5);
    final r = size.width * 0.44;

    // Background rings
    canvas.drawCircle(c, r, Paint()..color = Colors.black.withOpacity(0.55));
    final ringPaint = Paint()
      ..color = Colors.white.withOpacity(0.16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawCircle(c, r, ringPaint);
    canvas.drawCircle(c, r * 0.65, ringPaint);

    // 12 directional light sectors
    if (sectorLuminance.length == 12) {
      for (int i = 0; i < 12; i++) {
        final lumNorm = (sectorLuminance[i] / 255.0).clamp(0.15, 1.0);
        final startRad = ((i * 30.0) - 90.0) * math.pi / 180.0;
        final sweepRad = (28.0) * math.pi / 180.0;
        final segPaint = Paint()
          ..color = Color.lerp(
            const Color(0xFF1E293B),
            const Color(0xFFFFB020),
            lumNorm,
          )!
              .withOpacity(0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.28;
        canvas.drawArc(
          Rect.fromCircle(center: c, radius: r * 0.78),
          startRad,
          sweepRad,
          false,
          segPaint,
        );
      }
    }

    // Progress arc
    final progRad = (progressDeg.clamp(0.0, 360.0)) * math.pi / 180.0;
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      progRad,
      false,
      Paint()
        ..color = progressDeg >= 300
            ? const Color(0xFF4ADE80)
            : const Color(0xFFFFB020)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );

    // Key Light dot (amber sun marker)
    if (keyLightYawDeg != null) {
      final a = (keyLightYawDeg! - 90.0) * math.pi / 180.0;
      final pt = Offset(c.dx + math.cos(a) * r * 0.85, c.dy + math.sin(a) * r * 0.85);
      canvas.drawCircle(pt, 5.5, Paint()..color = const Color(0xFFFFD166));
    }

    // Cleanest Background dot (cyan marker)
    if (cleanestBgYawDeg != null) {
      final a = (cleanestBgYawDeg! - 90.0) * math.pi / 180.0;
      final pt = Offset(c.dx + math.cos(a) * r * 0.85, c.dy + math.sin(a) * r * 0.85);
      canvas.drawCircle(pt, 5.5, Paint()..color = const Color(0xFF38BDF8));
    }

    // Live yaw pointer
    final yawRad = (currentYawDeg - 90.0) * math.pi / 180.0;
    final tip = Offset(c.dx + math.cos(yawRad) * r, c.dy + math.sin(yawRad) * r);
    canvas.drawLine(
      c,
      tip,
      Paint()
        ..color = Colors.white
        ..strokeWidth = 1.8,
    );
    canvas.drawCircle(c, 3.5, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _RadarPainter old) => true;
}
