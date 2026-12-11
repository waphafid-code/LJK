import 'dart:async';

import 'package:flutter/material.dart';

import '../providers/app_state_provider.dart';

/// Branded Deep Navy splash screen with animated LJK scan-beam reticle.
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    required this.provider,
    required this.onFinished,
    this.minDuration = const Duration(milliseconds: 950),
  });

  final AppStateProvider provider;
  final VoidCallback onFinished;
  final Duration minDuration;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fadeIn;
  bool _minElapsed = false;
  bool _completed = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final reduceMotion = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations;

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _fadeIn = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.45, curve: Curves.easeOutCubic),
    );

    if (reduceMotion) {
      _controller.value = 0.5;
    } else {
      _controller.repeat(reverse: true);
    }

    widget.provider.addListener(_tryFinish);
    _timer = Timer(widget.minDuration, () {
      _minElapsed = true;
      _tryFinish();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.provider.removeListener(_tryFinish);
    _controller.dispose();
    super.dispose();
  }

  void _tryFinish() {
    if (_completed || !mounted) return;
    if (_minElapsed && widget.provider.isInitialized) {
      _completed = true;
      widget.onFinished();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: SafeArea(
        child: Center(
          child: FadeTransition(
            opacity: Tween<double>(begin: 0.7, end: 1.0).animate(_fadeIn),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 112,
                  height: 112,
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) {
                      return CustomPaint(
                        painter: _SplashEmblemPainter(
                          beamProgress: _controller.value,
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  'LJK Scanner UAS',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                      ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'SMAN 4 PADANG • KOREKSI OFFLINE 2B',
                  style: TextStyle(
                    color: Color(0xFF34D399),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                  ),
                ),
                const SizedBox(height: 28),
                const SizedBox(
                  width: 160,
                  child: ClipRRect(
                    borderRadius: BorderRadius.all(Radius.circular(999)),
                    child: LinearProgressIndicator(
                      minHeight: 3,
                      backgroundColor: Color(0xFF1E293B),
                      valueColor: AlwaysStoppedAnimation<Color>(
                        Color(0xFF10B981),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SplashEmblemPainter extends CustomPainter {
  const _SplashEmblemPainter({required this.beamProgress});

  final double beamProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final cardRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.18, h * 0.10, w * 0.64, h * 0.80),
      const Radius.circular(10),
    );
    canvas.drawRRect(cardRect, Paint()..color = const Color(0xFFF8FAFC));

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.25, h * 0.18, w * 0.34, h * 0.08),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFF0F172A),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.62, h * 0.18, w * 0.13, h * 0.08),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFF2563EB),
    );

    const shaded = [1, 2, 0];
    final ringPaint = Paint()
      ..color = const Color(0xFF94A3B8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final fillPaint = Paint()..color = const Color(0xFF10B981);

    for (var r = 0; r < 3; r++) {
      final cy = h * (0.40 + r * 0.17);
      for (var c = 0; c < 4; c++) {
        final cx = w * (0.30 + c * 0.135);
        canvas.drawCircle(
          Offset(cx, cy),
          w * 0.044,
          c == shaded[r] ? fillPaint : ringPaint,
        );
      }
    }

    // Corner viewfinder brackets
    final bracketPaint = Paint()
      ..color = const Color(0xFF10B981)
      ..strokeWidth = 3.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final pad = w * 0.08;
    const arm = 16.0;
    final path = Path()
      ..moveTo(pad, pad + arm)
      ..lineTo(pad, pad)
      ..lineTo(pad + arm, pad)
      ..moveTo(w - pad - arm, pad)
      ..lineTo(w - pad, pad)
      ..lineTo(w - pad, pad + arm)
      ..moveTo(pad, h - pad - arm)
      ..lineTo(pad, h - pad)
      ..lineTo(pad + arm, h - pad)
      ..moveTo(w - pad - arm, h - pad)
      ..lineTo(w - pad, h - pad)
      ..lineTo(w - pad, h - pad - arm);
    canvas.drawPath(path, bracketPaint);

    // Animated horizontal beam
    final beamY = h * (0.26 + beamProgress * 0.56);
    canvas.drawLine(
      Offset(w * 0.10, beamY),
      Offset(w * 0.90, beamY),
      Paint()
        ..color = const Color(0xFF34D399)
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SplashEmblemPainter oldDelegate) =>
      oldDelegate.beamProgress != beamProgress;
}
