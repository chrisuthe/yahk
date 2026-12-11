import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

enum ParticleKind { rain, snow }

class _Particle {
  // All normalized to 0..1 parent dimensions (respawn is cheap).
  double x;
  double y;
  double vx; // units: parent-fraction per second
  double vy;
  double size; // pixels
  double opacity; // 0..1
  double rot; // radians (snow uses this)
  _Particle({
    required this.x, required this.y,
    required this.vx, required this.vy,
    required this.size, required this.opacity, required this.rot,
  });
}

/// Single-ticker rain or snow particle engine. Respawns particles at the
/// top once they exit the bottom. Caps (from handoff doc §05) are enforced
/// at the call site — pass a small [count] on flutter-pi (≤80 rain, ≤60 snow).
class ParticleField extends StatefulWidget {
  final int count;
  final ParticleKind kind;
  final double speedMult; // 0.75 light, 1.0 moderate, 1.4 heavy
  final Color tint;

  const ParticleField({
    super.key,
    required this.count,
    required this.kind,
    this.speedMult = 1.0,
    this.tint = const Color(0xFFB8D4FF),
  });

  @override
  State<ParticleField> createState() => _ParticleFieldState();
}

class _ParticleFieldState extends State<ParticleField> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _repaint = _FrameNotifier();
  final math.Random _rng = math.Random();
  final List<_Particle> _particles = [];
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _particles.addAll(List.generate(widget.count, (_) => _spawn(offscreen: false)));
    _ticker = createTicker(_onTick)..start();
  }

  _Particle _spawn({required bool offscreen}) {
    if (widget.kind == ParticleKind.rain) {
      return _Particle(
        x: _rng.nextDouble(),
        y: offscreen ? -0.1 : _rng.nextDouble(),
        vx: 0,
        vy: (1.1 + _rng.nextDouble() * 0.8) * widget.speedMult, // fall 1.1..1.9 fractions/sec
        // Longer + brighter streaks so rain reads against the hourly strip
        // and forecast cards, which paint dark translucent backgrounds.
        size: 22 + _rng.nextDouble() * 22, // length 22..44 px
        opacity: 0.6 + _rng.nextDouble() * 0.4, // 0.6..1.0
        rot: 14 * math.pi / 180, // 14° from vertical
      );
    } else {
      return _Particle(
        x: _rng.nextDouble(),
        y: offscreen ? -0.05 : _rng.nextDouble(),
        vx: (-20 + _rng.nextDouble() * 40) / 800, // horizontal drift in parent-fractions/sec
        vy: (0.06 + _rng.nextDouble() * 0.08) * widget.speedMult,
        size: 2 + _rng.nextDouble() * 5,
        opacity: 0.5 + _rng.nextDouble() * 0.5,
        rot: _rng.nextDouble() * math.pi * 2,
      );
    }
  }

  void _onTick(Duration now) {
    final dt = (_last == Duration.zero) ? 0.016 : (now - _last).inMicroseconds / 1e6;
    _last = now;
    for (final p in _particles) {
      p.y += p.vy * dt;
      p.x += p.vx * dt;
      if (widget.kind == ParticleKind.snow) p.rot += 0.5 * dt;
      if (p.y > 1.1) {
        final fresh = _spawn(offscreen: true);
        p.x = fresh.x;
        p.y = fresh.y;
        p.vx = fresh.vx;
        p.vy = fresh.vy;
        p.size = fresh.size;
        p.opacity = fresh.opacity;
        p.rot = fresh.rot;
      }
    }
    _repaint.tick();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // SizedBox.expand forces tight infinite constraints down to CustomPaint.
    return RepaintBoundary(
      child: IgnorePointer(
        child: SizedBox.expand(
          child: CustomPaint(
            painter: _ParticlePainter(
              particles: _particles,
              kind: widget.kind,
              tint: widget.tint,
              repaint: _repaint,
            ),
          ),
        ),
      ),
    );
  }
}

class _FrameNotifier extends ChangeNotifier {
  void tick() => notifyListeners();
}

class _ParticlePainter extends CustomPainter {
  final List<_Particle> particles;
  final ParticleKind kind;
  final Color tint;
  final Paint _paint = Paint()..strokeCap = StrokeCap.round;

  _ParticlePainter({
    required this.particles,
    required this.kind,
    required this.tint,
    required super.repaint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (kind == ParticleKind.rain) {
      _paint.style = PaintingStyle.stroke;
      _paint.strokeWidth = 2.4;
      for (final p in particles) {
        final cx = p.x * size.width;
        final cy = p.y * size.height;
        final dx = -math.sin(p.rot) * p.size;
        final dy = math.cos(p.rot) * p.size;
        // Soft tail + crisp leading half using a single reused Paint (no per-drop shader alloc).
        _paint.color = tint.withValues(alpha: p.opacity * 0.35);
        canvas.drawLine(Offset(cx, cy), Offset(cx + dx * 0.5, cy + dy * 0.5), _paint);
        _paint.color = tint.withValues(alpha: p.opacity);
        canvas.drawLine(Offset(cx + dx * 0.5, cy + dy * 0.5), Offset(cx + dx, cy + dy), _paint);
      }
    } else {
      _paint.style = PaintingStyle.fill;
      for (final p in particles) {
        final cx = p.x * size.width;
        final cy = p.y * size.height;
        final r = p.size / 2;
        final center = Offset(cx, cy);
        // Soft outer halo + bright core without per-flake MaskFilter.blur GPU passes.
        _paint.color = Colors.white.withValues(alpha: p.opacity * 0.3);
        canvas.drawCircle(center, r * 1.6, _paint);
        _paint.color = Colors.white.withValues(alpha: p.opacity);
        canvas.drawCircle(center, r, _paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ParticlePainter old) =>
      old.kind != kind || old.tint != tint;
}
