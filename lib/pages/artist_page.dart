import 'package:flutter/material.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/artist_image_service.dart';
import 'package:nali/services/music_discovery_service.dart';
import 'package:nali/services/youtube_catalog_service.dart';
import 'package:nali/services/follow_service.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/nali_links.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/context_menu.dart';

class ArtistPage extends StatefulWidget {
  ArtistPage({super.key});

  @override
  State<ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends State<ArtistPage> {
  String _name = '';
  String? _imageUrl;
  List<Map<String, dynamic>> _songs = [];
  List<Map<String, dynamic>> _artistAlbums = [];
  bool _loading = true;
  bool _following = false;
  String? _bio;
  String? _deezerArtistId;
  int _fans = 0;
  int _albums = 0;
  List<Map<String, dynamic>> _relatedArtists = [];
  bool _bioExpanded = false;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_name.isNotEmpty) return;
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      _name = (args['name'] ?? args['artist'] ?? '').toString();
      _imageUrl = args['image_url']?.toString() ?? args['artist_img']?.toString();
      _deezerArtistId = args['deezer_artist_id']?.toString() ?? (args['provider'] == 'deezer' ? args['id']?.toString() : null);
      _bio = args['bio']?.toString();
      _fans = int.tryParse('${args['fans'] ?? 0}') ?? 0;
      _albums = int.tryParse('${args['album_count'] ?? 0}') ?? 0;
      _load();
    } else if (args is String) {
      _name = args;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      if (_deezerArtistId != null && _deezerArtistId!.isNotEmpty) {
        final catalog = await Future.wait([
          MusicDiscoveryService.instance.artistTracks(_deezerArtistId!, limit: 50),
          MusicDiscoveryService.instance.relatedArtists(_deezerArtistId!, limit: 12),
          MusicDiscoveryService.instance.artistAlbums(_deezerArtistId!, limit: 30),
        ]);
        _songs = catalog[0];
        _relatedArtists = catalog[1];
        _artistAlbums = catalog[2];
      }
      // Artist pages always resolve full-track candidates through YouTube Music,
      // even when the user's general YouTube Music search toggle is disabled.
      try {
        final yt = await YoutubeCatalogService.instance.search(_name, limit: 50);
        final filtered = yt.where((track) => (track['artist'] ?? '').toString().toLowerCase().contains(_name.toLowerCase()) || _name.toLowerCase().contains((track['artist'] ?? '').toString().toLowerCase())).toList();
        _songs = [..._songs, ...filtered];
      } catch (_) {}
      try {
      final songs = await SupabaseService.ukiyo
          .from('songs')
          .select()
          .ilike('artist', _name)
          .order('created_at', ascending: false)
          .limit(500);
      _songs = [..._songs, ...List<Map<String, dynamic>>.from(songs)];
      if (_songs.isEmpty && _name.isNotEmpty) {
        final all = await SupabaseService.ukiyo
            .from('songs')
            .select()
            .order('created_at', ascending: false)
            .limit(400);
        final q = _name.toLowerCase();
        _songs = List<Map<String, dynamic>>.from(all)
            .where((s) =>
                (s['artist'] ?? '').toString().toLowerCase().contains(q))
            .toList();
      }
      } catch (_) {}
      final seenTracks = <String>{};
      _songs = _songs.where((track) { final key = '${track['title'] ?? ''}|${track['artist'] ?? ''}'.toLowerCase().trim(); return key.isNotEmpty && seenTracks.add(key); }).toList();
      if ((_imageUrl == null || _imageUrl!.isEmpty) && _songs.isNotEmpty) {
        _imageUrl = _songs.first['cover_url']?.toString();
      }
      if (_imageUrl == null || _imageUrl!.isEmpty) {
        _imageUrl = await ArtistImageService.imageFor(_name);
      }
      _following = await FollowService.isFollowing(_name);
      try {
        final bioRes = await SupabaseService.kokoro.functions
            .invoke('artist-bio', body: {'artist': _name})
            .timeout(const Duration(seconds: 14));
        final payload = bioRes.data;
        if (payload is Map) {
          final text = (payload['bio'] ?? '').toString().trim();
          if (text.isNotEmpty) {
            _bio = text;
            final thumb = payload['thumbnail']?.toString();
            if ((_imageUrl == null || _imageUrl!.isEmpty) &&
                thumb != null &&
                thumb.startsWith('http')) {
              _imageUrl = thumb;
            }
          }
        }
      } catch (_) {}
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _toggleFollow() async {
    final v = await FollowService.toggle(_name, imageUrl: _imageUrl);
    if (mounted) setState(() => _following = v);
  }

  Future<void> _playAll() async {
    if (_songs.isEmpty) return;
    await PlayerController.instance.playPlaylist(_songs, startIndex: 0);
  }

  Future<void> _playSong(int index) async {
    if (index < 0 || index >= _songs.length) return;
    await PlayerController.instance.playPlaylist(_songs, startIndex: index);
  }

  void _songMenu(Map<String, dynamic> song, int index) {
    showPokkeContextMenu(
      context: context,
      items: [
        ContextMenuItem(
          icon: Icons.play_arrow_rounded,
          label: t('Reproducir', 'Play'),
          onTap: () => _playSong(index),
        ),
        ContextMenuItem(
          icon: Icons.queue_music_rounded,
          label: t('Reproducir desde aquí', 'Play from here'),
          onTap: () => _playSong(index),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final image = _imageUrl ?? '';
    return Scaffold(
      backgroundColor: Colors.black,
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xfffc3c44)))
          : CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverAppBar(
                  expandedHeight: 360,
                  pinned: true,
                  stretch: true,
                  backgroundColor: Colors.black,
                  surfaceTintColor: Colors.transparent,
                  leading: const BackButton(color: Colors.white),
                  actions: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: LiquidGlass(
                        borderRadius: BorderRadius.circular(20),
                        blur: 18,
                        opacity: 0.18,
                        child: IconButton(
                          icon: const Icon(Icons.more_horiz_rounded,
                              color: Colors.white, size: 20),
                          onPressed: () {
                            showPokkeContextMenu(
                              context: context,
                              items: [
                                ContextMenuItem(
                                  icon: Icons.share_rounded,
                                  label: t(
                                      'Compartir artista', 'Share artist'),
                                  onTap: () {
                                    NaliLinks.share(
                                      _name,
                                      NaliLinks.artist(_name),
                                      description: t(
                                          'Escucha en Nali',
                                          'Listen on Nali'),
                                    );
                                  },
                                ),
                                ContextMenuItem(
                                  icon: _following
                                      ? Icons.person_remove_rounded
                                      : Icons.person_add_rounded,
                                  label: _following
                                      ? t('Dejar de seguir', 'Unfollow')
                                      : t('Seguir', 'Follow'),
                                  onTap: _toggleFollow,
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                  flexibleSpace: FlexibleSpaceBar(
                    titlePadding: const EdgeInsetsDirectional.only(
                        start: 56, end: 56, bottom: 14),
                    title: Text(_name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800)),
                    background: Stack(fit: StackFit.expand, children: [
                      if (image.startsWith('http'))
                        Image.network(image,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const SizedBox()),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.center,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black],
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                    child: Column(children: [
                      Row(children: [
                        for (final shuffle in [false, true]) ...[
                          if (shuffle) const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xff1c1c1e),
                                foregroundColor: const Color(0xfffc3c44),
                                padding: const EdgeInsets.symmetric(vertical: 15),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              onPressed: _songs.isEmpty
                                  ? null
                                  : shuffle
                                      ? () => PlayerController.instance.playPlaylist([..._songs]..shuffle(), startIndex: 0)
                                      : _playAll,
                              icon: Icon(shuffle ? Icons.shuffle_rounded : Icons.play_arrow_rounded),
                              label: Text(shuffle ? t('Aleatorio', 'Shuffle') : t('Reproducir', 'Play'),
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ],
                      ]),
                      const SizedBox(height: 10),
                      Row(children: [
                        Expanded(child: Text('${_songs.length} ${t('canciones', 'songs')}',
                            style: const TextStyle(color: Colors.white54))),
                        TextButton.icon(
                          onPressed: _toggleFollow,
                          style: TextButton.styleFrom(foregroundColor: Colors.white),
                          icon: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            transitionBuilder: (child, anim) => ScaleTransition(scale: anim, child: child),
                            child: Icon(_following ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                                key: ValueKey(_following)),
                          ),
                          label: Text(_following ? t('Siguiendo', 'Following') : t('Seguir', 'Follow')),
                        ),
                      ]),
                    ]),
                  ),
                ),
                SliverList.builder(
                  itemCount: _songs.length,
                  itemBuilder: (context, i) {
                    final s = _songs[i];
                    final cover = '${s['cover_url'] ?? ''}';
                    return TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 360),
                      curve: Curves.easeOutCubic,
                      builder: (_, v, child) => Opacity(
                          opacity: v,
                          child: Transform.translate(
                              offset: Offset(0, 14 * (1 - v)), child: child)),
                      child: ListTile(
                        contentPadding:
                            const EdgeInsets.only(left: 20, right: 8),
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: cover.startsWith('http')
                              ? Image.network(cover,
                                  width: 48, height: 48, fit: BoxFit.cover)
                              : const Icon(Icons.music_note_rounded,
                                  size: 48, color: Colors.white24),
                        ),
                        title: Text('${s['title'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white)),
                        subtitle: Text('${s['artist'] ?? _name}',
                            maxLines: 1,
                            style: const TextStyle(color: Colors.white54)),
                        trailing: IconButton(
                          icon: const Icon(Icons.more_horiz_rounded,
                              color: Colors.white54),
                          onPressed: () => _songMenu(s, i),
                        ),
                        onTap: () => _playSong(i),
                        onLongPress: () => _songMenu(s, i),
                      ),
                    );
                  },
                ),
                if (_artistAlbums.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 18, 18, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t('Álbumes oficiales', 'Official albums'),
                            style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 164,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: _artistAlbums.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 12),
                              itemBuilder: (context, index) {
                                final album = _artistAlbums[index];
                                final cover = (album['cover_url'] ?? album['image_url'] ?? '').toString();
                                final title = (album['title'] ?? album['name'] ?? 'Album').toString();
                                final year = (album['release_date'] ?? '').toString();
                                return SizedBox(
                                  width: 116,
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(13),
                                      child: SizedBox(width: 116, height: 116,
                                        child: cover.startsWith('http')
                                          ? Image.network(cover, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xff222226), child: Icon(Icons.album_rounded, color: Colors.white54)))
                                          : const ColoredBox(color: Color(0xff222226), child: Icon(Icons.album_rounded, color: Colors.white54))),
                                    ),
                                    const SizedBox(height: 7),
                                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                                    Text(year.length >= 4 ? year.substring(0, 4) : t('Álbum', 'Album'),
                                      style: const TextStyle(color: Colors.white54, fontSize: 10)),
                                  ]),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                    child: Text(
                      t('Canciones', 'Songs'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                ),

                if (_relatedArtists.isNotEmpty) SliverToBoxAdapter(
                  child: Padding(padding: const EdgeInsets.fromLTRB(18, 16, 18, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t('Artistas similares', 'Similar artists'), style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    SizedBox(height: 112, child: ListView.separated(scrollDirection: Axis.horizontal, itemCount: _relatedArtists.length, separatorBuilder: (_, __) => const SizedBox(width: 12), itemBuilder: (ctx, i) { final a = _relatedArtists[i]; final image = a['image_url']?.toString() ?? ''; return GestureDetector(onTap: () => Navigator.pushNamed(context, '/artist', arguments: {'name': a['name'], 'id': a['id'], 'provider': 'deezer', 'image_url': image, 'fans': a['fans'], 'album_count': a['album_count']}), child: SizedBox(width: 76, child: Column(children: [ClipOval(child: image.startsWith('http') ? Image.network(image, width: 66, height: 66, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const CircleAvatar(radius: 33, child: Icon(Icons.person))) : const CircleAvatar(radius: 33, child: Icon(Icons.person))), const SizedBox(height: 6), Text(a['name']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11))]))); }))
                  ])),
                ),
                if (_bio != null && _bio!.isNotEmpty)
                  consecutive(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: LiquidGlass(
                          blur: 20,
                          opacity: 0.12,
                          borderRadius: BorderRadius.circular(18),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () => setState(
                                () => _bioExpanded = !_bioExpanded),
                            child: Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 14, 16, 14),
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: const BoxDecoration(
                                          color: Color(0xfffc3c44),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        t('Sobre el artista',
                                            'About the artist'),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const Spacer(),
                                      Icon(
                                        _bioExpanded
                                            ? Icons.expand_less_rounded
                                            : Icons.expand_more_rounded,
                                        color: Colors.white38,
                                        size: 20,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  AnimatedCrossFade(
                                    firstChild: Text(
                                      _bio!,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color:
                                            Colors.white.withOpacity(0.72),
                                        height: 1.45,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    secondChild: Text(
                                      _bio!,
                                      style: TextStyle(
                                        color:
                                            Colors.white.withOpacity(0.78),
                                        height: 1.45,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    crossFadeState: _bioExpanded
                                        ? CrossFadeState.showSecond
                                        : CrossFadeState.showFirst,
                                    duration:
                                        const Duration(milliseconds: 240),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    t('Fuente: Wikipedia',
                                        'Source: Wikipedia'),
                                    style: TextStyle(
                                      color: Colors.white.withOpacity(0.32),
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                const SliverToBoxAdapter(child: SizedBox(height: 140)),
              ],
            ),
    );
  }
}

class _ScaleButton extends StatefulWidget {
  const _ScaleButton({required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;
  @override
  State<_ScaleButton> createState() => _ScaleButtonState();
}

class _ScaleButtonState extends State<_ScaleButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 120));
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => _c.forward(),
      onTapUp: (_) async {
        await _c.reverse();
        widget.onTap();
      },
      onTapCancel: () => _c.reverse(),
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final s = 1.0 - Curves.easeOut.transform(_c.value) * 0.08;
          return Transform.scale(scale: s, child: child);
        },
        child: widget.child,
      ),
    );
  }
}

T consecutive<T>(T value) => value;
