import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/listening_history.dart';
import 'package:nali/services/onboarding_service.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/wrapped_schedule_service.dart';

/// Pokke Wrapped / Rap anual — datos reales + motion por página.
class WrappedScreen extends StatefulWidget {
  final int? year;
  final bool fromForceLaunch;
  const WrappedScreen({super.key, this.year, this.fromForceLaunch = false});

  @override
  State<WrappedScreen> createState() => _WrappedScreenState();
}

class _WrappedScreenState extends State<WrappedScreen>
    with TickerProviderStateMixin {
  late final int year;
  late final PageController _pages;
  late final AnimationController _pulse;
  late final AnimationController _pageIn;
  int _index = 0;

  int totalPlays = 0;
  double hoursListened = 0;
  List<MapEntry<String, int>> topArtists = [];
  List<MapEntry<String, int>> topTracks = [];
  List<Map<String, dynamic>> recentSample = [];
  String displayName = 'Pokke';

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    year = widget.year ?? WrappedScheduleService.instance.seasonYear;
    _pages = PageController();
    _pulse = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600))
      ..repeat(reverse: true);
    _pageIn = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 700))
      ..forward();
    _load();
  }

  @override
  void dispose() {
    _pages.dispose();
    _pulse.dispose();
    _pageIn.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await ListeningHistory.instance.load();
    await OnboardingService.instance.load();
    final all = await ListeningHistory.instance.recent(limit: 800);
    final inYear = all.where((e) {
      final raw = e['played_at']?.toString();
      if (raw == null) return true;
      final d = DateTime.tryParse(raw);
      return d == null || d.year == year;
    }).toList();

    final artistMap = <String, int>{};
    final trackMap = <String, int>{};
    var seconds = 0;
    for (final s in inYear) {
      final a = (s['artist'] ?? 'Unknown').toString();
      final title = (s['title'] ?? 'Unknown').toString();
      artistMap[a] = (artistMap[a] ?? 0) + 1;
      trackMap['$title · $a'] = (trackMap['$title · $a'] ?? 0) + 1;
      final dur = s['duration_seconds'] ?? s['duration'];
      if (dur is num && dur > 0) {
        seconds += dur > 1000 ? (dur / 1000).round() : dur.round();
      } else {
        seconds += 210; // ~3:30 fallback per play
      }
    }
    final artists = artistMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final tracks = trackMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final nick = OnboardingService.instance.nickname;
    final user = OnboardingService.instance.username;
    var name = nick.isNotEmpty ? nick : (user.isNotEmpty ? user : 'Pokke');
    try {
      final email = SupabaseService.currentUser?.email;
      if (email != null && name == 'Pokke') name = email.split('@').first;
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      totalPlays = inYear.length;
      hoursListened = seconds / 3600.0;
      topArtists = artists.take(5).toList();
      topTracks = tracks.take(5).toList();
      recentSample = inYear.take(8).toList();
      displayName = name;
    });
    await WrappedScheduleService.instance.markSeenThisYear();
  }

  void _onPage(int i) {
    setState(() => _index = i);
    _pageIn
      ..value = 0
      ..forward();
    HapticFeedback.selectionClick();
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      _introPage(),
      _playsPage(),
      _hoursPage(),
      _artistsPage(),
      _tracksPage(),
      _affinityPage(),
      _outroPage(),
    ];

    return Scaffold(
      backgroundColor: const Color(0xff0a0a0c),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Soft animated blob backdrop (no loud gradients)
          AnimatedBuilder(
            animation: _pulse,
            builder: (_, __) {
              return CustomPaint(
                painter: _BlobPainter(t: _pulse.value, page: _index),
                size: Size.infinite,
              );
            },
          ),
          SafeArea(
            child: Stack(
              children: [
                PageView.builder(
                  controller: _pages,
                  itemCount: pages.length,
                  onPageChanged: _onPage,
                  itemBuilder: (_, i) {
                    return FadeTransition(
                      opacity: CurvedAnimation(
                        parent: _pageIn,
                        curve: const Cubic(0.22, 1, 0.36, 1),
                      ),
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.04),
                          end: Offset.zero,
                        ).animate(CurvedAnimation(
                          parent: _pageIn,
                          curve: const Cubic(0.22, 1, 0.36, 1),
                        )),
                        child: pages[i],
                      ),
                    );
                  },
                ),
                Positioned(
                  top: 8,
                  left: 8,
                  child: IconButton(
                    onPressed: () => Navigator.maybePop(context),
                    icon: const Icon(Icons.close, color: Colors.white70),
                  ),
                ),
                Positioned(
                  bottom: 24,
                  left: 0,
                  right: 0,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(
                      pages.length,
                      (i) => AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == _index ? 18 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == _index
                              ? const Color(0xfffc3c44)
                              : Colors.white24,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _introPage() {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedBuilder(
            animation: _pulse,
            builder: (_, __) {
              final s = 0.96 + 0.04 * _pulse.value;
              return Transform.scale(
                scale: s,
                child: Text(
                  'POKKE\nWRAPPED',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 42,
                    height: 0.95,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2,
                    shadows: [
                      Shadow(
                        color: const Color(0xfffc3c44)
                            .withOpacity(0.35 + 0.25 * _pulse.value),
                        blurRadius: 28,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          Text(
            '$year',
            style: const TextStyle(
              color: Color(0xfffc3c44),
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 28),
          Text(
            t('Hola, $displayName', 'Hey, $displayName'),
            style: TextStyle(
              color: Colors.white.withOpacity(0.7),
              fontSize: 18,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            t(
              'Tu año en música, con lo que realmente escuchaste.',
              'Your year in music — from what you actually played.',
            ),
            textAlign: TextAlign.center,
            style:
                TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 14),
          ),
          const SizedBox(height: 40),
          Text(
            t('Desliza →', 'Swipe →'),
            style: TextStyle(color: Colors.white.withOpacity(0.35)),
          ),
        ],
      ),
    );
  }

  Widget _playsPage() {
    return _statShell(
      title: t('Reproducciones', 'Plays'),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: totalPlays.toDouble()),
            duration: const Duration(milliseconds: 1100),
            curve: const Cubic(0.22, 1, 0.36, 1),
            builder: (_, v, __) => Text(
              '${v.round()}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 72,
                fontWeight: FontWeight.w900,
                letterSpacing: -2,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            t(
              'canciones que reproduciste este año en Pokke',
              'tracks you played this year on Pokke',
            ),
            textAlign: TextAlign.center,
            style:
                TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 15),
          ),
        ],
      ),
    );
  }

  Widget _hoursPage() {
    final h = hoursListened;
    final label = h >= 10 ? h.toStringAsFixed(0) : h.toStringAsFixed(1);
    return _statShell(
      title: t('Tiempo escuchado', 'Time listened'),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: h),
            duration: const Duration(milliseconds: 1200),
            curve: const Cubic(0.22, 1, 0.36, 1),
            builder: (_, v, __) => Text(
              v >= 10 ? v.toStringAsFixed(0) : v.toStringAsFixed(1),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 72,
                fontWeight: FontWeight.w900,
                letterSpacing: -2,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            t('horas de música', 'hours of music'),
            style:
                TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 16),
          ),
        ],
      ),
    );
  }

  Widget _artistsPage() {
    return _statShell(
      title: t('Top artistas', 'Top artists'),
      child: topArtists.isEmpty
          ? Text(
              t('Aún no hay suficientes datos este año.',
                  'Not enough data for this year yet.'),
              style: TextStyle(color: Colors.white.withOpacity(0.5)),
            )
          : Column(
              children: [
                for (var i = 0; i < topArtists.length; i++)
                  _rankRow(i + 1, topArtists[i].key, '${topArtists[i].value}'),
              ],
            ),
    );
  }

  Widget _tracksPage() {
    return _statShell(
      title: t('Top canciones', 'Top tracks'),
      child: topTracks.isEmpty
          ? Text(
              t('Sigue escuchando para llenar esto.',
                  'Keep listening to fill this in.'),
              style: TextStyle(color: Colors.white.withOpacity(0.5)),
            )
          : Column(
              children: [
                for (var i = 0; i < topTracks.length; i++)
                  _rankRow(i + 1, topTracks[i].key, '${topTracks[i].value}'),
              ],
            ),
    );
  }

  Widget _affinityPage() {
    final show = SettingsService.instance.wrappedShareAffinity;
    return _statShell(
      title: t('Gustos en común', 'Shared taste'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            show
                ? t(
                    'Cuando haya más usuarios con Wrapped público, verás perfiles con gustos parecidos a los tuyos.',
                    'When more users share Wrapped publicly, you’ll see profiles with similar taste.',
                  )
                : t(
                    'Tienes desactivado mostrar tu usuario en afinidades. Actívalo en Ajustes → Privacidad.',
                    'You hid your username from affinities. Enable it in Settings → Privacy.',
                  ),
            style: TextStyle(
                color: Colors.white.withOpacity(0.55), fontSize: 14, height: 1.4),
          ),
          const SizedBox(height: 20),
          if (topArtists.isNotEmpty)
            Text(
              t(
                'Tus anclas: ${topArtists.take(3).map((e) => e.key).join(', ')}',
                'Your anchors: ${topArtists.take(3).map((e) => e.key).join(', ')}',
              ),
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w600),
            ),
        ],
      ),
    );
  }

  Widget _outroPage() {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text('🎧', style: TextStyle(fontSize: 48)),
          const SizedBox(height: 16),
          Text(
            t('Gracias por un año con Pokke', 'Thanks for a year with Pokke'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            t(
              'El próximo Wrapped llega el 1 de diciembre — con animaciones nuevas cada año.',
              'Next Wrapped drops December 1 — with new motion every year.',
            ),
            textAlign: TextAlign.center,
            style:
                TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 14),
          ),
          const SizedBox(height: 32),
          FilledButton(
            onPressed: () => Navigator.maybePop(context),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xfffc3c44),
              padding:
                  const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            child: Text(t('Listo', 'Done'),
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _rankRow(int rank, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(
              '$rank',
              style: TextStyle(
                color: rank == 1
                    ? const Color(0xfffc3c44)
                    : Colors.white.withOpacity(0.4),
                fontWeight: FontWeight.w800,
                fontSize: 18,
              ),
            ),
          ),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 15),
            ),
          ),
          Text(
            value,
            style:
                TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _statShell({required String title, required Widget child}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 56, 28, 64),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 28),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _BlobPainter extends CustomPainter {
  _BlobPainter({required this.t, required this.page});
  final double t;
  final int page;

  @override
  void paint(Canvas canvas, Size size) {
    final colors = [
      const Color(0x22fc3c44),
      const Color(0x227c5cff),
      const Color(0x223dd6c6),
      const Color(0x22ffb020),
    ];
    final c = colors[page % colors.length];
    final paint = Paint()..color = c;
    final cx = size.width * (0.3 + 0.1 * math.sin(t * math.pi));
    final cy = size.height * (0.35 + 0.05 * math.cos(t * math.pi));
    canvas.drawCircle(Offset(cx, cy), size.width * 0.45, paint);
    canvas.drawCircle(
      Offset(size.width * 0.75, size.height * 0.7),
      size.width * 0.35,
      Paint()..color = colors[(page + 1) % colors.length],
    );
  }

  @override
  bool shouldRepaint(covariant _BlobPainter old) =>
      old.t != t || old.page != page;
}
