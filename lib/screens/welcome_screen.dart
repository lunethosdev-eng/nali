import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/settings_service.dart';

/// Motion-graphics style welcome: real covers float while copy animates in.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen>
    with TickerProviderStateMixin {
  late final AnimationController _master;
  late final AnimationController _float;
  List<String> _covers = [];
  int _phase = 0; // 0 title, 1 subtitle, 2 feature, 3 CTA
  Timer? _phaseTimer;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _master = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200))
      ..forward();
    _float = AnimationController(
        vsync: this, duration: const Duration(seconds: 18))
      ..repeat();
    _loadCovers();
    _phaseTimer = Timer.periodic(const Duration(milliseconds: 3200), (_) {
      if (!mounted) return;
      setState(() => _phase = (_phase + 1).clamp(0, 3));
      if (_phase >= 3) _phaseTimer?.cancel();
    });
    // Safety: always enable CTA after 6s
    Future.delayed(const Duration(seconds: 12), () {
      if (mounted && _phase < 3) setState(() => _phase = 3);
    });
  }

  Future<void> _loadCovers() async {
    try {
      final songs = await SupabaseService.getSongs(limit: 24);
      final urls = songs
          .map((s) => (s['cover_url'] ?? s['animated_cover_url'] ?? '').toString())
          .where((u) => u.startsWith('http'))
          .toList();
      if (mounted) setState(() => _covers = urls);
    } catch (_) {}
  }

  Future<void> _finish() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('welcome_seen', true);
    if (!mounted) return;
    final logged = SupabaseService.isLoggedIn;
    Navigator.of(context).pushReplacementNamed(logged ? '/firstpage' : '/auth');
  }

  @override
  void dispose() {
    _phaseTimer?.cancel();
    _master.dispose();
    _float.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const scenes = [
      (Icons.play_circle_fill_rounded, 'Toda tu música', 'Varios catálogos en un solo lugar', Color(0xfffc3c44)),
      (Icons.lyrics_rounded, 'Letras que te siguen', 'Canta palabra por palabra', Color(0xff8b5cf6)),
      (Icons.forum_rounded, 'Con tus amigos', 'Chats, historias y escuchar juntos', Color(0xff0a84ff)),
      (Icons.auto_awesome_rounded, 'A tu manera', 'Temas, fondos y reproductores', Color(0xffff9f0a)),
    ];
    return Scaffold(
      backgroundColor: Colors.black,
      body: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 6.5),
        duration: const Duration(milliseconds: 6500),
        onEnd: _finish,
        builder: (_, time, __) {
          // 0–1.3 s logo, 4 escenas de 1.1 s y cierre.
          final n = time < 1.3 ? -1 : ((time - 1.3) / 1.1).floor();
          final intro = n < 0 || n >= scenes.length;
          final local = intro ? (n < 0 ? time / 1.3 : (time - 5.7) / .8) : (time - 1.3 - n * 1.1) / 1.1;
          final v = Curves.easeOutCubic.transform((local * 2.2).clamp(0.0, 1.0));
          final color = intro ? const Color(0xfffc3c44) : scenes[n].$4;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 500),
            decoration: BoxDecoration(gradient: RadialGradient(radius: 1.1, colors: [color.withValues(alpha: .35), Colors.black])),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(32),
            child: Opacity(
              opacity: v,
              child: Transform.scale(
                scale: .82 + .18 * v + .04 * local.clamp(0.0, 1.0),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (intro) Image.asset('assets/logo/nali_mark.png', width: 150) else Icon(scenes[n].$1, size: 110, color: Colors.white),
                  const SizedBox(height: 28),
                  Text(intro ? 'nali' : scenes[n].$2, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w800, letterSpacing: -1.5)),
                  const SizedBox(height: 10),
                  Text(intro ? 'Tu música. Tu gente.' : scenes[n].$3, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, fontSize: 17)),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _chip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.07),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white70),
          const SizedBox(width: 6),
          Text(label,
              style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _floatingCover(int i, Size size) {
    final t = (_float.value + i * 0.08) % 1.0;
    final rnd = math.Random(i * 17 + 3);
    final baseX = rnd.nextDouble() * size.width;
    final baseY = rnd.nextDouble() * size.height;
    final ampX = 18 + rnd.nextDouble() * 28;
    final ampY = 22 + rnd.nextDouble() * 36;
    final x = baseX + math.sin(t * math.pi * 2) * ampX;
    final y = baseY + math.cos(t * math.pi * 2 + i) * ampY;
    final scale = 0.7 + rnd.nextDouble() * 0.55;
    final s = 64.0 * scale;
    final rot = math.sin(t * math.pi * 2 + i) * 0.08;

    return Positioned(
      left: x - s / 2,
      top: y - s / 2,
      child: Transform.rotate(
        angle: rot,
        child: Opacity(
          opacity: 0.22 + rnd.nextDouble() * 0.25,
          child: Container(
            width: s,
            height: s,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.4),
                  blurRadius: 16,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.network(
                _covers[i],
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(color: Colors.white12),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlowPainter extends CustomPainter {
  final double t;
  _GlowPainter(this.t);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xfffa3545).withOpacity(0.25),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(
        center: Offset(size.width * (0.3 + 0.2 * math.sin(t * math.pi * 2)),
            size.height * 0.35),
        radius: size.width * 0.6,
      ));
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _GlowPainter old) => old.t != t;
}
