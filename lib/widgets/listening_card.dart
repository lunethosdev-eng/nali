// Listening card — customizable card shown on profiles.
// Themes can later be shipped as plugins (listening_card.theme capability).

import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/services/player_controller.dart';

class ListeningCard extends StatelessWidget {
  const ListeningCard({
    super.key,
    this.themeId = 'default',
    this.editable = false,
    this.onCustomize,
  });

  final String themeId;
  final bool editable;
  final VoidCallback? onCustomize;

  static const themes = <String, _ListeningTheme>{
    'default': _ListeningTheme(
      accent: Color(0xfffc3c44),
      glassOpacity: 0.16,
      radius: 18,
    ),
    'midnight': _ListeningTheme(
      accent: Color(0xff6c8cff),
      glassOpacity: 0.20,
      radius: 20,
    ),
    'ember': _ListeningTheme(
      accent: Color(0xffff8a4c),
      glassOpacity: 0.18,
      radius: 16,
    ),
    'mint': _ListeningTheme(
      accent: Color(0xff2ee6a6),
      glassOpacity: 0.17,
      radius: 22,
    ),
    'violet': _ListeningTheme(
      accent: Color(0xffb07cff),
      glassOpacity: 0.19,
      radius: 18,
    ),
    'ocean': _ListeningTheme(accent: Color(0xff83c9ff), glassOpacity: 0.19, radius: 20),
    'sunset': _ListeningTheme(accent: Color(0xffff9a78), glassOpacity: 0.18, radius: 18),
    'rose': _ListeningTheme(accent: Color(0xffffa6c8), glassOpacity: 0.18, radius: 20),
    'gold': _ListeningTheme(accent: Color(0xffffd77a), glassOpacity: 0.17, radius: 18),
    'cyber': _ListeningTheme(accent: Color(0xff72e8ed), glassOpacity: 0.20, radius: 18),
  };

  @override
  Widget build(BuildContext context) {
    final theme = themes[themeId] ?? themes['default']!;
    return AnimatedBuilder(
      animation: PlayerController.instance,
      builder: (context, _) {
        final song = PlayerController.instance.currentSong;
        final title = (song?['title'] ?? '—').toString();
        final artist = (song?['artist'] ?? 'Nali').toString();
        final cover = (song?['cover_url'] ?? song?['artwork_url'] ?? song?['thumbnail'])?.toString();

        final position = PlayerController.instance.position;
        final duration = PlayerController.instance.duration;
        final totalMs = duration.inMilliseconds;
        final currentMs = totalMs > 0 ? position.inMilliseconds.clamp(0, totalMs).toInt() : 0;
        String stamp(Duration value) {
          final minutes = value.inMinutes;
          final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
          return '$minutes:$seconds';
        }

        return GestureDetector(
          onLongPress: editable ? onCustomize : null,
          child: LiquidGlass(
            blur: 28,
            opacity: theme.glassOpacity,
            borderRadius: BorderRadius.circular(theme.radius),
            borderWidth: 0.8,
            enableSpecular: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 420),
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(13),
                          color: Colors.white10,
                          image: cover != null && cover.isNotEmpty
                              ? DecorationImage(image: NetworkImage(cover), fit: BoxFit.cover)
                              : null,
                          boxShadow: PlayerController.instance.isPlaying
                              ? [BoxShadow(color: theme.accent.withOpacity(.22), blurRadius: 16, spreadRadius: 1)]
                              : null,
                        ),
                        child: cover == null || cover.isEmpty
                            ? Icon(Icons.music_note_rounded, color: theme.accent.withOpacity(0.85))
                            : null,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Icon(Icons.graphic_eq_rounded, size: 14, color: theme.accent),
                              const SizedBox(width: 6),
                              Text('LISTENING NOW', style: TextStyle(color: theme.accent, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.0)),
                            ]),
                            const SizedBox(height: 4),
                            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
                            Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: Colors.white.withOpacity(0.58), fontSize: 12)),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: PlayerController.instance.isPlaying ? 'Pausar' : 'Reproducir',
                        onPressed: () => PlayerController.instance.toggle(),
                        icon: Icon(PlayerController.instance.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 25),
                      ),
                      if (editable)
                        IconButton(onPressed: onCustomize, icon: Icon(Icons.tune_rounded, color: Colors.white.withOpacity(0.55))),
                    ],
                  ),
                  if (totalMs > 0) ...[
                    const SizedBox(height: 6),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 2.4,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                        activeTrackColor: theme.accent,
                        inactiveTrackColor: Colors.white.withOpacity(.18),
                        thumbColor: theme.accent,
                      ),
                      child: Slider(
                        min: 0,
                        max: totalMs.toDouble(),
                        value: currentMs.toDouble(),
                        onChanged: (value) => PlayerController.instance.seek(Duration(milliseconds: value.round())),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Text(stamp(position), style: TextStyle(color: Colors.white.withOpacity(.48), fontSize: 10)),
                        Text('-${stamp(Duration(milliseconds: (totalMs - currentMs).clamp(0, totalMs).toInt()))}', style: TextStyle(color: Colors.white.withOpacity(.48), fontSize: 10)),
                      ]),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ListeningTheme {
  const _ListeningTheme({
    required this.accent,
    required this.glassOpacity,
    required this.radius,
  });
  final Color accent;
  final double glassOpacity;
  final double radius;
}
