import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/lyrics_service.dart';
import 'package:nali/widgets/canvas_backdrop.dart';

/// Player full-bleed clon de la UI NALI (referencia Mon Laferte):
/// - Portada a pantalla completa
/// - Arco de ticks tipo reloj sobre la portada (progreso en rojo)
/// - Letras centradas: previa tenue / actual grande / siguiente tenue
/// - Controles verticales a la DERECHA (like, pause, next, prev)
/// - Título + artista abajo a la izquierda
/// - Header: chevron · NALI · menú
class TikTokStylePlayer extends StatefulWidget {
  final VoidCallback? onClose;
  final VoidCallback? onOpenMenu;
  final VoidCallback? onToggleLike;
  final bool liked;
  final Color accent;

  const TikTokStylePlayer({
    super.key,
    this.onClose,
    this.onOpenMenu,
    this.onToggleLike,
    this.liked = false,
    this.accent = const Color(0xfffc3c44),
  });

  @override
  State<TikTokStylePlayer> createState() => _TikTokStylePlayerState();
}

class _TikTokStylePlayerState extends State<TikTokStylePlayer> {
  String? _lyrics;
  bool _loadingLyrics = false;
  String? _lyricsSongId;

  @override
  void initState() {
    super.initState();
    _loadLyrics();
    PlayerController.instance.addListener(_onPlayer);
  }

  @override
  void dispose() {
    PlayerController.instance.removeListener(_onPlayer);
    super.dispose();
  }

  void _onPlayer() {
    if (!mounted) return;
    final pc = PlayerController.instance;
    final id = '${pc.current?['id'] ?? pc.current?['title']}';
    if (id != _lyricsSongId) _loadLyrics();
    setState(() {});
  }

  Future<void> _loadLyrics() async {
    final song = PlayerController.instance.current;
    if (song == null) return;
    final id = '${song['id'] ?? song['title']}';
    _lyricsSongId = id;
    setState(() {
      _loadingLyrics = true;
      _lyrics = null;
    });
    try {
      final text = await LyricsService.fetch(
        title: (song['title'] ?? '').toString(),
        artist: (song['artist'] ?? '').toString(),
        album: song['album']?.toString(),
        durationSeconds: (song['duration_seconds'] as num?)?.toInt(),
        videoId:
            song['video_id']?.toString() ?? song['youtube_id']?.toString(),
      );
      if (!mounted || _lyricsSongId != id) return;
      setState(() {
        _lyrics = text == null ? null : _fixMojibake(text);
        _loadingLyrics = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingLyrics = false);
    }
  }

  static String _fixMojibake(String s) {
    if (!s.contains('Ã') && !s.contains('Â')) return s;
    try {
      return s;
    } catch (_) {
      return s;
    }
  }

  @override
  Widget build(BuildContext context) {
    final pc = PlayerController.instance;
    final song = pc.current;
    final title = (song?['title'] ?? 'Unknown').toString();
    final artist = (song?['artist'] ?? '').toString();
    final cover =
        (song?['cover_url'] ?? song?['animated_cover_url'] ?? '').toString();
    final pos = pc.position;
    final durMs = pc.duration.inMilliseconds > 0
        ? pc.duration.inMilliseconds
        : 1;
    final progress = (pos.inMilliseconds / durMs).clamp(0.0, 1.0);
    final size = MediaQuery.of(context).size;
    final topPad = MediaQuery.of(context).padding.top;

    return Material(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // ── Portada / Canvas full-bleed ──────────────────────────
          Positioned.fill(
            child: CanvasBackdrop(
              song: song == null ? null : Map<String, dynamic>.from(song),
              fit: BoxFit.cover,
              fallback: cover.isNotEmpty
                  ? Image.network(
                      cover,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) =>
                          Container(color: const Color(0xFF0C0C0E)),
                    )
                  : Container(color: const Color(0xFF0C0C0E)),
            ),
          ),

          // Vignette suave (arriba + abajo) como la referencia
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x66000000),
                    Color(0x00000000),
                    Color(0x00000000),
                    Color(0x99000000),
                  ],
                  stops: [0.0, 0.22, 0.55, 1.0],
                ),
              ),
            ),
          ),

          // ── Header: ⌄  NALI  ··· ────────────────────────────────
          Positioned(
            top: topPad + 4,
            left: 4,
            right: 4,
            child: Row(
              children: [
                IconButton(
                  onPressed: widget.onClose ??
                      () {
                        HapticFeedback.lightImpact();
                        Navigator.of(context).maybePop();
                      },
                  icon: const Icon(Icons.keyboard_arrow_down_rounded,
                      color: Colors.white, size: 32),
                ),
                const Expanded(
                  child: Text(
                    'POKKE',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 3.2,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: widget.onOpenMenu,
                  icon: const Icon(Icons.more_horiz_rounded,
                      color: Colors.white, size: 28),
                ),
              ],
            ),
          ),

          // ── Arco reloj (ticks) centrado sobre la portada ─────────
          // En la ref: ticks alrededor de la zona superior del arte,
          // progreso en rojo en el tramo superior.
          Positioned(
            top: size.height * 0.10,
            left: 0,
            right: 0,
            child: Center(
              child: SizedBox(
                width: size.width * 0.78,
                height: size.width * 0.78,
                child: CustomPaint(
                  painter: _ClockArcPainter(
                    progress: progress,
                    accent: widget.accent,
                  ),
                ),
              ),
            ),
          ),

          // ── Letras centradas (prev / actual / next) ──────────────
          Positioned(
            left: 28,
            right: 72,
            top: size.height * 0.28,
            bottom: 120,
            child: _CenteredKaraoke(
              lrcText: _lyrics,
              position: pos,
              loading: _loadingLyrics,
            ),
          ),

          // ── Controles verticales DERECHA ─────────────────────────
          // Orden exacto de la ref: like → pause → next → prev
          Positioned(
            right: 10,
            bottom: size.height * 0.14,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _sideBtn(
                  icon: widget.liked
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: widget.liked ? widget.accent : Colors.white,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    widget.onToggleLike?.call();
                  },
                ),
                const SizedBox(height: 20),
                GestureDetector(
                  onTap: () {
                    HapticFeedback.mediumImpact();
                    if (pc.isPlaying) {
                      pc.pause();
                    } else {
                      pc.resume();
                    }
                  },
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withOpacity(0.16),
                      border: Border.all(
                        color: Colors.white.withOpacity(0.28),
                        width: 1,
                      ),
                    ),
                    child: Icon(
                      pc.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                _sideBtn(
                  icon: Icons.skip_next_rounded,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    pc.playNextInQueue();
                  },
                ),
                const SizedBox(height: 20),
                _sideBtn(
                  icon: Icons.skip_previous_rounded,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    pc.playPreviousInQueue();
                  },
                ),
              ],
            ),
          ),

          // ── Título + artista abajo izquierda ─────────────────────
          Positioned(
            left: 22,
            right: 80,
            bottom: 28 + MediaQuery.of(context).padding.bottom,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                    shadows: [
                      Shadow(
                        color: Colors.black54,
                        blurRadius: 8,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.72),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sideBtn({
    required IconData icon,
    Color color = Colors.white,
    VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withOpacity(0.12),
          border: Border.all(color: Colors.white.withOpacity(0.22), width: 1),
        ),
        child: Icon(icon, color: color, size: 24),
      ),
    );
  }
}

/// Arco de ticks estilo reloj (referencia NALI):
/// ticks blancos en círculo completo; tramo de progreso en rojo arriba.
class _ClockArcPainter extends CustomPainter {
  _ClockArcPainter({required this.progress, required this.accent});

  final double progress;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 6;
    const ticks = 60;

    for (var i = 0; i < ticks; i++) {
      final a = -math.pi / 2 + (i / ticks) * math.pi * 2;
      final major = i % 5 == 0;
      final filled = (i / ticks) <= progress;
      final len = major ? 11.0 : 5.5;
      final p0 = Offset(
        c.dx + math.cos(a) * (r - len),
        c.dy + math.sin(a) * (r - len),
      );
      final p1 = Offset(
        c.dx + math.cos(a) * r,
        c.dy + math.sin(a) * r,
      );
      canvas.drawLine(
        p0,
        p1,
        Paint()
          ..strokeWidth = major ? 2.0 : 1.1
          ..strokeCap = StrokeCap.round
          ..color = filled
              ? Colors.white.withOpacity(0.92)
              : Colors.white.withOpacity(0.28),
      );
    }

    if (progress > 0.001) {
      final rect = Rect.fromCircle(center: c, radius: r + 2.5);
      canvas.drawArc(
        rect,
        -math.pi / 2,
        progress * math.pi * 2,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0
          ..strokeCap = StrokeCap.round
          ..color = accent.withOpacity(0.95),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ClockArcPainter old) =>
      old.progress != progress || old.accent != accent;
}

class _CenteredKaraoke extends StatelessWidget {
  final String? lrcText;
  final Duration position;
  final bool loading;

  const _CenteredKaraoke({
    required this.lrcText,
    required this.position,
    required this.loading,
  });

  List<_Line> _parse(String raw) {
    final lines = <_Line>[];
    final re = RegExp(r'\[(\d+):(\d+)(?:\.(\d+))?\](.*)');
    for (final row in raw.split('\n')) {
      final m = re.firstMatch(row.trim());
      if (m != null) {
        final min = int.tryParse(m.group(1)!) ?? 0;
        final sec = int.tryParse(m.group(2)!) ?? 0;
        final msRaw = m.group(3) ?? '0';
        final ms = int.tryParse(msRaw.padRight(3, '0').substring(0, 3)) ?? 0;
        final text = (m.group(4) ?? '').trim();
        if (text.isNotEmpty) {
          lines.add(_Line(Duration(minutes: min, seconds: sec, milliseconds: ms), text));
        }
      }
    }
    if (lines.isEmpty) {
      final parts = raw
          .split(RegExp(r'[\n\r]+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      for (var i = 0; i < parts.length; i++) {
        lines.add(_Line(Duration(milliseconds: i * 2500), parts[i]));
      }
    }
    lines.sort((a, b) => a.t.compareTo(b.t));
    return lines;
  }

  int _active(List<_Line> lines) {
    var idx = 0;
    for (var i = 0; i < lines.length; i++) {
      if (position >= lines[i].t) idx = i;
    }
    return idx;
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Colors.white54,
          ),
        ),
      );
    }
    final raw = (lrcText ?? '').trim();
    if (raw.isEmpty) return const SizedBox.shrink();
    final lines = _parse(raw);
    if (lines.isEmpty) return const SizedBox.shrink();
    final active = _active(lines);

    // Solo 3 líneas visibles: prev / actual / next (como la captura)
    final prev = active > 0 ? lines[active - 1].text : null;
    final curr = lines[active].text;
    final next = active + 1 < lines.length ? lines[active + 1].text : null;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (prev != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              prev,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withOpacity(0.38),
                fontSize: 15,
                fontWeight: FontWeight.w500,
                height: 1.25,
              ),
            ),
          ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 280),
          switchInCurve: const Cubic(0.22, 1.0, 0.36, 1.0),
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1.0).animate(anim),
              child: child,
            ),
          ),
          child: Text(
            curr,
            key: ValueKey('lyric-$active'),
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w800,
              height: 1.22,
              letterSpacing: -0.4,
              shadows: [
                Shadow(
                  color: Colors.black54,
                  blurRadius: 14,
                  offset: Offset(0, 2),
                ),
              ],
            ),
          ),
        ),
        if (next != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              next,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withOpacity(0.40),
                fontSize: 15,
                fontWeight: FontWeight.w500,
                height: 1.25,
              ),
            ),
          ),
      ],
    );
  }
}

class _Line {
  final Duration t;
  final String text;
  _Line(this.t, this.text);
}
