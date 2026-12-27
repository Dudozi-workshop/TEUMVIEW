import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Seasonal / ambient panel backgrounds.
///
/// The settled design is a quiet screen: thin numerals, whitespace,
/// hairlines, no card backgrounds. A flat black wall reads cold, so
/// these backgrounds add only a deep gradient, a soft glow, and slow
/// falling particles behind the panels — personality stays in the
/// clock face, the background only sets the season's mood.
///
/// Stored per board in `board_wall_<id>` as `ambient_<name>`, next to
/// the legacy photo walls. `season` follows the calendar.
enum AmbientBackground {
  season('계절 자동', '달에 맞춰 눈·꽃잎·비·낙엽이 바뀌어요'),
  snow('겨울 눈', '깊은 밤하늘에 눈이 천천히 내려요'),
  petals('봄 꽃잎', '어두운 보랏빛에 꽃잎이 흩날려요'),
  rain('여름 비', '차분한 빗줄기가 조용히 내려요'),
  leaves('가을 낙엽', '따뜻한 어둠에 낙엽이 떨어져요'),
  stars('별빛', '맑은 밤하늘의 별이 반짝여요'),
  pixel('픽셀 도트', '도트 격자 위에 작은 픽셀이 반짝여요'),
  aurora('새벽 오로라', '새벽빛 띠가 천천히 흘러요');

  const AmbientBackground(this.label, this.description);
  final String label, description;

  String get storedId => 'ambient_$name';

  /// The concrete effect for [now]; [season] resolves by month.
  AmbientBackground resolve(DateTime now) => switch (this) {
        AmbientBackground.season => switch (now.month) {
            12 || 1 || 2 => AmbientBackground.snow,
            3 || 4 || 5 => AmbientBackground.petals,
            6 || 7 || 8 => AmbientBackground.rain,
            _ => AmbientBackground.leaves,
          },
        _ => this,
      };

  /// Representative wall color, used for ink contrast decisions.
  Color get wallColor => switch (resolve(DateTime(2026, 12))) {
        AmbientBackground.snow => const Color(0xff0a1424),
        AmbientBackground.petals => const Color(0xff1a1020),
        AmbientBackground.rain => const Color(0xff0c1620),
        AmbientBackground.leaves => const Color(0xff1c120a),
        AmbientBackground.pixel => const Color(0xff050505),
        AmbientBackground.aurora => const Color(0xff0a1626),
        _ => const Color(0xff070d1f),
      };

  static AmbientBackground? fromStored(String? id) {
    for (final bg in values) {
      if (bg.storedId == id) return bg;
    }
    return null;
  }
}

/// Animated ambient background. Particles are seeded deterministically
/// so the scene is stable across rebuilds; motion is slow and stops
/// entirely when the platform asks to reduce animations.
class AmbientBackgroundView extends StatefulWidget {
  const AmbientBackgroundView({
    super.key,
    required this.background,
    this.now,
    this.staticTime,
  });

  final AmbientBackground background;

  /// Injectable clock for tests/captures; defaults to [DateTime.now].
  final DateTime? now;

  /// When set, renders one fixed frame at this phase (0..1) instead of
  /// animating. Used by captures and tests.
  final double? staticTime;

  @override
  State<AmbientBackgroundView> createState() => _AmbientBackgroundViewState();
}

class _AmbientBackgroundViewState extends State<AmbientBackgroundView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 90),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (widget.staticTime == null && !reduce) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effect = widget.background.resolve(widget.now ?? DateTime.now());
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            size: Size.infinite,
            painter: _AmbientPainter(
              effect,
              widget.staticTime ?? _controller.value,
            ),
          ),
        ),
      ),
    );
  }
}

class _Particle {
  const _Particle(this.x, this.y, this.size, this.speed, this.phase, this.alpha);
  final double x, y, size, speed, phase, alpha;
}

List<_Particle> _particles(int count, int seed) {
  final random = math.Random(seed);
  return [
    for (var i = 0; i < count; i++)
      _Particle(
        random.nextDouble(),
        random.nextDouble(),
        0.6 + random.nextDouble(),
        0.5 + random.nextDouble(),
        random.nextDouble() * math.pi * 2,
        0.35 + random.nextDouble() * 0.65,
      ),
  ];
}

class _AmbientPainter extends CustomPainter {
  _AmbientPainter(this.effect, this.t);

  final AmbientBackground effect;

  /// Animation phase 0..1 over 90 seconds.
  final double t;

  static final _snow = _particles(80, 12);
  static final _petals = _particles(42, 4);
  static final _rain = _particles(90, 7);
  static final _leaves = _particles(38, 10);
  static final _stars = _particles(130, 21);

  (List<Color>, Color) get _palette => switch (effect) {
        AmbientBackground.snow => (
            const [Color(0xff060d1a), Color(0xff0d1d33), Color(0xff05080f)],
            const Color(0xffbcd6f5),
          ),
        AmbientBackground.petals => (
            const [Color(0xff140b1c), Color(0xff241430), Color(0xff0b0712)],
            const Color(0xfff2b8c6),
          ),
        AmbientBackground.rain => (
            const [Color(0xff08121c), Color(0xff12242f), Color(0xff050a10)],
            const Color(0xff9fc3d8),
          ),
        AmbientBackground.leaves => (
            const [Color(0xff160d07), Color(0xff2a1a0e), Color(0xff0d0704)],
            const Color(0xffe0a458),
          ),
        AmbientBackground.pixel => (
            const [Color(0xff050505), Color(0xff0a0a0a), Color(0xff030303)],
            const Color(0xffe8a33d),
          ),
        AmbientBackground.aurora => (
            const [Color(0xff06101f), Color(0xff0d2138), Color(0xff050a14)],
            const Color(0xff7fd8c9),
          ),
        _ => (
            const [Color(0xff04081a), Color(0xff0a1430), Color(0xff03050d)],
            const Color(0xffcdd9f2),
          ),
      };

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final (gradient, glow) = _palette;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: gradient,
          stops: const [0, 0.55, 1],
        ).createShader(Offset.zero & size),
    );
    // One soft glow, upper right — moonlight without drawing a moon.
    final glowCenter = Offset(size.width * 0.82, size.height * 0.16);
    final glowRadius = size.longestSide * 0.55;
    canvas.drawCircle(
      glowCenter,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [glow.withValues(alpha: 0.16), glow.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: glowCenter, radius: glowRadius)),
    );

    switch (effect) {
      case AmbientBackground.snow:
        _falling(canvas, size, _snow, fall: 0.55, sway: 14,
            draw: (c, p, pos) {
          c.drawCircle(pos, 0.7 + p.size * 1.3,
              Paint()..color = Colors.white.withValues(alpha: 0.18 + p.alpha * 0.42));
        });
        // Faint snow ground so the bottom edge feels settled, not cut.
        final ground = Path()
          ..moveTo(0, size.height)
          ..quadraticBezierTo(size.width * 0.3, size.height * 0.94,
              size.width * 0.55, size.height * 0.965)
          ..quadraticBezierTo(size.width * 0.8, size.height * 0.985,
              size.width, size.height * 0.95)
          ..lineTo(size.width, size.height)
          ..close();
        canvas.drawPath(
            ground, Paint()..color = Colors.white.withValues(alpha: 0.05));
      case AmbientBackground.petals:
        _falling(canvas, size, _petals, fall: 0.4, sway: 34,
            draw: (c, p, pos) => _petal(c, p, pos, const Color(0xfff4c3d0)));
      case AmbientBackground.leaves:
        _falling(canvas, size, _leaves, fall: 0.45, sway: 28,
            draw: (c, p, pos) => _petal(
                c,
                p,
                pos,
                Color.lerp(const Color(0xffd98a3d), const Color(0xffa84e2a),
                    (p.phase / (math.pi * 2)) % 1)!));
      case AmbientBackground.rain:
        final paint = Paint()
          ..strokeWidth = 1.1
          ..strokeCap = StrokeCap.round;
        for (final p in _rain) {
          final y = ((p.y + t * p.speed * 2.6) % 1.1) * size.height;
          final x = p.x * size.width + y * 0.06;
          final len = 14 + p.size * 22;
          paint.color = const Color(0xffb8d4e6)
              .withValues(alpha: 0.10 + p.alpha * 0.22);
          canvas.drawLine(Offset(x, y), Offset(x - len * 0.06, y + len), paint);
        }
      case AmbientBackground.stars:
        for (final p in _stars) {
          final twinkle =
              0.5 + 0.5 * math.sin(t * math.pi * 2 * 3 + p.phase);
          canvas.drawCircle(
            Offset(p.x * size.width, p.y * size.height * 0.92),
            0.6 + p.size * 1.1,
            Paint()
              ..color = Colors.white
                  .withValues(alpha: (0.15 + p.alpha * 0.6) * twinkle),
          );
        }
      case AmbientBackground.pixel:
        _pixel(canvas, size);
      case AmbientBackground.aurora:
        _aurora(canvas, size);
      case AmbientBackground.season:
        break; // resolved before painting
    }
  }

  /// Dot-matrix wall: a quiet 18px grid (Nothing-style structure, not
  /// their artwork) with a few amber pixels breathing. One accent only.
  void _pixel(Canvas canvas, Size size) {
    const step = 18.0;
    final dot = Paint();
    for (var y = step; y < size.height; y += step) {
      for (var x = step; x < size.width; x += step) {
        final seed = ((x * 31 + y * 17) % 97) / 97;
        final twinkle = 0.5 + 0.5 * math.sin(t * math.pi * 2 + seed * 6.28);
        if (seed > 0.965) {
          dot.color = const Color(0xffe8a33d)
              .withValues(alpha: 0.25 + twinkle * 0.55);
          canvas.drawRect(
              Rect.fromCenter(center: Offset(x, y), width: 4, height: 4), dot);
        } else {
          dot.color = Colors.white.withValues(alpha: 0.045 + seed * 0.05);
          canvas.drawCircle(Offset(x, y), 1.1, dot);
        }
      }
    }
    // Pixel horizon: stepped blocks along the bottom, very faint.
    final block = Paint()..color = Colors.white.withValues(alpha: 0.04);
    for (var i = 0; i < 24; i++) {
      final h = 6.0 + ((i * 37) % 5) * 7;
      canvas.drawRect(
          Rect.fromLTWH(size.width * i / 24, size.height - h,
              size.width / 24 - 2, h),
          block);
    }
  }

  /// Slow aurora bands: two blurred ribbons drifting sideways.
  void _aurora(Canvas canvas, Size size) {
    for (var band = 0; band < 2; band++) {
      final path = Path();
      final baseY = size.height * (0.22 + band * 0.16);
      final amp = size.height * 0.07;
      final phase = t * math.pi * 2 + band * 1.7;
      path.moveTo(0, baseY + math.sin(phase) * amp);
      for (var x = 0.0; x <= size.width; x += 24) {
        path.lineTo(
            x,
            baseY +
                math.sin(phase + x / size.width * 4.2) * amp +
                math.sin(phase * 0.6 + x / size.width * 9) * amp * 0.3);
      }
      path.lineTo(size.width, size.height * 0.62);
      path.lineTo(0, size.height * 0.62);
      path.close();
      final color = band == 0
          ? const Color(0xff5fd3b3)
          : const Color(0xff8da9e6);
      canvas.drawPath(
          path,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color.withValues(alpha: 0.16),
                color.withValues(alpha: 0)
              ],
            ).createShader(Offset.zero & size)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 28));
    }
  }

  void _falling(
    Canvas canvas,
    Size size,
    List<_Particle> particles, {
    required double fall,
    required double sway,
    required void Function(Canvas, _Particle, Offset) draw,
  }) {
    for (final p in particles) {
      final y = ((p.y + t * p.speed * fall) % 1.08 - 0.04) * size.height;
      final x = p.x * size.width +
          math.sin(t * math.pi * 2 * 2 + p.phase) * sway * p.size;
      draw(canvas, p, Offset(x, y));
    }
  }

  void _petal(Canvas canvas, _Particle p, Offset pos, Color color) {
    final angle = p.phase + t * math.pi * 2 * p.speed;
    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(angle);
    final w = 4 + p.size * 6;
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: w, height: w * 0.62),
      Paint()..color = color.withValues(alpha: 0.28 + p.alpha * 0.45),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AmbientPainter old) =>
      old.effect != effect || old.t != t;
}
