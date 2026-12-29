import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Tactile Blackmagic-style horizontal ruler wheel slider for pro manual camera controls
/// (ISO, Shutter, Kelvin WB, EV Bias, Manual Focus).
class ProWheelSlider extends StatefulWidget {
  final String label;
  final String displayValue;
  final List<String> stepLabels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final bool? isAuto;
  final VoidCallback? onToggleAuto;
  final VoidCallback? onClose;

  const ProWheelSlider({
    super.key,
    required this.label,
    required this.displayValue,
    required this.stepLabels,
    required this.selectedIndex,
    required this.onChanged,
    this.isAuto,
    this.onToggleAuto,
    this.onClose,
  });

  @override
  State<ProWheelSlider> createState() => _ProWheelSliderState();
}

class _ProWheelSliderState extends State<ProWheelSlider> {
  double _dragAccum = 0.0;
  static const double _pxPerStep = 22.0;

  @override
  Widget build(BuildContext context) {
    final maxIdx = (widget.stepLabels.length - 1).clamp(0, 999);
    final idx = widget.selectedIndex.clamp(0, maxIdx);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF0E1117).withOpacity(0.92),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFB020).withOpacity(0.45)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                widget.label,
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xFFFFB020),
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                widget.displayValue,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              if (widget.onToggleAuto != null && widget.isAuto != null)
                GestureDetector(
                  onTap: widget.onToggleAuto,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: widget.isAuto!
                          ? const Color(0xFF38BDF8).withOpacity(0.22)
                          : const Color(0xFFFFB020).withOpacity(0.22),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: widget.isAuto!
                            ? const Color(0xFF38BDF8)
                            : const Color(0xFFFFB020),
                      ),
                    ),
                    child: Text(
                      widget.isAuto! ? 'AUTO' : 'MANUAL',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: widget.isAuto!
                            ? const Color(0xFF38BDF8)
                            : const Color(0xFFFFB020),
                      ),
                    ),
                  ),
                ),
              if (widget.onClose != null) ...[
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: widget.onClose,
                  child: const Icon(Icons.close, size: 18, color: Colors.white54),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (_) => _dragAccum = 0.0,
            onHorizontalDragUpdate: (details) {
              _dragAccum -= details.delta.dx;
              while (_dragAccum >= _pxPerStep && idx < maxIdx) {
                _dragAccum -= _pxPerStep;
                HapticFeedback.selectionClick();
                widget.onChanged((idx + 1).clamp(0, maxIdx));
                return;
              }
              while (_dragAccum <= -_pxPerStep && idx > 0) {
                _dragAccum += _pxPerStep;
                HapticFeedback.selectionClick();
                widget.onChanged((idx - 1).clamp(0, maxIdx));
                return;
              }
            },
            child: SizedBox(
              height: 44,
              width: double.infinity,
              child: CustomPaint(
                painter: _WheelTicksPainter(
                  labels: widget.stepLabels,
                  selectedIndex: idx,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WheelTicksPainter extends CustomPainter {
  final List<String> labels;
  final int selectedIndex;

  _WheelTicksPainter({required this.labels, required this.selectedIndex});

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width * 0.5;
    const spacing = 22.0;

    final tickPaint = Paint()
      ..color = Colors.white.withOpacity(0.35)
      ..strokeWidth = 1.2;

    for (int i = 0; i < labels.length; i++) {
      final dx = (i - selectedIndex) * spacing;
      final x = centerX + dx;
      if (x < -20 || x > size.width + 20) continue;

      final distNorm = (1.0 - (dx.abs() / (size.width * 0.5))).clamp(0.15, 1.0);
      final isSelected = i == selectedIndex;
      final isMajor = i % 2 == 0 || isSelected;
      final tickH = isSelected ? 22.0 : (isMajor ? 14.0 : 9.0);

      tickPaint.color = isSelected
          ? const Color(0xFFFFB020)
          : Colors.white.withOpacity(0.55 * distNorm);
      tickPaint.strokeWidth = isSelected ? 2.6 : 1.2;

      canvas.drawLine(
        Offset(x, size.height - 6),
        Offset(x, size.height - 6 - tickH),
        tickPaint,
      );

      if (isMajor && (i - selectedIndex).abs() % 2 == 0) {
        final tp = TextPainter(
          text: TextSpan(
            text: labels[i],
            style: TextStyle(
              fontSize: isSelected ? 10 : 9,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              color: isSelected
                  ? const Color(0xFFFFB020)
                  : Colors.white.withOpacity(0.65 * distNorm),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width * 0.5, 2));
      }
    }

    // Center hairline indicator
    final markerPaint = Paint()
      ..color = const Color(0xFFFFB020)
      ..strokeWidth = 2.0;
    canvas.drawLine(
      Offset(centerX, 0),
      Offset(centerX, size.height),
      markerPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _WheelTicksPainter old) =>
      old.selectedIndex != selectedIndex || old.labels != labels;
}
