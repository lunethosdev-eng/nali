import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/listening_history.dart';
import 'package:nali/services/onboarding_service.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/supabase_service.dart';

/// Pokke Wrapped anual — datos reales del historial de escucha.
class WrappedScreen extends StatefulWidget {
  final int? year;
  const WrappedScreen({super.key, this.year});

  @override
  State<WrappedScreen> createState() => _WrappedScreenState();
}

class _WrappedScreenState extends State<WrappedScreen>
    with TickerProviderStateMixin {
  late final int year;
  late final PageController _pages;
  late final AnimationController _pulse;
  int _index = 0;

  int totalPlays = 0;
  List<MapEntry<String, int>> topArtists = [];
  List<MapEntry<String, int>> topTracks = [];
  List<Map<String, dynamic>> recentSample = [];
  String displayName = 'Pokke';

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    year = widget.year ?? DateTime.now().year;
    _pages = PageController();
    _pulse = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600))
      ..repeat(reverse: true);
    _load();
  }

  @override
  void dispose() {
    _pages.dispose();
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await ListeningHistory.instance.load();
    await OnboardingService.instance.load();
    final all = await ListeningHistory.instance.recent(limit: 500);
    final inYear = all.where((e) {
      final raw = e['played_at']?.toString();
      if (raw == null) return true; // include undated
      final d = DateTime.tryParse(raw);
      return d == null || d.year == year;
    }).toList();

    final artistMap = <String, int>{};
    final trackMap = <String, int>{};
    for (final s in inYear) {
      final a = (s['artist'] ?? 'Unknown').toString();
      final title = (s['title'] ?? 'Unknown').toString();
      artistMap[a] = (artistMap[a] ?? 0) + 1;
      trackMap['$title · $a'] = (trackMap['$title · $a'] ?? 0) + 1;
    }
    final artists = artistMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final tracks = trackMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final nick = OnboardingService.instance.nickname;
    final user = OnboardingService.instance.username;
    var name = nick.isNotEmpty
        ? nick
        : (user.isNotEmpty ? user : 'Pokke');
    try {
      // optional profile from supabase if available
      final email = SupabaseService.client?.auth.currentUser?.email;
      if (email != null && name == 'Pokke') {
        name = email.split('@').first;
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      totalPlays = inYear.length;
      topArtists = artists.take(5).toList();
      topTracks = tracks.take(5).toList();
      recentSample = inYear.take(8).toList();
      displayName = name;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _introPage(),
      _playsPage(),
      _artistsPage(),
      _tracksPage(),
      _outroPage(),
    ];

    return Scaffold(
      backgroundColor: const Color(0xff0a0a0c),
      body: SafeArea(
        child: Stack(
          children: [
            PageView.builder(
              controller: _pages,
              itemCount: pages.length,
              onPageChanged: (i) {
                setState(() => _index = i);
                HapticFeedback.selectionClick();
              },
              itemBuilder: (_, i) => pages[i],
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
                        blurRadius: 24,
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
            style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 14),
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
          Text(
            '$totalPlays',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 72,
              fontWeight: FontWeight.w900,
              letterSpacing: -2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            t(
              'canciones que marcaste este año en Pokke',
              'tracks you played this year on Pokke',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 15),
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
              t(
                'Aún no hay suficientes datos este año.',
                'Not enough data for this year yet.',
              ),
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

  Widget _outroPage() {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text(
            '🎧',
            style: TextStyle(fontSize: 48),
          ),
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
              'El próximo Wrapped será distinto — nuevas animaciones cada año.',
              'Next year’s Wrapped will be different — new motion every year.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 14),
          ),
          const SizedBox(height: 32),
          FilledButton(
            onPressed: () => Navigator.maybePop(context),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xfffc3c44),
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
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
                  color: Colors.white, fontWeight: FontWeight.w600, fontSize: 15),
            ),
          ),
          Text(
            value,
            style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 13),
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
