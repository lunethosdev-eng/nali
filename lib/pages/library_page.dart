import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/services/listening_history.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/local_music_service.dart';
import 'package:nali/services/notification_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/screens/playlists_screen.dart';
import 'package:nali/screens/notifications_screen.dart';
import 'package:nali/screens/local_import_screen.dart';
import 'package:nali/pages/artist_list.dart';
import 'package:nali/widgets/custom_app_background.dart';
import 'package:cached_network_image/cached_network_image.dart';

/// Completely redesigned Library — Liquid Glass, cleaner hierarchy, modern cards.
class LibraryPage extends StatefulWidget {
  LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _scrollCtrl = ScrollController();
  bool _collapsed = false;
  bool _loading = true;
  List<Map<String, dynamic>> _recent = [];

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(() {
      final c = _scrollCtrl.offset > 36;
      if (c != _collapsed) setState(() => _collapsed = c);
    });
    _load();
    LocalMusicService.instance.load();
    NotificationService.instance.load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      if (!SettingsService.instance.flag('priv_history_local', def: true)) {
        if (mounted) setState(() => _recent = []);
      } else {
        final rows = await ListeningHistory.instance.recent(limit: 40);
        if (mounted) setState(() => _recent = rows);
      }
    } catch (_) {
      if (mounted) setState(() => _recent = []);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _playRecent(Map<String, dynamic> song) {
    PlayerController.instance.playSong(song);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const Positioned.fill(child: CustomAppBackground()),
          Positioned(
            top: -80,
            left: -40,
            right: -40,
            height: 280,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.2),
                    radius: 1.1,
                    colors: [
                      const Color(0xfffc3c44).withOpacity(0.16),
                      const Color(0xfffc3c44).withOpacity(0.03),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                _buildHeader(),
                Expanded(
                  child: RefreshIndicator(
                    color: const Color(0xfffc3c44),
                    backgroundColor: Colors.black87,
                    onRefresh: _load,
                    child: AnimatedBuilder(
                      animation: Listenable.merge([
                        LocalMusicService.instance,
                        NotificationService.instance,
                        SettingsService.instance,
                      ]),
                      builder: (context, _) {
                        final localCount =
                            LocalMusicService.instance.tracks.length;
                        final unread = NotificationService.instance.unread;
                        return CustomScrollView(
                          controller: _scrollCtrl,
                          physics: const AlwaysScrollableScrollPhysics(
                            parent: BouncingScrollPhysics(),
                          ),
                          slivers: [
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(18, 6, 18, 4),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      t('Tu colección', 'Your collection'),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 26,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.4,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      t(
                                        'Todo lo que guardas, sigues y escuchas.',
                                        'Everything you save, follow and listen to.',
                                      ),
                                      style: TextStyle(
                                        color: Colors.white.withOpacity(0.45),
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 18, 16, 8),
                                child: _sectionLabel(
                                  t('Accesos rápidos', 'Quick access'),
                                ),
                              ),
                            ),
                            SliverPadding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                              sliver: SliverGrid(
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  mainAxisSpacing: 12,
                                  crossAxisSpacing: 12,
                                  childAspectRatio: 1.55,
                                ),
                                delegate: SliverChildListDelegate([
                                  _primaryCard(
                                    icon: Icons.queue_music_rounded,
                                    title: t('Playlists', 'Playlists'),
                                    subtitle: t(
                                      'Tus colecciones y mezclas',
                                      'Your collections & mixes',
                                    ),
                                    accent: const Color(0xffd9e0ec),
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            const PlaylistsScreen(),
                                      ),
                                    ),
                                  ),
                                  _primaryCard(
                                    icon: Icons.person_rounded,
                                    title: t('Artistas', 'Artists'),
                                    subtitle: t(
                                      'Artistas guardados y seguidos',
                                      'Saved & followed artists',
                                    ),
                                    accent: const Color(0xffd9e0ec),
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => ArtistList(),
                                      ),
                                    ),
                                  ),
                                  _primaryCard(
                                    icon: Icons.folder_rounded,
                                    title: t('Música local', 'Local music'),
                                    subtitle: localCount > 0
                                        ? '$localCount ${t('archivos', 'files')}'
                                        : t(
                                            'Archivos de este dispositivo',
                                            'Files on this device',
                                          ),
                                    accent: const Color(0xffd9e0ec),
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            const LocalImportScreen(),
                                      ),
                                    ),
                                  ),
                                  _primaryCard(
                                    icon: Icons.notifications_rounded,
                                    title:
                                        t('Notificaciones', 'Notifications'),
                                    subtitle: unread > 0
                                        ? '$unread ${t('nuevas', 'new')}'
                                        : t(
                                            'Novedades y actividad',
                                            'Updates & activity',
                                          ),
                                    accent: const Color(0xffd9e0ec),
                                    badge: unread > 0 ? unread : null,
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            const NotificationsScreen(),
                                      ),
                                    ),
                                  ),
                                ]),
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 28, 16, 10),
                                child: _sectionLabel(
                                  t(
                                    'Escuchado recientemente',
                                    'Recently played',
                                  ),
                                ),
                              ),
                            ),
                            if (_loading)
                              const SliverToBoxAdapter(
                                child: Padding(
                                  padding: EdgeInsets.symmetric(vertical: 40),
                                  child: Center(
                                    child: SizedBox(
                                      width: 28,
                                      height: 28,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.4,
                                        color: Color(0xfffc3c44),
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            else if (_recent.isEmpty)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 4, 16, 24),
                                  child: LiquidGlass(
                                    borderRadius: BorderRadius.circular(20),
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 36,
                                        horizontal: 24,
                                      ),
                                      child: Column(
                                        children: [
                                          Icon(
                                            Icons.history_rounded,
                                            size: 36,
                                            color:
                                                Colors.white.withOpacity(0.35),
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            t(
                                              'Tu historial aparecerá aquí',
                                              'Your history will appear here',
                                            ),
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              color:
                                                  Colors.white.withOpacity(0.7),
                                              fontSize: 15,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            t(
                                              'Reproduce música para llenar tu biblioteca.',
                                              'Play music to fill your library.',
                                            ),
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              color:
                                                  Colors.white.withOpacity(0.4),
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            else
                              SliverList(
                                delegate: SliverChildBuilderDelegate(
                                  (context, i) {
                                    final song = _recent[i];
                                    return _recentTile(song);
                                  },
                                  childCount: _recent.length.clamp(0, 20),
                                ),
                              ),
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 140),
                            ),
                          ],
                        );
                      },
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

  Widget _buildHeader() {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: EdgeInsets.fromLTRB(8, _collapsed ? 4 : 8, 12, 6),
      child: Row(
        children: [
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              t('Biblioteca', 'Library'),
              style: TextStyle(
                color: Colors.white,
                fontSize: _collapsed ? 18 : 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
          ),
          IconButton(
            onPressed: _load,
            icon: Icon(
              Icons.refresh_rounded,
              color: Colors.white.withOpacity(0.7),
              size: 22,
            ),
            tooltip: t('Actualizar', 'Refresh'),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 17,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
    );
  }

  Widget _primaryCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color accent,
    required VoidCallback onTap,
    int? badge,
  }) {
    return LiquidGlass(
      borderRadius: BorderRadius.circular(18),
      opacity: 0.18,
      blur: 26,
      borderWidth: 0.65,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: accent.withOpacity(0.18),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: accent, size: 20),
                    ),
                    const Spacer(),
                    if (badge != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xfffc3c44),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          badge > 9 ? '9+' : '$badge',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      )
                    else
                      Icon(
                        Icons.arrow_outward_rounded,
                        size: 16,
                        color: Colors.white.withOpacity(0.35),
                      ),
                  ],
                ),
                const Spacer(),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.42),
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _recentTile(Map<String, dynamic> song) {
    final title = (song['title'] ?? song['name'] ?? 'Unknown').toString();
    final artist =
        (song['artist'] ?? song['artists'] ?? song['channel'] ?? '').toString();
    final cover = (song['cover_url'] ??
            song['artwork'] ??
            song['thumbnail'] ??
            song['image'])
        ?.toString();

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(14),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _playRecent(song),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: cover != null && cover.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: cover,
                              fit: BoxFit.cover,
                              placeholder: (_, __) => Container(
                                color: Colors.white.withOpacity(0.06),
                              ),
                              errorWidget: (_, __, ___) => Container(
                                color: Colors.white.withOpacity(0.06),
                                child: Icon(
                                  Icons.music_note_rounded,
                                  color: Colors.white.withOpacity(0.3),
                                ),
                              ),
                            )
                          : Container(
                              color: Colors.white.withOpacity(0.06),
                              child: Icon(
                                Icons.music_note_rounded,
                                color: Colors.white.withOpacity(0.3),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (artist.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.45),
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white.withOpacity(0.55),
                    size: 26,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
