import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/lyrics_service.dart';
import 'package:nali/widgets/karaoke_lyrics.dart';

/// TikTok / multi-card full player:
/// horizontal cards with circular "clock" progress ring, live karaoke
/// over the art, and compact bottom controls.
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
  late final PageController _page;
  String? _lyrics;
  bool _loadingLyrics = false;
  String? _lyricsSongId;

  @override
  void initState() {
    super.initState();
    final pc = PlayerController.instance;
    final idx = pc.queueIndex.clamp(0, math.max(0, pc.queue.length - 1)).toInt();
    _page = PageController(viewportFraction: 0.78, initialPage: idx);
    _loadLyrics();
    pc.addListener(_onPlayer);
  }

  void _onPlayer() {
    if (!mounted) return;
    final pc = PlayerController.instance;
    final id = '${pc.current?['id'] ?? pc.current?['title']}';
    if (id != _lyricsSongId) {
      _loadLyrics();
    }
    // Keep page roughly in sync
    final q = pc.queueIndex;
    if (_page.hasClients) {
      final cur = _page.page?.round() ?? 0;
      if ((cur - q).abs() > 0 && q >= 0 && q < pc.queue.length) {
        _page.animateToPage(
          q,
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutCubic,
        );
      }
    }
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
        videoId: song['video_id']?.toString() ?? song['youtube_id']?.toString(),
      );
      if (!mounted || _lyricsSongId != id) return;
      setState(() {
        _lyrics = text;
        _loadingLyrics = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingLyrics = false);
    }
  }

  @override
  void dispose() {
    PlayerController.instance.removeListener(_onPlayer);
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pc = PlayerController.instance;
    final queue = pc.queue.isNotEmpty
        ? pc.queue
        : (pc.current != null ? [pc.current!] : <Map<String, dynamic>>[]);
    final pos = pc.position;
    final dur = pc.duration.inMilliseconds > 0
        ? pc.duration
        : const Duration(seconds: 1);
    final progress =
        (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);

    if (queue.isEmpty) {
      return const Center(
        child: Text('Sin cola', style: TextStyle(color: Colors.white54)),
      );
    }

    return Column(
      children: [
        // Top bar
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          child: Row(
            children: [
              IconButton(
                onPressed: widget.onClose ?? () => Navigator.maybePop(context),
                icon: const Icon(Icons.keyboard_arrow_down_rounded,
                    color: Colors.white, size: 32),
              ),
              const Spacer(),
              Text(
                'NALI',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.5),
                  fontSize: 11,
                  letterSpacing: 2.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: widget.onOpenMenu,
                icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
              ),
            ],
          ),
        ),
        // Card carousel
        Expanded(
          child: PageView.builder(
            controller: _page,
            itemCount: queue.length,
            onPageChanged: (i) {
              HapticFeedback.selectionClick();
              if (i != pc.queueIndex && i >= 0 && i < queue.length) {
                pc.playSong(queue[i], forceRestart: true);
              }
            },
            itemBuilder: (ctx, i) {
              final song = queue[i];
              final isActive = i == pc.queueIndex;
              final cover =
                  (song['cover_url'] ?? song['animated_cover_url'] ?? '')
                      .toString();
              final title = (song['title'] ?? 'Unknown').toString();
              final artist = (song['artist'] ?? '').toString();
              return AnimatedBuilder(
                animation: _page,
                builder: (_, __) {
                  double scale = 0.9;
                  double opacity = 0.55;
                  if (_page.position.haveDimensions) {
                    final page = _page.page ?? pc.queueIndex.toDouble();
                    final dist = (page - i).abs();
                    scale = (1.0 - (dist * 0.08).clamp(0.0, 0.15));
                    opacity = (1.0 - (dist * 0.35).clamp(0.0, 0.45));
                  }
                  return Transform.scale(
                    scale: scale,
                    child: Opacity(
                      opacity: opacity.clamp(0.4, 1.0),
                      child: _Card(
                        cover: cover,
                        title: title,
                        artist: artist,
                        progress: isActive ? progress : 0,
                        lyrics: isActive ? _lyrics : null,
                        loadingLyrics: isActive && _loadingLyrics,
                        position: isActive ? pos : Duration.zero,
                        accent: widget.accent,
                        isActive: isActive,
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
        // Bottom transport
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _roundBtn(
                icon: widget.liked
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: widget.liked ? widget.accent : Colors.white,
                onTap: widget.onToggleLike,
              ),
              _roundBtn(
                icon: Icons.skip_previous_rounded,
                onTap: () {
                  HapticFeedback.lightImpact();
                  pc.playPreviousInQueue();
                },
              ),
              GestureDetector(
                onTap: () {
                  HapticFeedback.mediumImpact();
                  if (pc.isPlaying) {
                    pc.pause();
                  } else {
                    pc.resume();
                  }
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    boxShadow: [
                      BoxShadow(
                        color: widget.accent.withOpacity(0.35),
                        blurRadius: 18,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                  child: Icon(
                    pc.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 34,
                    color: const Color(0xFF0C0C0E),
                  ),
                ),
              ),
              _roundBtn(
                icon: Icons.skip_next_rounded,
                onTap: () {
                  HapticFeedback.lightImpact();
                  pc.playNextInQueue();
                },
              ),
              _roundBtn(
                icon: Icons.lyrics_rounded,
                onTap: () {
                  // Parent can open full lyrics; here just haptic
                  HapticFeedback.selectionClick();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _roundBtn({
    required IconData icon,
    Color color = Colors.white,
    VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.white.withOpacity(0.08),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Icon(icon, color: color, size: 24),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final String cover;
  final String title;
  final String artist;
  final double progress;
  final String? lyrics;
  final bool loadingLyrics;
  final Duration position;
  final Color accent;
  final bool isActive;

  const _Card({
    required this.cover,
    required this.title,
    required this.artist,
    required this.progress,
    required this.lyrics,
    required this.loadingLyrics,
    required this.position,
    required this.accent,
    required this.isActive,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Art
            if (cover.isNotEmpty)
              Image.network(
                cover,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(color: Colors.black),
              )
            else
              Container(color: const Color(0xFF1A1A1E)),
            // Soft vignette
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withOpacity(0.15),
                    Colors.black.withOpacity(0.35),
                    Colors.black.withOpacity(0.82),
                  ],
                  stops: const [0.0, 0.45, 1.0],
                ),
              ),
            ),
            // Clock ring
            Center(
              child: CustomPaint(
                size: const Size(220, 220),
                painter: _ClockRingPainter(
                  progress: progress,
                  accent: accent,
                  active: isActive,
                ),
              ),
            ),
            // Live lyrics over art
            if (isActive)
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 48, 18, 88),
                  child: loadingLyrics
                      ? const Center(
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white54,
                            ),
                          ),
                        )
                      : (lyrics != null && lyrics!.trim().isNotEmpty)
                          ? KaraokeLyrics(
                              lrcText: lyrics,
                              position: position,
                            )
                          : const SizedBox.shrink(),
                ),
              ),
            // Title / artist foot
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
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
                  const SizedBox(height: 2),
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
          ],
        ),
      ),
    );
  }
}

class _ClockRingPainter extends CustomPainter {
  final double progress;
  final Color accent;
  final bool active;

  _ClockRingPainter({
    required this.progress,
    required this.accent,
    required this.active,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide * 0.42;
    const ticks = 60;
    for (var i = 0; i < ticks; i++) {
      final a = (i / ticks) * math.pi * 2 - math.pi / 2;
      final major = i % 5 == 0;
      final filled = (i / ticks) <= progress;
      final len = major ? 10.0 : 5.0;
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
          ..strokeWidth = major ? 2.0 : 1.2
          ..strokeCap = StrokeCap.round
          ..color = filled && active
              ? Colors.white.withOpacity(0.95)
              : Colors.white.withOpacity(active ? 0.28 : 0.14),
      );
    }
    // Progress arc
    if (active && progress > 0) {
      final rect = Rect.fromCircle(center: c, radius: r + 4);
      canvas.drawArc(
        rect,
        -math.pi / 2,
        progress * math.pi * 2,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round
          ..color = accent.withOpacity(0.85),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ClockRingPainter old) =>
      old.progress != progress || old.active != active || old.accent != accent;
}
