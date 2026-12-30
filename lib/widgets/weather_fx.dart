import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Capa animada según el código de clima y el viento (Open-Meteo).
class WeatherFx extends StatefulWidget {
  const WeatherFx({super.key, required this.code, required this.windKmh});
  final int code;
  final double windKmh;

  @override
  State<WeatherFx> createState() => _WeatherFxState();
}

class _WeatherFxState extends State<WeatherFx> with SingleTickerProviderStateMixin {
  late final _time = AnimationController(vsync: this, duration: const Duration(seconds: 12))..repeat();

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(size: Size.infinite, painter: _Painter(_time, widget.code, widget.windKmh)),
      );
}

class _Painter extends CustomPainter {
  _Painter(this.time, this.code, this.wind) : super(repaint: time);
  final Animation<double> time;
  final int code;
  final double wind;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final rnd = math.Random(7);
    final w = size.width, h = size.height;
    final rain = (code >= 51 && code <= 67) || (code >= 80 && code <= 82) || code >= 95;
    final snow = (code >= 71 && code <= 77) || code == 85 || code == 86;
    final paint = Paint()..strokeCap = StrokeCap.round;

    if (rain) {
      paint..color = const Color(0x66a8d0ff)..strokeWidth = 1.4;
      for (var i = 0; i < 70; i++) {
        final x = rnd.nextDouble() * w;
        final y = (rnd.nextDouble() + t * (10 + rnd.nextInt(6))) % 1 * h;
        canvas.drawLine(Offset(x, y), Offset(x - 3, y + 13), paint);
      }
      // Gotas pegadas al cristal.
      for (var i = 0; i < 18; i++) {
        final c = Offset(rnd.nextDouble() * w, rnd.nextDouble() * h);
        final r = 2 + rnd.nextDouble() * 3.5;
        canvas.drawCircle(c, r, Paint()..color = const Color(0x2effffff));
        canvas.drawCircle(c.translate(-r * .35, -r * .35), r * .3, Paint()..color = const Color(0x99ffffff));
      }
    } else if (snow) {
      paint.color = const Color(0x99ffffff);
      for (var i = 0; i < 55; i++) {
        final x = rnd.nextDouble() * w + math.sin(t * math.pi * 6 + i) * 8;
        final y = (rnd.nextDouble() + t * (2 + rnd.nextInt(2))) % 1 * h;
        canvas.drawCircle(Offset(x, y), 1 + rnd.nextDouble() * 2, paint);
      }
    } else if (code == 0 || code == 1) {
      final pulse = 1 + math.sin(t * math.pi * 4) * .08;
      final center = Offset(w * .86, h * .28);
      final radius = w * .42 * pulse;
      canvas.drawCircle(center, radius, Paint()
        ..shader = const RadialGradient(colors: [Color(0x55ffc04d), Color(0x00ffc04d)])
            .createShader(Rect.fromCircle(center: center, radius: radius)));
    } else {
      paint..color = const Color(0x14ffffff)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 24);
      for (var i = 0; i < 4; i++) {
        final x = (rnd.nextDouble() + t) % 1 * (w + 160) - 80;
        canvas.drawOval(Rect.fromCenter(center: Offset(x, h * (.15 + i * .2)), width: 150, height: 55), paint);
      }
    }

    if (wind >= 12) {
      final line = Paint()
        ..color = const Color(0x40ffffff)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      final laps = (wind / 5).clamp(2, 10).round();
      for (var i = 0; i < 7; i++) {
        final x = (rnd.nextDouble() + t * laps) % 1 * (w + 120) - 60;
        final y = rnd.nextDouble() * h;
        canvas.drawPath(Path()..moveTo(x, y)..quadraticBezierTo(x + 25, y - 6, x + 55, y), line);
      }
    }
  }

  @override
  bool shouldRepaint(_Painter old) => old.code != code || old.wind != wind;
}
