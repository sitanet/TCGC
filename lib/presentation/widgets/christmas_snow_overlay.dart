import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../core/constants/api_constants.dart';

class _SnowParticle {
  double x;
  double y;
  final double size;
  final double speed;
  final double swayPhase;
  final double alpha;
  final bool isCap;
  double rotation;
  final double rotSpeed;

  _SnowParticle({
    required this.x,
    required this.y,
    required this.size,
    required this.speed,
    required this.swayPhase,
    required this.alpha,
    required this.isCap,
    required this.rotation,
    required this.rotSpeed,
  });
}

/// Global non-blocking Christmas snow & falling Santa cap overlay
/// controlled from the backend via GET /api/christmas-effect/.
class ChristmasSnowOverlay extends StatefulWidget {
  const ChristmasSnowOverlay({super.key});

  @override
  State<ChristmasSnowOverlay> createState() => _ChristmasSnowOverlayState();
}

class _ChristmasSnowOverlayState extends State<ChristmasSnowOverlay>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  late final List<_SnowParticle> _particles;
  final Random _rng = Random();
  Timer? _pollTimer;
  bool _enabled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _particles = [
      ...List.generate(
        26,
        (_) => _SnowParticle(
          x: _rng.nextDouble(),
          y: _rng.nextDouble(),
          size: 2.0 + _rng.nextDouble() * 2.8,
          speed: 0.0012 + _rng.nextDouble() * 0.0015,
          swayPhase: _rng.nextDouble() * pi * 2,
          alpha: 0.40 + _rng.nextDouble() * 0.45,
          isCap: false,
          rotation: 0,
          rotSpeed: 0,
        ),
      ),
      ...List.generate(
        7,
        (_) => _SnowParticle(
          x: _rng.nextDouble(),
          y: _rng.nextDouble() - 0.5,
          size: 14 + _rng.nextDouble() * 8,
          speed: 0.0014 + _rng.nextDouble() * 0.0012,
          swayPhase: _rng.nextDouble() * pi * 2,
          alpha: 0.95,
          isCap: true,
          rotation: (_rng.nextDouble() - 0.5) * 0.5,
          rotSpeed: (_rng.nextDouble() - 0.5) * 0.015,
        ),
      ),
    ];

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )
      ..addListener(() {
        if (!_enabled) return;
        for (final p in _particles) {
          p.y += p.speed;
          p.rotation += p.rotSpeed;
          if (p.y > 1.05) {
            p.y = -0.05;
            p.x = _rng.nextDouble();
          }
        }
      });

    // Defer network check slightly so cold start paints its first frame without contention
    Future.delayed(const Duration(milliseconds: 900), () {
      if (mounted) _fetchStatus();
    });
    _pollTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _fetchStatus(),
    );
  }

  Future<void> _fetchStatus() async {
    try {
      final resp = await http
          .get(Uri.parse('${ApiConstants.baseUrl}/christmas-effect/'))
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final next = data['enabled'] == true;
        if (mounted && next != _enabled) {
          setState(() => _enabled = next);
          if (next) {
            if (!_controller.isAnimating) _controller.repeat();
          } else {
            _controller.stop();
          }
        }
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _enabled) {
      if (!_controller.isAnimating) _controller.repeat();
      _fetchStatus();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_enabled) return const SizedBox.shrink();
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (_, __) => CustomPaint(
          painter: _ChristmasSnowPainter(_particles),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _ChristmasSnowPainter extends CustomPainter {
  final List<_SnowParticle> particles;
  static final Paint _hatPaint = Paint()
    ..color = const Color(0xFFD92626)
    ..style = PaintingStyle.fill;
  static final Paint _whitePaint = Paint()
    ..color = Colors.white
    ..style = PaintingStyle.fill;
  static final Paint _snowPaint = Paint()..style = PaintingStyle.fill;

  _ChristmasSnowPainter(this.particles);

  void _drawSantaCap(Canvas canvas, Offset center, double size, double rot) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(rot);

    final hatPath = Path()
      ..moveTo(-size * 0.52, size * 0.25)
      ..quadraticBezierTo(-size * 0.1, -size * 0.58, size * 0.35, -size * 0.42)
      ..quadraticBezierTo(size * 0.22, 0, size * 0.52, size * 0.25)
      ..close();
    canvas.drawPath(hatPath, _hatPaint);

    final brimRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(-size * 0.58, size * 0.18, size * 1.16, size * 0.26),
      Radius.circular(size * 0.13),
    );
    canvas.drawRRect(brimRect, _whitePaint);

    canvas.drawCircle(
      Offset(size * 0.36, -size * 0.42),
      size * 0.15,
      _whitePaint,
    );

    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in particles) {
      final swayX = sin(p.swayPhase + p.y * 12) * (p.isCap ? 14.0 : 8.0);
      final pos = Offset(
        (p.x * size.width + swayX).clamp(-30.0, size.width + 30.0),
        p.y * size.height,
      );
      if (p.isCap) {
        _drawSantaCap(canvas, pos, p.size, p.rotation);
      } else {
        _snowPaint.color = Colors.white.withValues(alpha: p.alpha);
        canvas.drawCircle(pos, p.size, _snowPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ChristmasSnowPainter oldDelegate) => true;
}
