import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:nali/widgets/compact_header.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/listening_history.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/dj_service.dart';
import 'package:nali/pages/dj_player_page.dart';
import 'package:nali/services/follow_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/notification_service.dart';
import 'package:nali/services/unified_search_service.dart';
import 'package:nali/services/provider_service.dart';
import 'package:nali/services/custom_provider_service.dart';
import 'package:nali/services/native_player_bridge.dart';
import 'package:nali/services/artist_image_service.dart';
import 'package:nali/services/tops_service.dart';
import 'package:nali/widgets/weekly_top.dart';
import 'package:nali/widgets/custom_app_background.dart';

class HomePage extends StatefulWidget {
  HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _scrollCtrl = ScrollController();
  final _spotCtrl = PageController(viewportFraction: 0.72);
  bool _collapsed = false;
  List<Map<String, dynamic>> _forYou = [];
  static final Set<String> _shownForYou = <String>{};
  List<Map<String, dynamic>> _catalog = [];
  List<Map<String, dynamic>> _discover = [];
  List<Map<String, dynamic>> _trending = [];
  List<Map<String, dynamic>> _recent = [];
  List<Map<String, dynamic>> _popular = [];
  List<Map<String, dynamic>> _followedArtists = [];
  List<Map<String, dynamic>> _tops = [];
  bool _loading = true;
  String? _loadError;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(() {
      final c = _scrollCtrl.offset > 48;
      if (c != _collapsed) setState(() => _collapsed = c);
    });
    _load();
    NotificationService.instance.load();
    NotificationService.instance.refreshFromFollows();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _loadError = null; });

    // Paint the exact same source Browse uses before awaiting history, follows,
    // or analytics. Optional endpoints must never keep a valid catalog hidden.
    List<Map<String, dynamic>> all;
    try {
      all = await SupabaseService.getSongs(limit: 100)
          .timeout(const Duration(seconds: 12));
    } catch (error) {
      if (!mounted) return;
      setState(() { _loadError = error.toString(); _loading = false; });
      return;
    }
    if (!mounted) return;
    setState(() {
      _catalog = all;
      _forYou = [];
      _loading = false;
    });

    // Home also samples the providers explicitly enabled by the user.
    // Keep the primary Supabase catalog visible even if a remote source is slow.
    final providers = ProviderService.instance;
    await CustomProviderService.instance.load();
    if (providers.youtubeMusicEnabled || providers.soundCloudEnabled ||
        providers.spotifyEnabled || providers.appleMusicEnabled || providers.deezerEnabled ||
        CustomProviderService.instance.hasMusicProviders) {
      try {
        final discovery = await UnifiedSearchService.instance.search('popular songs', limitPerProvider: 16)
            .timeout(const Duration(seconds: 28));
        if (mounted) setState(() => _discover = _dedup(discovery.all.where((s) =>
          (s['provider'] ?? s['source'] ?? 'supabase').toString() != 'supabase').toList()));
      } catch (e) { debugPrint('Home provider discovery: $e'); }
    } else if (mounted) {
      setState(() => _discover = []);
    }

    // These enrichments are deliberately isolated and bounded. A missing RLS
    // policy, empty history, or slow analytics query cannot blank the Home.
    List<Map<String, dynamic>> history = [];
    List<String> topArtists = [];
    List<Map<String, dynamic>> followed = [];
    try { history = await ListeningHistory.instance.recent(limit: 24).timeout(const Duration(seconds: 5)); } catch (_) {}
    try { topArtists = await ListeningHistory.instance.topArtistNames(limit: 10).timeout(const Duration(seconds: 5)); } catch (_) {}
    try { followed = await FollowService.list().timeout(const Duration(seconds: 5)); } catch (_) {}

    List<Map<String, dynamic>> forYou = [];
    if (topArtists.isNotEmpty) {
      for (final artist in topArtists.take(4)) {
        forYou.addAll(all.where((song) =>
          (song['artist'] ?? '').toString().toLowerCase().contains(artist.toLowerCase())));
      }
    }
    // Variedad: otros artistas cada vez, fuentes externas y sin repetir.
    final artists = List<String>.from(topArtists)..shuffle();
    for (final artist in artists.take(2)) {
      try {
        final found = await UnifiedSearchService.instance
            .search(artist, limitPerProvider: 8)
            .timeout(const Duration(seconds: 8));
        forYou.addAll(found.all);
      } catch (_) {}
    }
    forYou = _dedup([...forYou, ..._discover])..shuffle();
    String keyOf(Map<String, dynamic> s) =>
        '${s['title']}|${s['artist']}'.toLowerCase();
    final perArtist = <String, int>{};
    final fresh = <Map<String, dynamic>>[];
    final seen = <Map<String, dynamic>>[];
    for (final song in forYou) {
      final a = (song['artist'] ?? '').toString().toLowerCase();
      if ((perArtist[a] ?? 0) >= 2) continue;
      perArtist[a] = (perArtist[a] ?? 0) + 1;
      (_shownForYou.contains(keyOf(song)) ? seen : fresh).add(song);
    }
    forYou = [...fresh, ...seen].take(20).toList();
    if (_shownForYou.length > 120) _shownForYou.clear();
    _shownForYou.addAll(forYou.map(keyOf));

    final allTimeCounts = <String, int>{};
    final dailyCounts = <String, int>{};
    try {
      final rows = await SupabaseService.kokoro.from('song_plays')
          .select('song_id, created_at')
          .order('created_at', ascending: false).limit(1200)
          .timeout(const Duration(seconds: 4));
      final since = DateTime.now().subtract(const Duration(days: 1));
      for (final row in List<Map<String, dynamic>>.from(rows)) {
        final id = (row['song_id'] ?? '').toString();
        if (id.isEmpty) continue;
        allTimeCounts[id] = (allTimeCounts[id] ?? 0) + 1;
        final created = DateTime.tryParse((row['created_at'] ?? '').toString());
        if (created != null && created.isAfter(since)) dailyCounts[id] = (dailyCounts[id] ?? 0) + 1;
      }
    } catch (_) {}

    List<Map<String, dynamic>> sortByCount(Map<String, int> counts) {
      final rows = List<Map<String, dynamic>>.from(all);
      rows.sort((a, b) => (counts[(b['id'] ?? '').toString()] ?? 0)
          .compareTo(counts[(a['id'] ?? '').toString()] ?? 0));
      return rows.where((song) => (counts[(song['id'] ?? '').toString()] ?? 0) > 0).toList();
    }

    List<Map<String, dynamic>> tops = [];
    try {
      tops = await TopsService.instance.topSongs(limit: 24);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _catalog = all;
      _forYou = forYou;
      _trending = sortByCount(allTimeCounts);
      _recent = history;
      _popular = sortByCount(dailyCounts).take(30).toList();
      _followedArtists = followed;
      _tops = tops;
    });
  }

  List<Map<String, dynamic>> _dedup(List<Map<String, dynamic>> list) {
    final seen = <String>{};
    // Por título + artista: la misma canción llega con ids distintos
    // según el proveedor.
    return list.where((s) => seen.add(_songKey(s))).toList();
  }

  String _songKey(Map s) {
    final title = '${s['title'] ?? s['id']}'
        .toLowerCase()
        .replaceAll(RegExp(r'[\(\[][^\)\]]*(official|oficial|video|audio|lyric|remaster)[^\)\]]*[\)\]]'), '')
        .trim();
    return '$title|${'${s['artist'] ?? ''}'.toLowerCase().trim()}';
  }

  Future<void> _play(Map<String, dynamic> song, List<Map<String, dynamic>> contextList) async {
    final provider = (song['provider'] ?? song['source'] ?? '').toString();
    final audio = (song['audio_url'] ?? song['stream_url'] ?? '').toString();
    final permalink = (song['permalink_url'] ?? '').toString();
    // YouTube Music is resolved by the Supabase InnerTube stream function
    // when selected; never send the listener out to music.youtube.com.
    if (audio.isEmpty && permalink.startsWith('https://') && provider != 'youtube_music') {
      await launchUrl(Uri.parse(permalink), mode: LaunchMode.externalApplication);
      return;
    }
    if (NativePlayerBridge.instance.supported) {
      // Resolve only the selected YouTube track before opening the Kotlin host;
      // extracting every search result first can delay the native player UI.
      await PlayerController.instance.playSong(song);
      return;
    }
    final idx = contextList.indexWhere(
        (s) => (s['id'] ?? s['title']) == (song['id'] ?? song['title']));
    await PlayerController.instance.playPlaylist(
      contextList.isEmpty ? [song] : contextList,
      startIndex: idx >= 0 ? idx : 0,
    );
  }

  Widget _sectionTitle(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
        child: Text(title, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, letterSpacing: -0.4, color: Colors.white)),
      );

  Widget _art(Map s, double size, double radius) {
    final empty = Container(width: size, height: size, color: Colors.white10);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: s['cover_url'] == null
          ? empty
          : Image.network(s['cover_url'].toString(), width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, __, ___) => empty),
    );
  }

  Widget _meta(Map s, {double size = 14}) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${s['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: size, fontWeight: FontWeight.w600)),
          Text('${s['artist'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white54, fontSize: size - 2)),
        ],
      );

  // Acceso rápido: dos columnas compactas con lo último escuchado.
  Widget _quickGrid() {
    final list = _dedup(_recent).take(6).toList();
    final w = (MediaQuery.sizeOf(context).width - 42) / 2;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: Wrap(spacing: 10, runSpacing: 10, children: [
        for (final s in list)
          GestureDetector(
            onTap: () => _play(s, list),
            child: Container(
              width: w,
              decoration: BoxDecoration(color: Colors.white.withOpacity(0.08), borderRadius: BorderRadius.circular(14)),
              padding: const EdgeInsets.all(6),
              child: Row(children: [_art(s, 46, 10), const SizedBox(width: 8), Expanded(child: _meta(s, size: 13))]),
            ),
          ),
      ]),
    );
  }

  // Primero el artista del título, luego el mismo género. Sin repetir lo
  // escuchado ni lo que ya sale en "Para ti", y máximo 2 por cada otro artista.
  List<Map<String, dynamic>> _similar() {
    if (_recent.isEmpty) return const [];
    String artistOf(Map s) => '${s['artist'] ?? ''}'.toLowerCase().trim();
    final main = artistOf(_recent.first);
    final used = {..._recent.map(_songKey), ..._forYou.map(_songKey)};
    final genres = _recent
        .map((s) => '${s['genre'] ?? ''}'.toLowerCase())
        .where((g) => g.isNotEmpty)
        .toSet();
    final pool = _dedup([..._catalog, ..._discover])
        .where((s) => !used.contains(_songKey(s)));
    final own = pool.where((s) => main.isNotEmpty && artistOf(s).contains(main)).take(6).toList();
    final count = <String, int>{};
    final related = pool.where((s) {
      if (own.contains(s) || !genres.contains('${s['genre'] ?? ''}'.toLowerCase())) return false;
      final a = artistOf(s);
      count[a] = (count[a] ?? 0) + 1;
      return count[a]! <= 2;
    });
    return [...own, ...related].take(12).toList();
  }

  // Carrusel grande: la portada central crece al deslizar.
  Widget _spotlight(List<Map<String, dynamic>> list) {
    final size = MediaQuery.sizeOf(context).width * 0.68;
    return SizedBox(
      height: size + 52,
      child: PageView.builder(
        controller: _spotCtrl,
        itemCount: list.length,
        itemBuilder: (_, i) => AnimatedBuilder(
          animation: _spotCtrl,
          builder: (_, child) {
            final page = _spotCtrl.position.haveDimensions ? _spotCtrl.page! : 0.0;
            final d = (page - i).abs().clamp(0.0, 1.0);
            return Transform.scale(scale: 1 - d * 0.12, child: Opacity(opacity: 1 - d * 0.45, child: child));
          },
          child: GestureDetector(
            onTap: () => _play(list[i], list),
            child: FittedBox(
              child: SizedBox(width: size, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _art(list[i], size, 26),
                const SizedBox(height: 10),
                _meta(list[i], size: 16),
              ])),
            ),
          ),
        ),
      ),
    );
  }

  // Los números sí significan posición en el ranking.
  Widget _ranking(List<Map<String, dynamic>> list) => Column(children: [
        for (final (i, s) in list.take(5).indexed)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            onTap: () => _play(s, list),
            leading: Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(width: 26, child: Text('${i + 1}', style: const TextStyle(color: Colors.white38, fontSize: 20, fontWeight: FontWeight.w800))),
              _art(s, 50, 10),
            ]),
            title: _meta(s),
          ),
      ]);

  Widget _songCard(Map<String, dynamic> s, List<Map<String, dynamic>> list) => GestureDetector(
        onTap: () => _play(s, list),
        child: SizedBox(width: 140, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _art(s, 140, 20),
          const SizedBox(height: 8),
          _meta(s),
        ])),
      );

  Widget _hList(List<Map<String, dynamic>> list) {
    if (list.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 200,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        itemCount: list.length.clamp(0, 24),
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, i) => _songCard(list[i], list),
      ),
    );
  }


  Widget _homeEmptyState() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 54, 18, 40),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [Color(0xff292126), Color(0xff151518)],
          ),
          border: Border.all(color: Colors.white.withOpacity(0.08)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.graphic_eq_rounded, color: Color(0xfffc3c44), size: 30),
          const SizedBox(height: 18),
          Text(t('Tu música empieza aquí', 'Your music starts here'),
            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(
            _loadError != null
              ? t('No se pudo cargar el catálogo. Comprueba tu conexión e inténtalo de nuevo.', 'The catalog could not be loaded. Check your connection and try again.')
              : t('Todavía no hay canciones para mostrar. Activa YouTube Music o SoundCloud en Ajustes, o vuelve cuando haya canciones en el catálogo de Nali.', 'There are no tracks to show yet. Enable YouTube Music or SoundCloud in Settings, or return when Nali has catalog tracks.'),
            style: TextStyle(color: Colors.white.withOpacity(0.58), height: 1.45, fontSize: 13),
          ),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(t('Actualizar Home', 'Refresh Home')),
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white24)),
          ),
        ]),
      ),
    );
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _spotCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: SettingsService.instance,
      builder: (context, _) {
        // Shared custom background (GIF-stable) + content on top.
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: Stack(
            fit: StackFit.expand,
            children: [
              const CustomAppBackground(),
              _loading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xfffc3c44)))
          : RefreshIndicator(
              color: const Color(0xfffc3c44),
              onRefresh: _load,
              child: CustomScrollView(
                controller: _scrollCtrl,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: CompactHeader(
                      collapsed: _collapsed,
                      title: t('Inicio', 'Home'),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_recent.isNotEmpty) ...[
                          if (DjService.instance.placement == 'home') _RadioHomeCard(),
                          _quickGrid(),
                        ],
                        if (_similar().isNotEmpty) ...[
                          _sectionTitle(t('Porque escuchas a ${_recent.first['artist'] ?? ''}', 'Because you listen to ${_recent.first['artist'] ?? ''}')),
                          _spotlight(_similar()),
                        ],
                        if (_forYou.isNotEmpty) ...[
                          _sectionTitle(t('Para ti', 'Made for you')),
                          _hList(_forYou),
                        ],
                        if (_tops.isNotEmpty) ...[
                          _sectionTitle(t('Tops globales', 'Global tops')),
                          WeeklyTop(songs: _tops),
                        ],
                        if (_discover.isNotEmpty || _catalog.isNotEmpty) ...[
                          _sectionTitle(t('Explorar', 'Explore')),
                          _hList(() {
                            final used = {..._forYou.map(_songKey), ..._similar().map(_songKey)};
                            return _dedup([..._discover, ..._catalog])
                                .where((s) => !used.contains(_songKey(s)))
                                .toList();
                          }()),
                        ],
                        if (_catalog.isEmpty && _discover.isEmpty && _recent.isEmpty)
                          _homeEmptyState(),
                        const SizedBox(height: 22),
                        _sectionTitle(t('Artistas que sigues', 'Artists you follow')),
                        if (_followedArtists.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: Text(
                              t(
                                'Sigue artistas desde el player para verlos aquí.',
                                'Follow artists from the player to see them here.',
                              ),
                              style: TextStyle(
                                  color: Colors.white.withOpacity(0.45),
                                  fontSize: 13),
                            ),
                          )
                        else
                          SizedBox(
                            height: 110,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                              itemCount: _followedArtists.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 14),
                              itemBuilder: (_, i) {
                                final a = _followedArtists[i];
                                final name =
                                    (a['artist_name'] ?? a['name'] ?? '')
                                        .toString();
                                final storedImg =
                                    (a['artist_image'] ?? a['image_url'] ?? '')
                                        .toString();
                                return GestureDetector(
                                  onTap: () {
                                    if (name.isEmpty) return;
                                    Navigator.of(context).pushNamed(
                                      '/artist',
                                      arguments: {
                                        'name': name,
                                        if (storedImg.startsWith('http'))
                                          'image_url': storedImg,
                                      },
                                    );
                                  },
                                  child: SizedBox(
                                    width: 80,
                                    child: Column(
                                      children: [
                                        _FollowedArtistAvatar(
                                          name: name,
                                          storedImage: storedImg,
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                              color: Colors.white, fontSize: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        // Bottom padding for mini player + nav
                        const SizedBox(height: 140),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ],
          ),
        );
      },
    );
  }
}

/// Resolves artist image via Deezer when the follow row has no stored photo.
class _FollowedArtistAvatar extends StatefulWidget {
  final String name;
  final String storedImage;
  const _FollowedArtistAvatar({required this.name, required this.storedImage});

  @override
  State<_FollowedArtistAvatar> createState() => _FollowedArtistAvatarState();
}

class _FollowedArtistAvatarState extends State<_FollowedArtistAvatar> {
  String? _resolved;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve() async {
    if (widget.storedImage.startsWith('http')) {
      _resolved = widget.storedImage;
      return;
    }
    final img = await ArtistImageService.imageFor(widget.name);
    if (mounted && img != null) setState(() => _resolved = img);
  }

  @override
  Widget build(BuildContext context) {
    final img = _resolved ??
        (widget.storedImage.startsWith('http') ? widget.storedImage : null);
    return CircleAvatar(
      radius: 36,
      backgroundColor: Colors.white12,
      backgroundImage: img != null ? NetworkImage(img) : null,
      child: img == null
          ? const Icon(Icons.person, color: Colors.white38)
          : null,
    );
  }
}


class _RadioHomeCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final name = DjService.instance.displayName;
    final accent = Color(DjService.instance.accentColor);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DjPlayerPage()),
            );
          },
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: LinearGradient(
                colors: [
                  accent.withOpacity(0.28),
                  const Color(0xFF1A1A1E),
                ],
              ),
              border: Border.all(color: accent.withOpacity(0.45)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: accent.withOpacity(0.25),
                    ),
                    child: Icon(Icons.radio_rounded, color: accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 15)),
                        Text(
                          SettingsService.instance.locale == 'en'
                              ? 'Voice radio · tap to open'
                              : 'Radio con voz · toca para abrir',
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.play_arrow_rounded, color: accent, size: 28),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}


