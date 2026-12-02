import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/lyrics_service.dart';
import 'package:nali/widgets/canvas_backdrop.dart';

/// Full-bleed TikTok-style player (matches reference video):
/// - Cover fills the whole screen
/// - Clock-tick progress arc over the art
/// - Large centered karaoke lyrics matching exact visual hierarchy
/// - Vertical controls on the RIGHT
/// - Title / artist bottom-left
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

  /// Fix common UTF-8 interpreted as Latin-1 mojibake (Ã¡ → á).
  static String _fixMojibake(String s) {
    if (!s.contains('Ã') && !s.contains('Â')) return s;
    try {
      return String.fromCharCodes(s.codeUnits);
    } catch (_) {
      return s
          .replaceAll('Ã¡', 'á')
          .replaceAll('Ã©', 'é')
          .replaceAll('Ã­', 'í')
          .replaceAll('Ã³', 'ó')
          .replaceAll('Ãº', 'ú')
          .replaceAll('Ã±', 'ñ')
          .replaceAll('Ã', 'Á')
          .replaceAll('Ã‰', 'É')
          .replaceAll('Ã“', 'Ó')
          .replaceAll('Â¿', '¿')
          .replaceAll('Â¡', '¡')
          .replaceAll('Ã¼', 'ü');
    }
  }

  @override
  void dispose() {
    PlayerController.instance.removeListener(_onPlayer);
    super.dispose();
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

    return Stack(
      fit: StackFit.expand,
      children: [
        // Full-bleed Canvas / animated cover (falls back to still art)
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

        // Soft dark vignette overlay so text & clock stay perfectly readable
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0x40000000),
                Color(0x30000000),
                Color(0x88000000),
                Color(0xD9000000),
              ],
              stops: [0.0, 0.3, 0.65, 1.0],
            ),
          ),
        ),

        // Main UI Content SafeArea
        SafeArea(
          child: Stack(
            children: [
              // Top Bar (Close button, NALI brand, Menu)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: widget.onClose ??
                            () => Navigator.maybePop(context),
                        icon: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: Colors.white,
                          size: 32,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        'NALI',
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.5),
                          fontSize: 11,
                          letterSpacing: 2.6,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: widget.onOpenMenu,
                        icon: const Icon(
                          Icons.more_horiz_rounded,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Clock ring (centered precisely behind/around the lyrics zone)
              Positioned(
                top: MediaQuery.of(context).size.height * 0.12,
                left: 0,
                right: 0,
                child: Center(
                  child: SizedBox(
                    width: 300,
                    height: 300,
                    child: CustomPaint(
                      painter: _ClockArcPainter(
                        progress: progress,
                        accent: widget.accent,
                      ),
                    ),
                  ),
                ),
              ),

              // Centered karaoke lyrics overlay
              Positioned(
                left: 32,
                right: 76,
                top: MediaQuery.of(context).size.height * 0.20,
                bottom: 120,
                child: _CenteredKaraoke(
                  lrcText: _lyrics,
                  position: pos,
                  loading: _loadingLyrics,
                ),
              ),

              // Vertical controls on the RIGHT (TikTok / Resso style)
              Positioned(
                right: 12,
                bottom: 110,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _sideBtn(
                      icon: widget.liked
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: widget.liked ? widget.accent : Colors.white,
                      onTap: widget.onToggleLike,
                    ),
                    const SizedBox(height: 18),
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
                          color: Colors.white.withOpacity(0.18),
                          border: Border.all(
                            color: Colors.white.withOpacity(0.35),
                            width: 1.2,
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
                    const SizedBox(height: 18),
                    _sideBtn(
                      icon: Icons.skip_next_rounded,
                      onTap: () {
                        HapticFeedback.lightImpact();
                        pc.playNextInQueue();
                      },
                    ),
                    const SizedBox(height: 18),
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

              // Bottom-left title and artist info
              Positioned(
                left: 20,
                right: 80,
                bottom: 28,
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
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.7),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),

              // Gesture swipe zone (left/center — leaves right controls free)
              Positioned(
                left: 0,
                top: 56,
                bottom: 90,
                right: 72,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragEnd: (d) {
                    final v = d.primaryVelocity ?? 0;
                    if (v < -400) {
                      HapticFeedback.selectionClick();
                      pc.playNextInQueue();
                    } else if (v > 400) {
                      HapticFeedback.selectionClick();
                      pc.playPreviousInQueue();
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sideBtn({
    required IconData icon,
    Color color = Colors.white,
    VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.white.withOpacity(0.12),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Icon(icon, color: color, size: 22),
        ),
      ),
    );
  }
}

/// Clock-tick arc matching the reference aesthetic.
class _ClockArcPainter extends CustomPainter {
  final double progress;
  final Color accent;

  _ClockArcPainter({required this.progress, required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide * 0.46;
    const ticks = 60;
    for (var i = 0; i < ticks; i++) {
      final a = (i / ticks) * math.pi * 2 - math.pi / 2;
      final major = i % 5 == 0;
      final filled = (i / ticks) <= progress;
      final len = major ? 12.0 : 6.0;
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
          ..strokeWidth = major ? 2.2 : 1.2
          ..strokeCap = StrokeCap.round
          ..color = filled
              ? Colors.white.withOpacity(0.95)
              : Colors.white.withOpacity(0.26),
      );
    }
    if (progress > 0.001) {
      final rect = Rect.fromCircle(center: c, radius: r + 3.5);
      canvas.drawArc(
        rect,
        -math.pi / 2,
        progress * math.pi * 2,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..color = accent.withOpacity(0.95),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ClockArcPainter old) =>
      old.progress != progress || old.accent != accent;
}

/// Centered karaoke display matching vertical rhythm & dimming of reference video.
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
    final re = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\](.*)');
    for (final line in raw.split('\n')) {
      final m = re.firstMatch(line.trim());
      if (m == null) continue;
      final min = int.parse(m.group(1)!);
      final sec = int.parse(m.group(2)!);
      final msStr = m.group(3) ?? '0';
      final ms = int.parse(msStr.padRight(3, '0').substring(0, 3));
      final text = m.group(4)!.trim();
      if (text.isEmpty) continue;
      lines.add(_Line(
        Duration(minutes: min, seconds: sec, milliseconds: ms),
        text,
      ));
    }
    if (lines.isEmpty) {
      final parts = raw
          .split(RegExp(r'[\n.]+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      for (var i = 0; i < parts.length; i++) {
        lines.add(_Line(Duration(milliseconds: i * 2200), parts[i]));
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

    // Window of lines around active line
    final start = (active - 2).clamp(0, lines.length);
    final end = (active + 3).clamp(0, lines.length);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = start; i < end; i++)
          AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            style: TextStyle(
              color: i == active
                  ? Colors.white
                  : Colors.white.withOpacity(i < active ? 0.35 : 0.45),
              fontSize: i == active ? 28 : 16,
              fontWeight: i == active ? FontWeight.w800 : FontWeight.w500,
              height: 1.25,
              letterSpacing: i == active ? -0.3 : 0,
              shadows: i == active
                  ? const [
                      Shadow(
                        color: Colors.black54,
                        blurRadius: 12,
                        offset: Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical: i == active ? 10 : 4,
              ),
              child: Text(
                lines[i].text,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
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
