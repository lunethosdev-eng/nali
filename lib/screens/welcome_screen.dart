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
    Widget enter(double delay, Widget child) => TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 1400),
          curve: Interval(delay, 1, curve: Curves.easeOutCubic),
          child: child,
          builder: (_, v, c) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 40 * (1 - v)), child: c)),
        );
    final size = MediaQuery.sizeOf(context);
    return Scaffold(
      backgroundColor: const Color(0xff08080b),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 20),
          child: Column(children: [
            Expanded(
              child: enter(0, Center(
                child: FittedBox(
                  child: SizedBox(
                    width: 330,
                    height: 330,
                    child: Stack(alignment: Alignment.center, children: [
                      for (final (n, angle, dx) in const [(0, -.22, -80.0), (1, .22, 80.0), (2, 0.0, 0.0)])
                        Transform.translate(
                          offset: Offset(dx, n == 2 ? 0 : 20),
                          child: Transform.rotate(
                            angle: angle,
                            child: Container(
                              width: n == 2 ? 200 : 160,
                              height: n == 2 ? 200 : 160,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(28),
                                gradient: const LinearGradient(colors: [Color(0xfffc3c44), Color(0xff6b3fd4)]),
                                image: _covers.length > n ? DecorationImage(image: NetworkImage(_covers[n]), fit: BoxFit.cover) : null,
                                boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 30, offset: Offset(0, 18))],
                              ),
                            ),
                          ),
                        ),
                    ]),
                  ),
                ),
              )),
            ),
            enter(.2, Text('nali', style: TextStyle(color: Colors.white, fontSize: size.width < 360 ? 48 : 60, fontWeight: FontWeight.w800, letterSpacing: -2))),
            enter(.35, const Text('Tu música. Tus amigos.\nA tu manera.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60, fontSize: 18, height: 1.4))),
            const SizedBox(height: 32),
            enter(.5, SizedBox(
              width: double.infinity,
              height: 56,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, shape: const StadiumBorder()),
                onPressed: _finish,
                child: const Text('Continuar', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
            )),
          ]),
        ),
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
