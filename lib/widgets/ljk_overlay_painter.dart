import 'package:flutter/material.dart';

import '../models/layout_config_model.dart';

/// Paints the camera viewfinder guide with darkened exterior, technical Swiss corner
/// brackets, animated laser scan sweep line, and calibrated header/answer divider.
class LjkOverlayPainter extends CustomPainter {
  const LjkOverlayPainter({
    this.isAligned = false,
    this.layoutConfig,
    this.scanProgress,
    this.focusPointNormalized,
  });

  final bool isAligned;
  final LayoutConfig? layoutConfig;
  final double? scanProgress;
  final Offset? focusPointNormalized;

  double get _headerRatio {
    final cfg = layoutConfig;
    if (cfg == null) return 0.28;
    if (cfg.identityMode == IdentityReadMode.omrIdentityGrid) {
      final bottom = [
        cfg.identityClassGridRect.bottom,
        cfg.identityAbsenGridRect.bottom,
        cfg.identityNameGridRect.bottom,
        cfg.identityPackageGridRect.bottom,
      ].reduce((a, b) => a > b ? a : b);
      return bottom.clamp(0.18, 0.38);
    }
    final bottom = [
      cfg.headerRect.bottom,
      cfg.classBoxRect.bottom,
      cfg.packageBoxRect.bottom,
    ].reduce((a, b) => a > b ? a : b);
    return bottom.clamp(0.18, 0.38);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final horizontalMargin = size.width * 0.065;
    final topOffset = size.height * 0.145;
    final bottomOffset = size.height * 0.17;
    final frameWidth = size.width - horizontalMargin * 2;
    final maxFrameHeight = size.height - topOffset - bottomOffset;
    final frameHeight = (frameWidth * 1.42).clamp(220.0, maxFrameHeight);
    final frameTop =
        topOffset + ((maxFrameHeight - frameHeight) / 2).clamp(0.0, 80.0);

    final frameRect = Rect.fromLTWH(
      horizontalMargin,
      frameTop,
      frameWidth,
      frameHeight,
    );

    // Semi-transparent mask outside guide rectangle.
    final outerPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final innerPath = Path()
      ..addRRect(RRect.fromRectAndRadius(frameRect, const Radius.circular(12)));
    final maskPath = Path.combine(PathOperation.difference, outerPath, innerPath);
    canvas.drawPath(
      maskPath,
      Paint()..color = const Color(0xA60F172A),
    );

    final bracketColor =
        isAligned ? const Color(0xFF10B981) : const Color(0xFFF8FAFC);
    final accentBeam =
        isAligned ? const Color(0xFF10B981) : const Color(0xFF38BDF8);

    // Subtle hairline border around the sheet frame.
    canvas.drawRRect(
      RRect.fromRectAndRadius(frameRect, const Radius.circular(12)),
      Paint()
        ..color = bracketColor.withValues(alpha: 0.40)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );

    // Calibrated header vs answer grid divider line.
    final ratio = _headerRatio;
    final headerDividerY = frameRect.top + frameRect.height * ratio;
    final dashedPaint = Paint()
      ..color = bracketColor.withValues(alpha: 0.78)
      ..strokeWidth = 1.4;
    const dashW = 7.0;
    const gapW = 5.0;
    var dx = frameRect.left + 12;
    while (dx < frameRect.right - 12) {
      final endX = (dx + dashW).clamp(frameRect.left + 12, frameRect.right - 12);
      canvas.drawLine(
        Offset(dx, headerDividerY),
        Offset(endX, headerDividerY),
        dashedPaint,
      );
      dx += dashW + gapW;
    }

    // Animated laser scan sweep beam inside the frame.
    final progress = scanProgress;
    if (progress != null) {
      final y = frameRect.top + 14 + (frameRect.height - 28) * progress.clamp(0.0, 1.0);
      final glowRect = Rect.fromLTWH(
        frameRect.left + 6,
        y - 18,
        frameRect.width - 12,
        36,
      );
      canvas.drawRect(
        glowRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              accentBeam.withValues(alpha: 0.0),
              accentBeam.withValues(alpha: 0.22),
              accentBeam.withValues(alpha: 0.0),
            ],
          ).createShader(glowRect),
      );
      canvas.drawLine(
        Offset(frameRect.left + 10, y),
        Offset(frameRect.right - 10, y),
        Paint()
          ..color = accentBeam.withValues(alpha: 0.92)
          ..strokeWidth = 2.0,
      );
    }

    // Technical corner brackets.
    const cornerLen = 28.0;
    final cornerPaint = Paint()
      ..color = bracketColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.8
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(
      frameRect.topLeft,
      frameRect.topLeft + const Offset(cornerLen, 0),
      cornerPaint,
    );
    canvas.drawLine(
      frameRect.topLeft,
      frameRect.topLeft + const Offset(0, cornerLen),
      cornerPaint,
    );

    canvas.drawLine(
      frameRect.topRight,
      frameRect.topRight + const Offset(-cornerLen, 0),
      cornerPaint,
    );
    canvas.drawLine(
      frameRect.topRight,
      frameRect.topRight + const Offset(0, cornerLen),
      cornerPaint,
    );

    canvas.drawLine(
      frameRect.bottomLeft,
      frameRect.bottomLeft + const Offset(cornerLen, 0),
      cornerPaint,
    );
    canvas.drawLine(
      frameRect.bottomLeft,
      frameRect.bottomLeft + const Offset(0, -cornerLen),
      cornerPaint,
    );

    canvas.drawLine(
      frameRect.bottomRight,
      frameRect.bottomRight + const Offset(-cornerLen, 0),
      cornerPaint,
    );
    canvas.drawLine(
      frameRect.bottomRight,
      frameRect.bottomRight + const Offset(0, -cornerLen),
      cornerPaint,
    );

    // Optional tap-to-focus reticle.
    final focusPt = focusPointNormalized;
    if (focusPt != null) {
      final fx = focusPt.dx * size.width;
      final fy = focusPt.dy * size.height;
      canvas.drawCircle(
        Offset(fx, fy),
        22,
        Paint()
          ..color = const Color(0xFF38BDF8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      canvas.drawCircle(
        Offset(fx, fy),
        4,
        Paint()..color = const Color(0xFF38BDF8),
      );
    }

    final headerPct = (ratio * 100).round();
    final modeHint = layoutConfig?.identityMode == IdentityReadMode.omrIdentityGrid
        ? 'OMR GRID'
        : 'TULISAN 2B';
    _drawLabel(
      canvas,
      'IDENTITAS & TIPE SOAL A/B ($headerPct% • $modeHint)',
      Offset(frameRect.left + 12, frameRect.top + 8),
      bracketColor,
    );
    _drawLabel(
      canvas,
      'KOTAK JAWABAN OMR (${100 - headerPct}%)',
      Offset(frameRect.left + 12, headerDividerY + 7),
      bracketColor,
    );
  }

  void _drawLabel(Canvas canvas, String text, Offset offset, Color color) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color.withValues(alpha: 0.92),
          fontSize: 10.2,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.55,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant LjkOverlayPainter oldDelegate) {
    return oldDelegate.isAligned != isAligned ||
        oldDelegate.layoutConfig != layoutConfig ||
        oldDelegate.scanProgress != scanProgress ||
        oldDelegate.focusPointNormalized != focusPointNormalized;
  }
}
