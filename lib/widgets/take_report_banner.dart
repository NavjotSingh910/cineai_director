import 'package:flutter/material.dart';
import '../models/cine_models.dart';

/// Instant post-recording "Dailies" Take Score Card.
/// Pops up right after stopping a recording with real stability, sharpness,
/// highlight stats, a 1-line tip, and a one-tap APPLY FIX button.
class TakeReportBanner extends StatelessWidget {
  final TakeReport report;
  final VoidCallback onDismiss;
  final VoidCallback? onApplyFix;

  const TakeReportBanner({
    super.key,
    required this.report,
    required this.onDismiss,
    this.onApplyFix,
  });

  @override
  Widget build(BuildContext context) {
    final Color accent = report.score >= 85
        ? const Color(0xFF4ADE80)
        : (report.score >= 68
            ? const Color(0xFFFFB020)
            : const Color(0xFFEF4444));
    final hasFix =
        report.suggestedEvDelta.abs() >= 0.2 || report.suggestLock;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0E121A).withOpacity(0.95),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withOpacity(0.75), width: 1.4),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.55),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: accent.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'TAKE ${report.score}/100  •  ${report.verdict}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: accent,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '${report.durationSec}s',
                style: const TextStyle(fontSize: 11, color: Colors.white54),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                onTap: onDismiss,
                child: const Icon(Icons.close, size: 18, color: Colors.white54),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _stat('STABILITY', '${report.stabilityPct}%',
                  report.stabilityPct >= 75),
              _stat('SHARPNESS', '${report.sharpnessPct}%',
                  report.sharpnessPct >= 28),
              _stat('CLIPPING', '${report.highlightClipAvg.toStringAsFixed(1)}%',
                  report.highlightClipAvg <= 3.5),
              _stat('TILT ERR', '${report.horizonErrAvg.toStringAsFixed(1)}°',
                  report.horizonErrAvg <= 3.0),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            report.tip,
            style: const TextStyle(
                fontSize: 12, color: Colors.white70, height: 1.3),
          ),
          if (hasFix && onApplyFix != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: onApplyFix,
                icon: const Icon(Icons.auto_fix_high, size: 16),
                label: Text(
                  report.suggestedEvDelta.abs() >= 0.2
                      ? 'APPLY FIX (${report.suggestedEvDelta > 0 ? "+" : ""}${report.suggestedEvDelta.toStringAsFixed(1)} EV)'
                      : 'LOCK AE/AF FOR RE-SHOOT',
                  style: const TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _stat(String label, String val, bool good) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 8.5, color: Colors.white54)),
        const SizedBox(height: 2),
        Text(
          val,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.bold,
            color: good ? const Color(0xFF4ADE80) : const Color(0xFFFFB020),
          ),
        ),
      ],
    );
  }
}
