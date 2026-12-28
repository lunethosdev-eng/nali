import 'package:flutter/material.dart';
import 'package:nali/services/notification_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/artist_image_service.dart';
import 'package:nali/widgets/liquid_glass.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  bool _refreshing = false;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    await NotificationService.instance.load();
    await _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    await NotificationService.instance.refreshFromFollows();
    if (mounted) setState(() => _refreshing = false);
  }

  Widget _fallbackCover(Map<String, dynamic> n) {
    final isChat = n['type'] == 'chat';
    return Container(
      width: 52,
      height: 52,
      color: const Color(0xFF1A1A1E),
      child: Icon(
        isChat ? Icons.chat_bubble_outline_rounded : Icons.album_outlined,
        color: const Color(0xfffc3c44).withOpacity(0.85),
        size: 24,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: NotificationService.instance,
      builder: (context, _) {
        final items = NotificationService.instance.items;
        return Scaffold(
          backgroundColor: const Color(0xFF0C0C0E),
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: Text(t('Notificaciones', 'Notifications')),
            actions: [
              if (items.isNotEmpty) ...[
                TextButton(
                  onPressed: () => NotificationService.instance.markAllRead(),
                  child: Text(t('Leer todo', 'Read all'),
                      style: const TextStyle(color: Colors.white70)),
                ),
                TextButton(
                  onPressed: () async {
                    await NotificationService.instance.clear();
                    if (mounted) setState(() {});
                  },
                  child: Text(t('Borrar todo', 'Clear all'),
                      style: const TextStyle(color: Color(0xfffc3c44))),
                ),
              ],
              IconButton(
                onPressed: _refreshing ? null : _refresh,
                icon: _refreshing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white54),
                      )
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
          body: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      t(
                        'Cuando un artista que sigues tenga canciones nuevas en el catálogo, aparecerán aquí.',
                        'When an artist you follow has new tracks in the catalog, they show up here.',
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: Colors.white.withOpacity(0.45), height: 1.4),
                    ),
                  ),
                )
              : RefreshIndicator(
                  color: const Color(0xfffc3c44),
                  onRefresh: _refresh,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 40),
                    itemCount: items.length,
                    itemBuilder: (ctx, i) {
                      final n = items[i];
                      final read = n['read'] == true;
                      final song = n['song'];
                      final cover = song is Map
                          ? (song['cover_url'] ??
                                  song['artwork_url'] ??
                                  song['thumbnail_url'] ??
                                  '')
                              .toString()
                          : '';
                      return Dismissible(
                key: ValueKey(n['id']),
                direction: DismissDirection.endToStart,
                onDismissed: (_) => NotificationService.instance.remove('${n['id']}'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () async {
                    await NotificationService.instance.markRead('${n['id'] ?? ''}');
                    if (song is Map<String, dynamic>) {
                      await PlayerController.instance.playSong(Map<String, dynamic>.from(song));
                    }
                  },
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 300),
                    opacity: read ? 0.55 : 1,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(children: [
                        if (cover.isNotEmpty) ...[
                          ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.network(cover, width: 56, height: 56, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox(width: 56))),
                          const SizedBox(width: 14),
                        ],
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${n['title'] ?? ''}', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: read ? FontWeight.w500 : FontWeight.w700)),
                          const SizedBox(height: 3),
                          Text('${n['body'] ?? ''}', style: const TextStyle(color: Colors.white60, fontSize: 13, height: 1.3)),
                        ])),
                      ]),
                    ),
                  ),
                ),
              );
                    },
                  ),
                ),
        );
      },
    );
  }
}

/// Prefers song cover; falls back to Deezer artist photo by name.
class _NotifCover extends StatefulWidget {
  final String cover;
  final String artist;
  final Widget fallback;
  const _NotifCover({
    required this.cover,
    required this.artist,
    required this.fallback,
  });

  @override
  State<_NotifCover> createState() => _NotifCoverState();
}

class _NotifCoverState extends State<_NotifCover> {
  String? _deezer;

  @override
  void initState() {
    super.initState();
    if (!widget.cover.startsWith('http') && widget.artist.isNotEmpty) {
      ArtistImageService.imageFor(widget.artist).then((url) {
        if (mounted && url != null) setState(() => _deezer = url);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.cover.startsWith('http')
        ? widget.cover
        : (_deezer ?? '');
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: url.startsWith('http')
          ? Image.network(
              url,
              width: 52,
              height: 52,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => widget.fallback,
            )
          : widget.fallback,
    );
  }
}
