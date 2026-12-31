import 'dart:async';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/compact_header.dart';
import 'package:nali/services/unified_search_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/search_history.dart';
import 'package:nali/services/native_player_bridge.dart';
import 'package:nali/services/provider_service.dart';
import 'package:nali/widgets/custom_app_background.dart';
import 'package:nali/screens/profile_view_screen.dart';

class SearchPage extends StatefulWidget {
  SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _searchCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _focus = FocusNode();
  List<Map<String, dynamic>> _results = [];
  List<Map<String, dynamic>> _artists = [];
  List<Map<String, dynamic>> _users = [];
  bool _searching = false;
  bool _collapsed = false;
  String? _status;
  Timer? _debounce;
  Timer? _previewStopTimer;
  final AudioPlayer _previewPlayer = AudioPlayer();
  Timer? _headerCollapseTimer;

  String t(String es, String en) => SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    unawaited(SearchHistory.instance.load());
    // Keep the complete search header visible briefly, then morph it into
    // the profile-avatar control. It stays compact until the page is left.
    _headerCollapseTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _collapsed = true);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _previewStopTimer?.cancel();
    unawaited(_previewPlayer.dispose());
    _headerCollapseTimer?.cancel();
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String q) {
    _debounce?.cancel();
    if (q.trim().length < 2) {
      _request++;
      _searching = false;
      setState(() {
        _results = [];
        _artists = [];
        _users = [];
        _status = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 800), () => _doSearch(q));
  }

  int _request = 0;

  void _submit(String q) {
    _debounce?.cancel();
    unawaited(SearchHistory.instance.add(q));
    _doSearch(q);
  }

  void _useRecent(String q) {
    _searchCtrl.text = q;
    _searchCtrl.selection = TextSelection.collapsed(offset: q.length);
    _focus.unfocus();
    _submit(q);
  }

  void _reset() {
    _debounce?.cancel();
    _request++;
    setState(() {
      _results = [];
      _artists = [];
      _users = [];
      _status = null;
      _searching = false;
    });
  }

  Widget _recents() {
    return AnimatedBuilder(
      animation: Listenable.merge([SearchHistory.instance, SettingsService.instance]),
      builder: (context, _) {
        final items = SearchHistory.instance.items;
        if (items.isEmpty) return const SizedBox.shrink();
        return AnimatedSize(
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutBack,
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(t('Recientes', 'Recent'),
                          style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                    ),
                    TextButton(
                      onPressed: SearchHistory.instance.clear,
                      child: Text(t('Borrar todo', 'Clear all')),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final q in items)
                      InputChip(
                        key: ValueKey(q),
                        label: Text(q, overflow: TextOverflow.ellipsis),
                        labelStyle: const TextStyle(color: Colors.white),
                        backgroundColor: const Color(0xff24222a),
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                        deleteIconColor: Colors.white54,
                        onPressed: () => _useRecent(q),
                        onDeleted: () => SearchHistory.instance.remove(q),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _doSearch(String q) async {
    if (q.trim().isEmpty) return;
    final request = ++_request;
    setState(() {
      _searching = true;
      _status = t('Buscando en tus proveedores…', 'Searching your providers…');
      _results = [];
      _artists = [];
      _users = [];
    });
    try {
      final result = await UnifiedSearchService.instance.search(
        q,
        onStatus: (status) {
          if (mounted && request == _request) setState(() => _status = status);
        },
      );
      if (mounted && request == _request) {
        setState(() {
          _results = result.all;
          _artists = result.artists;
          _users = result.users;
          _status = result.all.isEmpty && result.artists.isEmpty && result.users.isEmpty
              ? t('No hay resultados en los proveedores activados.', 'No results from enabled providers.')
              : null;
        });
      }
    } catch (e) {
      if (mounted && request == _request) {
        setState(() {
          _results = [];
          _artists = [];
          _users = [];
          _status = t('No se pudo completar la búsqueda.', 'Search could not be completed.');
        });
      }
    }
    if (mounted && request == _request) setState(() => _searching = false);
  }

  Future<void> _startPreview(Map<String, dynamic> song) async {
    final provider = (song['provider'] ?? song['source'] ?? '').toString().toLowerCase();
    if (provider != 'apple_music' && provider != 'apple' && provider != 'deezer') return;
    if (!ProviderService.instance.isEnabled(provider)) return;
    final url = (song['audio_url'] ?? song['stream_url'] ?? '').toString();
    if (!url.startsWith('https://')) return;
    _previewStopTimer?.cancel();
    try {
      await _previewPlayer.stop();
      await _previewPlayer.play(UrlSource(url));
      _previewStopTimer = Timer(const Duration(seconds: 30), _stopPreview);
    } catch (error) {
      debugPrint('Catalog preview error: $error');
    }
  }

  void _stopPreview() {
    _previewStopTimer?.cancel();
    _previewStopTimer = null;
    unawaited(_previewPlayer.stop());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: CompactHeader(
        title: t('Buscar', 'Search'),
        collapsed: _collapsed,
        avatarOnlyWhenCollapsed: true,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          const Positioned.fill(child: CustomAppBackground()),
          AnimatedPadding(
            duration: const Duration(milliseconds: 560),
            curve: Curves.easeInOutCubic,
            // Compacto: el buscador sube a la fila del avatar, bajo la barra del sistema.
            padding: EdgeInsets.only(
                top: MediaQuery.paddingOf(context).top + (_collapsed ? -2 : 64)),
            child: Column(
        children: [
          AnimatedPadding(
            duration: const Duration(milliseconds: 560),
            curve: Curves.easeInOutCubic,
            // 70 = margen (12) + avatar (48) + separación (10).
            padding: EdgeInsets.fromLTRB(16, 6, _collapsed ? 70 : 16, 8),
            child: LiquidGlass(
              blur: 22,
              opacity: 0.10,
              borderRadius: BorderRadius.circular(16),
              borderWidth: 0.7,
              enableSpecular: true,
              child: TextField(
                controller: _searchCtrl,
                focusNode: _focus,
                style: const TextStyle(color: Colors.white, fontSize: 16),
                cursorColor: const Color(0xfffc3c44),
                textInputAction: TextInputAction.search,
                onChanged: (v) {
                  setState(() {});
                  _onChanged(v);
                },
                onSubmitted: _submit,
                decoration: InputDecoration(
                  hintText: t('Canción, artista o link de YouTube…', 'Song, artist or YouTube link…'),
                  hintStyle: TextStyle(color: Colors.white.withOpacity(0.35)),
                  prefixIcon: Icon(Icons.search, color: Colors.white.withOpacity(0.5)),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, color: Colors.white54, size: 20),
                          onPressed: () {
                            _searchCtrl.clear();
                            _reset();
                          },
                        )
                      : null,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
                ),
              ),
            ),
          ),
          if (_status != null) Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
            child: Align(alignment: Alignment.centerLeft, child: Text(_status!, style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 12))),
          ),
          if (_searchCtrl.text.isEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(child: _recents()),
            ),
          Expanded(
            child: _searching && _results.isEmpty && _artists.isEmpty && _users.isEmpty
                ? Center(
                    child: Text(
                      t('Buscando en el catálogo…', 'Searching catalog…'),
                      style: TextStyle(color: Colors.white.withOpacity(0.4)),
                    ),
                  )
                : _results.isEmpty && _artists.isEmpty && _users.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 76,
                                height: 76,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withOpacity(.055),
                                  border: Border.all(color: Colors.white.withOpacity(.12)),
                                  boxShadow: [BoxShadow(color: const Color(0xfffc3c44).withOpacity(.10), blurRadius: 28, spreadRadius: 2)],
                                ),
                                child: Icon(Icons.graphic_eq_rounded, size: 31, color: Colors.white.withOpacity(.72)),
                              ),
                              const SizedBox(height: 18),
                              Text(t('Encuentra tu próximo sonido', 'Find your next sound'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                              const SizedBox(height: 8),
                              Text(
                                t('Busca canciones, artistas y perfiles. Nali consultará Supabase y los proveedores que tengas activados.', 'Search songs, artists and profiles. Nali checks Supabase and the providers you have enabled.'),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.white.withOpacity(.48), height: 1.45, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 120),
                        itemCount: _artists.length + _users.length + _results.length,
                        itemBuilder: (ctx, i) {
                          if (i < _artists.length) {
                            final artist = _artists[i];
                            final image = (artist['image_url'] ?? '').toString();
                            return ListTile(
                              leading: ClipOval(child: image.startsWith('http')
                                ? Image.network(image, width: 50, height: 50, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _searchPlaceholder())
                                : _searchPlaceholder()),
                              title: Text((artist['name'] ?? artist['title'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                              onTap: () => Navigator.pushNamed(context, '/artist', arguments: {
                                'name': artist['name'] ?? artist['title'], 'id': artist['id'], 'provider': 'deezer',
                                'image_url': artist['image_url'], 'fans': artist['fans'], 'album_count': artist['album_count'],
                              }),
                            );
                          }
                          final userIndex = i - _artists.length;
                          if (userIndex < _users.length) {
                            final user = _users[userIndex];
                            final avatar = (user['avatar_url'] ?? '').toString();
                            return ListTile(
                              leading: ClipOval(child: avatar.startsWith('http')
                                ? Image.network(avatar, width: 50, height: 50, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _searchPlaceholder())
                                : _searchPlaceholder()),
                              title: Text((user['display_name'] ?? user['username'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                              subtitle: Text('@${user['username'] ?? ''}', style: const TextStyle(color: Colors.white54)),
                              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileViewScreen(userId: user['id']?.toString()))),
                            );
                          }
                          final songIndex = i - _artists.length - _users.length;
                          final s = _results[songIndex];
                          final cover = s['cover_url'];
                          final provider = (s['provider'] ?? s['source'] ?? 'supabase').toString();
                          return GestureDetector(
                            onLongPressStart: (_) { _startPreview(s); },
                            onLongPressEnd: (_) => _stopPreview(),
                            onSecondaryTap: () { _startPreview(s); },
                            child: ListTile(
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: cover != null
                                  ? Image.network(cover.toString(), width: 50, height: 50, fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) =>
                                          Container(width: 50, height: 50, color: Colors.white12))
                                  : Container(width: 50, height: 50, color: Colors.white12,
                                      child: const Icon(Icons.music_note, color: Colors.white24)),
                            ),
                            title: Text(s['title'] ?? '',
                                maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              '${s['artist'] ?? ''} · ${provider == 'youtube_music' ? 'YouTube Music' : provider == 'soundcloud' ? 'SoundCloud' : provider == 'apple_music' ? 'Apple Music · preview' : provider == 'deezer' ? 'Deezer · preview' : provider == 'internet_archive' ? 'Internet Archive · libre' : provider == 'spotify' ? 'Spotify · abrir' : provider.startsWith('custom:') ? 'Proveedor personalizado' : provider == 'supabase' ? 'Nali' : provider}',
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: Colors.white.withOpacity(0.55))),
                            onTap: () async {
                              if ((provider == 'apple_music' || provider == 'apple') &&
                                      !ProviderService.instance.appleMusicTapPreviewEnabled ||
                                  provider == 'deezer' &&
                                      !ProviderService.instance.deezerTapPreviewEnabled) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                  content: Text(t(
                                    'El avance al tocar está desactivado para este proveedor. Puedes cambiarlo en Settings → Proveedores.',
                                    'Tap-to-preview is disabled for this provider. Change it in Settings → Providers.',
                                  )),
                                ));
                                return;
                              }
                              final stream = (s['audio_url'] ?? s['stream_url'] ?? '').toString();
                              if ((provider == 'soundcloud' || provider == 'spotify') && stream.isEmpty) {
                                final permalink = Uri.tryParse((s['permalink_url'] ?? '').toString());
                                if (permalink != null && permalink.scheme == 'https') {
                                  await launchUrl(permalink, mode: LaunchMode.externalApplication);
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                    content: Text(provider == 'spotify' ? t('Spotify no devolvió un enlace para abrir.', 'Spotify did not return a link to open.') : t('SoundCloud no devolvió un enlace oficial reproducible.', 'SoundCloud did not return an official playable link.')),
                                  ));
                                }
                                return;
                              }
                              if (stream.isEmpty && provider != 'youtube_music') {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                  content: Text(t('Esta pista no tiene un stream disponible.', 'This track has no available stream.')),
                                ));
                                return;
                              }
                              if (!NativePlayerBridge.instance.supported) {
                                await PlayerController.instance.playPlaylist(_results, startIndex: songIndex);
                              }
                              if (!context.mounted) return;
                              Navigator.pushNamed(context, '/player', arguments: s);
                            },
                          ),
                          );
                        },
                      ),
          ),
        ],
      ),
          ),
        ],
      ),
    );
  }

  Widget _searchPlaceholder() => Container(width: 50, height: 50, color: Colors.white10, alignment: Alignment.center, child: const Icon(Icons.person_outline_rounded, color: Colors.white38));

}
