import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/listening_history.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/wrapped_schedule_service.dart';
import 'package:nali/services/audio_twins_service.dart';

/// Nali Wrapped / Rap anual — auto-avance, motion, datos reales.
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
  Timer? _auto;
  int _index = 0;
  static const _pageCount = 8;

  int totalPlays = 0;
  double hoursListened = 0;
  List<MapEntry<String, int>> topArtists = [];
  List<MapEntry<String, int>> topTracks = [];
  MapEntry<String, int>? topWeekArtist;
  int? estimatedAge;
  String displayName = 'Nali';
  List<AudioTwin> twins = [];

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    year = widget.year ?? WrappedScheduleService.instance.seasonYear;
    _pages = PageController();
    _pulse = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1800))
      ..repeat(reverse: true);
    _pageIn = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 820))
      ..forward();
    _load();
    _scheduleAuto();
  }

  void _scheduleAuto() {
    _auto?.cancel();
    _auto = Timer.periodic(const Duration(milliseconds: 3800), (_) {
      if (!mounted) return;
      if (_index >= _pageCount - 1) {
        _auto?.cancel();
        return;
      }
      _pages.nextPage(
        duration: const Duration(milliseconds: 680),
        curve: const Cubic(0.22, 1, 0.36, 1),
      );
    });
  }

  @override
  void dispose() {
    _auto?.cancel();
    _pages.dispose();
    _pulse.dispose();
    _pageIn.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await ListeningHistory.instance.load();
    final all = await ListeningHistory.instance.recent(limit: 800);
    final inYear = all.where((e) {
      final raw = e['played_at']?.toString();
      if (raw == null) return true;
      final d = DateTime.tryParse(raw);
      return d == null || d.year == year;
    }).toList();

    // Sin datos reales: no mostrar "Wrapped vacío" al recién instalar.
    if (inYear.length < WrappedScheduleService.minHistoryTracks) {
      await WrappedScheduleService.instance.markSeenThisYear();
      if (mounted) {
        if (widget.fromForceLaunch) {
          Navigator.of(context).maybePop();
        }
      }
      return;
    }

    final artistMap = <String, int>{};
    final trackMap = <String, int>{};
    final weekArtist = <String, int>{};
    final now = DateTime.now();
    final weekAgo = now.subtract(const Duration(days: 7));
    var seconds = 0;

    for (final s in inYear) {
      final a = (s['artist'] ?? 'Unknown').toString();
      final title = (s['title'] ?? 'Unknown').toString();
      artistMap[a] = (artistMap[a] ?? 0) + 1;
      trackMap['$title · $a'] = (trackMap['$title · $a'] ?? 0) + 1;
      final played = DateTime.tryParse(s['played_at']?.toString() ?? '');
      if (played != null && played.isAfter(weekAgo)) {
        weekArtist[a] = (weekArtist[a] ?? 0) + 1;
      }
      final dur = s['duration_seconds'] ?? s['duration'];
      if (dur is num && dur > 0) {
        seconds += dur > 1000 ? (dur / 1000).round() : dur.round();
      } else {
        seconds += 210;
      }
    }

    final artists = artistMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final tracks = trackMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final week = weekArtist.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    var name = 'Nali';
    try {
      final email = SupabaseService.currentUser?.email;
      if (email != null) name = email.split('@').first;
    } catch (_) {}

    // Heurística ligera de edad según artistas top (no es médica).
    final age = _guessAge(artists.map((e) => e.key).take(5).toList());

    if (!mounted) return;
    setState(() {
      totalPlays = inYear.length;
      hoursListened = seconds / 3600.0;
      topArtists = artists.take(5).toList();
      topTracks = tracks.take(5).toList();
      topWeekArtist = week.isEmpty ? null : week.first;
      estimatedAge = age;
      displayName = name;
    });
    try {
      await AudioTwinsService.instance.publishMyTaste();
      final found = await AudioTwinsService.instance.findTwins(limit: 8);
      if (mounted) setState(() => twins = found);
    } catch (e) {
      debugPrint('twins: $e');
    }
    await WrappedScheduleService.instance.markSeenThisYear();
  }

  /// Estimación lúdica a partir de nombres de artistas (primer Wrapped).
  int _guessAge(List<String> artists) {
    if (artists.isEmpty) return 22;
    final joined = artists.join(' ').toLowerCase();
    var score = 22.0;
    if (joined.contains('swift') ||
        joined.contains('sabrina') ||
        joined.contains('olivia')) score -= 3;
    if (joined.contains('queen') ||
        joined.contains('beatles') ||
        joined.contains('pink floyd')) score += 18;
    if (joined.contains('bad bunny') ||
        joined.contains('peso pluma') ||
        joined.contains('feid')) score -= 1;
    if (joined.contains('mon laferte') || joined.contains('rosalía')) score += 2;
    if (joined.contains('drake') || joined.contains('weeknd')) score += 1;
    return score.round().clamp(15, 55);
  }

  void _onPage(int i) {
    setState(() => _index = i);
    _pageIn
      ..value = 0
      ..forward();
    HapticFeedback.selectionClick();
    _scheduleAuto();
  }

  @override
  Widget build(BuildContext context) {
    String top(List<MapEntry<String, int>> l) => l.isEmpty ? '—' : l.first.key;
    final pages = <Widget>[
      _slide(const [Color(0xfffc3c44), Color(0xff2a0a3d)], 'Tu $year', [_big('Wrapped'), _note('$displayName, esto sonó contigo.')]),
      _slide(const [Color(0xff1db954), Color(0xff06251a)], 'Reproducciones', [_count(totalPlays.toDouble()), _note('canciones este año')]),
      _slide(const [Color(0xffff8a00), Color(0xff3b1200)], 'Tiempo escuchando', [_count(hoursListened), _note('horas de música')]),
      _slide(const [Color(0xff6b3fd4), Color(0xff120a2e)], 'Tus artistas', _ranking(topArtists)),
      _slide(const [Color(0xff0a84ff), Color(0xff05142e)], 'Tus canciones', _ranking(topTracks)),
      _slide(const [Color(0xffe0246a), Color(0xff2b0615)], 'Tu gemelo musical', [
        _big(twins.isEmpty ? 'Aún no hay' : twins.first.nickname),
        _note(twins.isEmpty ? 'Cuando alguien coincida contigo aparecerá aquí.' : '@${twins.first.username}'),
      ]),
      _slide(const [Color(0xff00a3a3), Color(0xff032222)], 'Tu semana', [_big(topWeekArtist?.key ?? '—'), _note('lo que más sonó estos 7 días')]),
      _slide(const [Color(0xff24243a), Color(0xff09090d)], 'Compártelo', [
        RepaintBoundary(
          key: _card,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(28), gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xfffc3c44), Color(0xff4b21a8)])),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('nali wrapped $year', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              const SizedBox(height: 18),
              _note('Artista'), _big(top(topArtists)),
              _note('Canción'), _big(top(topTracks)),
              _note('$totalPlays reproducciones · ${hoursListened.round()} h'),
            ]),
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(onPressed: () => _share(false), icon: const Icon(Icons.ios_share), label: const Text('Enviar a un amigo')),
        const SizedBox(height: 8),
        OutlinedButton.icon(onPressed: () => _share(true), icon: const Icon(Icons.auto_awesome), label: const Text('Publicar en mi historia')),
      ]),
    ];
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        PageView(controller: _pages, onPageChanged: _onPage, children: pages),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
            child: Row(children: [
              for (var i = 0; i < _pageCount; i++)
                Expanded(child: AnimatedContainer(duration: const Duration(milliseconds: 300), height: 3, margin: const EdgeInsets.symmetric(horizontal: 2), color: i <= _index ? Colors.white : Colors.white24)),
              IconButton(onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.close, color: Colors.white)),
            ]),
          ),
        ),
      ]),
    );
  }

  final _card = GlobalKey();

  Future<void> _share(bool story) async {
    _auto?.cancel();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final boundary = _card.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      if (!story) {
        await SharePlus.instance.share(ShareParams(files: [XFile.fromData(bytes, mimeType: 'image/png', name: 'nali_wrapped.png')], fileNameOverrides: ['nali_wrapped.png']));
        return;
      }
      final db = SupabaseService.kokoro;
      final uid = db.auth.currentUser!.id;
      final path = 'story/$uid/wrapped_${DateTime.now().microsecondsSinceEpoch}.png';
      await db.storage.from('social-media').uploadBinary(path, bytes, fileOptions: const FileOptions(contentType: 'image/png'));
      await db.from('stories').insert({
        'user_id': uid, 'media_url': path, 'media_type': 'image', 'caption': 'Mi Wrapped $year',
        'background': '', 'audience': 'friends',
        'expires_at': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
      });
      messenger.showSnackBar(const SnackBar(content: Text('Publicado en tu historia')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('No se pudo compartir: $e')));
    }
  }

  Widget _slide(List<Color> colors, String title, List<Widget> children) => AnimatedBuilder(
        animation: _pageIn,
        builder: (_, __) {
          final v = Curves.easeOutCubic.transform(_pageIn.value);
          return Container(
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors)),
            child: Stack(children: [
              Positioned(right: -90 + 40 * v, top: 80, child: Transform.rotate(angle: v * 1.2, child: Container(width: 220, height: 220, decoration: BoxDecoration(borderRadius: BorderRadius.circular(60), border: Border.all(color: Colors.white12, width: 28))))),
              SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(28, 56, 28, 28),
                    child: Opacity(
                      opacity: v,
                      child: Transform.translate(
                        offset: Offset(0, 60 * (1 - v)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(title.toUpperCase(), style: const TextStyle(color: Colors.white70, letterSpacing: 2, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 16),
                          ...children,
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          );
        },
      );

  Widget _big(String s) => Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(s, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 38, height: 1.05, fontWeight: FontWeight.w900, letterSpacing: -1.5)));

  Widget _note(String s) => Text(s, style: const TextStyle(color: Colors.white70, fontSize: 15));

  Widget _count(double to) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: to),
        duration: const Duration(milliseconds: 1600),
        curve: Curves.easeOutExpo,
        builder: (_, v, __) => Text('${v.round()}', style: const TextStyle(color: Colors.white, fontSize: 96, fontWeight: FontWeight.w900, letterSpacing: -5)),
      );

  List<Widget> _ranking(List<MapEntry<String, int>> l) => [
        for (final (i, e) in l.take(5).indexed)
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: Duration(milliseconds: 500 + i * 220),
            curve: Curves.easeOutBack,
            builder: (_, v, child) => Transform.translate(offset: Offset(80 * (1 - v), 0), child: child),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(children: [
                SizedBox(width: 44, child: Text('${i + 1}', style: const TextStyle(color: Colors.white54, fontSize: 30, fontWeight: FontWeight.w900))),
                Expanded(child: Text(e.key, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700))),
              ]),
            ),
          ),
      ];

  Widget _intro() {
    return _shell(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedBuilder(
            animation: _pulse,
            builder: (_, __) {
              final s = 0.97 + 0.03 * _pulse.value;
              final o = 2.0 + 2.0 * _pulse.value;
              Widget layer(Color c, Offset off) => Transform.translate(
                    offset: off,
                    child: Text(
                      'NALI\nWRAPPED',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c,
                        fontSize: 44,
                        height: 0.92,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.5,
                      ),
                    ),
                  );
              return Transform.scale(
                scale: s,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    layer(const Color(0x55ff2d55), Offset(-o, o)),
                    layer(const Color(0x55fc3c44), Offset(o, -o * 0.5)),
                    layer(Colors.white, Offset.zero),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 14),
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
            style: TextStyle(color: Colors.white.withOpacity(0.72), fontSize: 18),
          ),
          const SizedBox(height: 10),
          Text(
            t(
              'Tu año en música, solo con lo que realmente escuchaste.',
              'Your year in music — only what you actually played.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withOpacity(0.42), fontSize: 14),
          ),
        ],
      ),
    );
  }

  Widget _plays() {
    return _shell(
      title: t('Reproducciones', 'Plays'),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _countUp(totalPlays.toDouble(), (v) => '${v.round()}', big: true),
          const SizedBox(height: 10),
          Text(
            t('canciones en Nali este año', 'tracks on Nali this year'),
            style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 15),
          ),
        ],
      ),
    );
  }

  Widget _hours() {
    return _shell(
      title: t('Tiempo escuchado', 'Time listened'),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _countUp(
            hoursListened,
            (v) => v >= 10 ? v.toStringAsFixed(0) : v.toStringAsFixed(1),
            big: true,
          ),
          const SizedBox(height: 10),
          Text(
            t('horas de música', 'hours of music'),
            style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 16),
          ),
        ],
      ),
    );
  }

  Widget _week() {
    final a = topWeekArtist;
    return _shell(
      title: t('Esta semana', 'This week'),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('Artista que más escuchaste', 'Artist you played most'),
            style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 14),
          ),
          const SizedBox(height: 12),
          Text(
            a?.key ?? t('Aún sin datos de la semana', 'No weekly data yet'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 32,
              fontWeight: FontWeight.w800,
              height: 1.15,
            ),
          ),
          if (a != null) ...[
            const SizedBox(height: 8),
            Text(
              t('${a.value} reproducciones', '${a.value} plays'),
              style: TextStyle(color: Colors.white.withOpacity(0.5)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _artists() {
    return _shell(
      title: t('Top artistas', 'Top artists'),
      child: topArtists.isEmpty
          ? Text(t('Sin datos suficientes', 'Not enough data'),
              style: TextStyle(color: Colors.white.withOpacity(0.5)))
          : Column(
              children: [
                for (var i = 0; i < topArtists.length; i++)
                  _rank(i + 1, topArtists[i].key, '${topArtists[i].value}'),
              ],
            ),
    );
  }

  Widget _tracks() {
    return _shell(
      title: t('Top canciones', 'Top tracks'),
      child: topTracks.isEmpty
          ? Text(t('Sigue escuchando', 'Keep listening'),
              style: TextStyle(color: Colors.white.withOpacity(0.5)))
          : Column(
              children: [
                for (var i = 0; i < topTracks.length; i++)
                  _rank(i + 1, topTracks[i].key, '${topTracks[i].value}'),
              ],
            ),
    );
  }

  Widget _age() {
    return _shell(
      title: t('Edad musical', 'Music age'),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            t(
              'Según lo que más escuchaste desde que usas Nali…',
              'Based on what you’ve played since joining Nali…',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 14),
          ),
          const SizedBox(height: 20),
          Text(
            estimatedAge == null ? '—' : '$estimatedAge',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 72,
              fontWeight: FontWeight.w900,
              letterSpacing: -2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            t('años (estimación lúdica)', 'years (playful estimate)'),
            style: TextStyle(color: Colors.white.withOpacity(0.45)),
          ),
        ],
      ),
    );
  }

  Widget _affinity() {
    final show = SettingsService.instance.wrappedShareAffinity;
    return _shell(
      title: t('Audio twins', 'Audio twins'),
      child: ListView(
        children: [
          Text(
            show
                ? t(
                    'Personas que escuchan canciones y artistas parecidos a ti.',
                    'People who play songs and artists like you.',
                  )
                : t(
                    'Ocultaste tu nombre en afinidades. Actívalo en Ajustes → Privacidad.',
                    'You hid your name from affinities. Enable it in Settings → Privacy.',
                  ),
            style: TextStyle(
                color: Colors.white.withOpacity(0.55), fontSize: 14, height: 1.4),
          ),
          const SizedBox(height: 16),
          if (twins.isEmpty)
            Text(
              t(
                'Aún no hay twins públicos con overlap. Sigue escuchando y comparte afinidad.',
                'No public twins with overlap yet. Keep listening and share affinity.',
              ),
              style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 13),
            )
          else
            ...twins.map((tw) {
              final sub = <String>[];
              if (tw.sharedArtists.isNotEmpty) {
                sub.add(tw.sharedArtists.take(2).join(', '));
              }
              if (tw.region != null &&
                  tw.region!.isNotEmpty &&
                  SettingsService.instance.wrappedShareLocation) {
                sub.add(tw.region!);
              }
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: const Color(0xfffc3c44).withOpacity(0.2),
                  backgroundImage: tw.avatarUrl != null && tw.avatarUrl!.startsWith('http')
                      ? NetworkImage(tw.avatarUrl!)
                      : null,
                  child: tw.avatarUrl == null
                      ? Text(
                          tw.displayName.isNotEmpty
                              ? tw.displayName[0].toUpperCase()
                              : '?',
                          style: const TextStyle(color: Colors.white))
                      : null,
                ),
                title: Text(tw.displayName,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  sub.isEmpty
                      ? t('${(tw.score * 100).round()}% en común',
                          '${(tw.score * 100).round()}% match')
                      : sub.join(' · '),
                  style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
                ),
                trailing: Text(
                  '${(tw.score * 100).round()}%',
                  style: const TextStyle(
                      color: Color(0xfffc3c44), fontWeight: FontWeight.w700),
                ),
              );
            }),
          const SizedBox(height: 24),
          Center(
            child: FilledButton(
              onPressed: () => Navigator.maybePop(context),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xfffc3c44),
                padding:
                    const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
              ),
              child: Text(t('Cerrar', 'Close'),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _countUp(double end, String Function(double) fmt, {bool big = false}) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: end),
      duration: const Duration(milliseconds: 1100),
      curve: const Cubic(0.22, 1, 0.36, 1),
      builder: (_, v, __) => Text(
        fmt(v),
        style: TextStyle(
          color: Colors.white,
          fontSize: big ? 72 : 40,
          fontWeight: FontWeight.w900,
          letterSpacing: -2,
        ),
      ),
    );
  }

  Widget _rank(int rank, String label, String value) {
    final delay = (rank - 1) * 0.08;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 500 + rank * 90),
      curve: Interval(delay.clamp(0.0, 0.6), 1.0, curve: const Cubic(0.22, 1, 0.36, 1)),
      builder: (_, v, child) => Opacity(
        opacity: v.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 18 * (1 - v)),
          child: child,
        ),
      ),
      child: Padding(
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
            Text(value,
                style: TextStyle(
                    color: Colors.white.withOpacity(0.45), fontSize: 13)),
          ],
        ),
      ),
    );
  }

  Widget _shell({String? title, required Widget child}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 56, 28, 64),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
          if (title != null) const SizedBox(height: 28),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _WrappedBackdrop extends CustomPainter {
  _WrappedBackdrop({required this.t, required this.page});
  final double t;
  final int page;

  @override
  void paint(Canvas canvas, Size size) {
    final palette = [
      const Color(0x28fc3c44),
      const Color(0x227c5cff),
      const Color(0x2230a89a),
      const Color(0x22c4a35a),
    ];
    final a = palette[page % palette.length];
    final b = palette[(page + 1) % palette.length];
    canvas.drawCircle(
      Offset(size.width * (0.25 + 0.08 * math.sin(t * math.pi)),
          size.height * 0.32),
      size.width * 0.42,
      Paint()..color = a,
    );
    canvas.drawCircle(
      Offset(size.width * 0.78, size.height * (0.68 + 0.04 * math.cos(t * math.pi))),
      size.width * 0.36,
      Paint()..color = b,
    );
  }

  @override
  bool shouldRepaint(covariant _WrappedBackdrop old) =>
      old.t != t || old.page != page;
}
