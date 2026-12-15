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

        return GestureDetector(
          onLongPress: editable ? onCustomize : null,
          child: LiquidGlass(
            blur: 28,
            opacity: theme.glassOpacity,
            borderRadius: BorderRadius.circular(theme.radius),
            borderWidth: 0.8,
            enableSpecular: true,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: Colors.white10,
                      image: cover != null && cover.isNotEmpty
                          ? DecorationImage(image: NetworkImage(cover), fit: BoxFit.cover)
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
                        Row(
                          children: [
                            Icon(Icons.graphic_eq_rounded, size: 14, color: theme.accent),
                            const SizedBox(width: 6),
                            Text(
                              'Listening',
                              style: TextStyle(
                                color: theme.accent,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15),
                        ),
                        Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  if (editable)
                    IconButton(
                      onPressed: onCustomize,
                      icon: Icon(Icons.tune_rounded, color: Colors.white.withOpacity(0.55)),
                    ),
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
