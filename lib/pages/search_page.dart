import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/services/unified_search_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/native_player_bridge.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/widgets/custom_app_background.dart';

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
  List<String> _history = [];
  bool _searching = false;
  bool _collapsed = false;
  String? _status;
  Timer? _debounce;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(() {
      final c = _scrollCtrl.offset > 40;
      if (c != _collapsed) setState(() => _collapsed = c);
    });
    _loadHistory();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    if (!SettingsService.instance.searchHistory) return;
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList('nali_local_search_history') ?? const [];
    if (mounted) setState(() => _history = saved);
  }

  Future<void> _rememberSearch(String query) async {
    if (!SettingsService.instance.searchHistory) return;
    final q = query.trim();
    if (q.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final rows = prefs.getStringList('nali_local_search_history') ?? <String>[];
    rows.removeWhere((e) => e.toLowerCase() == q.toLowerCase());
    rows.insert(0, q);
    final limited = rows.take(15).toList();
    await prefs.setStringList('nali_local_search_history', limited);
    if (mounted) setState(() => _history = limited);
  }

  Future<void> _clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('nali_local_search_history');
    if (mounted) setState(() => _history = []);
  }

  void _onChanged(String q) {
    _debounce?.cancel();
    if (q.trim().length < 3) {
      setState(() {
        _results = [];
        _artists = [];
        _status = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 650), () => _doSearch(q));
  }

  Future<void> _doSearch(String q) async {
    if (q.trim().isEmpty) return;
    final query = q.trim();
    await _rememberSearch(query);
    if (!mounted) return;
    setState(() {
      _searching = true;
      _status = t('Buscando en tus proveedores…', 'Searching your providers…');
      _results = [];
      _artists = [];
    });
    try {
      final values = await Future.wait([
        UnifiedSearchService.instance.search(query, onStatus: (status) {
          if (mounted) setState(() => _status = status);
        }),
        SupabaseService.searchArtists(query, limit: 10).catchError((_) => <Map<String, dynamic>>[]),
      ]);
      if (mounted) {
        final result = values[0] as UnifiedSearchResult;
        final artists = values[1] as List<Map<String, dynamic>>;
        setState(() {
          _results = result.all;
          _artists = artists;
          _status = result.all.isEmpty && artists.isEmpty
              ? t('No hay resultados en los proveedores activados.', 'No results from enabled providers.')
              : null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _results = [];
          _artists = [];
          _status = t('No se pudo completar la búsqueda.', 'Search could not be completed.');
        });
      }
    }
    if (mounted) setState(() => _searching = false);
  }

  void _selectHistory(String query) {
    _searchCtrl.text = query;
    _searchCtrl.selection = TextSelection.collapsed(offset: query.length);
    _doSearch(query);
  }

  @override
  Widget build(BuildContext context) {
    final showHistory = _searchCtrl.text.trim().isEmpty &&
        SettingsService.instance.searchHistory && _history.isNotEmpty;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: _SearchAnimatedHeader(
        title: t('Buscar', 'Search'),
        collapsed: _collapsed,
        onNotifications: () => Navigator.pushNamed(context, '/notifications'),
        onSettings: () => Navigator.pushNamed(context, '/settings'),
        onProfile: () => Navigator.pushNamed(context, '/profile_edit'),
        t: t,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          const CustomAppBackground(scrimOpacity: 0.42),
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: LiquidGlass(
                  blur: 24,
                  opacity: 0.15,
                  borderRadius: BorderRadius.circular(17),
                  borderWidth: 0.8,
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
                    onSubmitted: _doSearch,
                    decoration: InputDecoration(
                      hintText: t('Canción, artista o link de YouTube…', 'Song, artist or YouTube link…'),
                      hintStyle: TextStyle(color: Colors.white.withOpacity(0.52)),
                      prefixIcon: Icon(Icons.search, color: Colors.white.withOpacity(0.78)),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, color: Colors.white70, size: 20),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() {
                                  _results = [];
                                  _artists = [];
                                  _status = null;
                                });
                              },
                            )
                          : null,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 15),
                    ),
                  ),
                ),
              ),
              if (_status != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(_status!, style: TextStyle(color: Colors.white.withOpacity(0.72), fontSize: 12)),
                  ),
                ),
              Expanded(
                child: _searching && _results.isEmpty && _artists.isEmpty
                    ? Center(child: Text(t('Buscando en el catálogo…', 'Searching catalog…'), style: const TextStyle(color: Colors.white70)))
                    : showHistory
                        ? _historyView()
                        : _results.isEmpty && _artists.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    t('Busca canciones o artistas en tu catálogo y proveedores activados.', 'Search songs or artists in your catalog and enabled providers.'),
                                    style: TextStyle(color: Colors.white.withOpacity(0.62), height: 1.4),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              )
                            : ListView(
                                controller: _scrollCtrl,
                                padding: const EdgeInsets.fromLTRB(12, 4, 12, 120),
                                children: [
                                  if (_artists.isNotEmpty) ...[
                                    _sectionHeader(t('Artistas', 'Artists')),
                                    for (final artist in _artists) _artistTile(artist),
                                  ],
                                  if (_results.isNotEmpty) ...[
                                    _sectionHeader(t('Canciones', 'Songs')),
                                    for (var i = 0; i < _results.length; i++)
                                      _songTile(_results[i], i),
                                  ],
                                ],
                              ),
              ),
            ],
          ),
        ],
      ),
      ),
    );
  }

  Widget _historyView() => ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: [
          Row(
            children: [
              Expanded(child: _sectionHeader(t('Búsquedas recientes', 'Recent searches'))),
              TextButton(onPressed: _clearHistory, child: Text(t('Borrar', 'Clear'), style: const TextStyle(color: Colors.white70))),
            ],
          ),
          for (final query in _history)
            LiquidGlass(
              borderRadius: BorderRadius.circular(13),
              opacity: 0.12,
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.history_rounded, color: Colors.white70),
                title: Text(query, style: const TextStyle(color: Colors.white)),
                trailing: const Icon(Icons.north_west_rounded, color: Colors.white38, size: 18),
                onTap: () => _selectHistory(query),
              ),
            ),
        ],
      );

  Widget _sectionHeader(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 12, 6, 8),
        child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
      );

  Widget _artistTile(Map<String, dynamic> artist) {
    final name = (artist['name'] ?? '').toString();
    final image = artist['image_url']?.toString();
    return LiquidGlass(
      borderRadius: BorderRadius.circular(14),
      opacity: 0.12,
      margin: const EdgeInsets.only(bottom: 7),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: Colors.white12,
          backgroundImage: image != null && image.isNotEmpty ? NetworkImage(image) : null,
          child: image == null || image.isEmpty ? const Icon(Icons.person_outline, color: Colors.white70) : null,
        ),
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        subtitle: Text(t('Artista', 'Artist'), style: const TextStyle(color: Colors.white60, fontSize: 12)),
        trailing: const Icon(Icons.chevron_right, color: Colors.white54),
        onTap: () => Navigator.pushNamed(context, '/artist', arguments: artist),
      ),
    );
  }

  Widget _songTile(Map<String, dynamic> s, int index) {
    final cover = s['cover_url'];
    final provider = (s['provider'] ?? s['source'] ?? 'supabase').toString();
    return LiquidGlass(
      borderRadius: BorderRadius.circular(13),
      opacity: 0.10,
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: cover != null
              ? Image.network(cover.toString(), width: 48, height: 48, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(width: 48, height: 48, color: Colors.white12))
              : Container(width: 48, height: 48, color: Colors.white12, child: const Icon(Icons.music_note, color: Colors.white54)),
        ),
        title: Text((s['title'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        subtitle: Text(
          '${s['artist'] ?? ''} · ${provider == 'youtube_music' ? 'YouTube Music' : provider == 'soundcloud' ? 'SoundCloud' : provider == 'apple_music' ? 'Apple Music · preview' : provider == 'deezer' ? 'Deezer · preview' : provider == 'internet_archive' ? 'Internet Archive · libre' : provider == 'spotify' ? 'Spotify · abrir' : provider.startsWith('custom:') ? 'Proveedor personalizado' : provider == 'supabase' ? 'Nali' : provider}',
          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 12)),
        onTap: () async {
          final stream = (s['audio_url'] ?? s['stream_url'] ?? '').toString();
          if ((provider == 'soundcloud' || provider == 'spotify') && stream.isEmpty) {
            final permalink = Uri.tryParse((s['permalink_url'] ?? '').toString());
            if (permalink != null && permalink.scheme == 'https') {
              await launchUrl(permalink, mode: LaunchMode.externalApplication);
            } else {
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('No se devolvió un enlace oficial para abrir.', 'No official link was returned.'))));
            }
            return;
          }
          if (stream.isEmpty && provider != 'youtube_music') {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('Esta pista no tiene un stream disponible.', 'This track has no available stream.'))));
            return;
          }
          if (NativePlayerBridge.instance.supported) {
            await NativePlayerBridge.instance.invoke<bool>('playQueue', {
              'songs': _results.map(NativePlayerBridge.safeSong).toList(),
              'startIndex': index,
            });
            if (!mounted) return;
            await NativePlayerBridge.instance.invoke<bool>('openNativePlayer');
            return;
          }
          await PlayerController.instance.playPlaylist(_results, startIndex: index);
          if (!mounted) return;
          Navigator.pushNamed(context, '/player', arguments: s);
        },
      ),
    );
  }
}

class _SearchAnimatedHeader extends StatefulWidget implements PreferredSizeWidget {
  final String title;
  final bool collapsed;
  final VoidCallback onNotifications;
  final VoidCallback onSettings;
  final VoidCallback onProfile;
  final String Function(String, String) t;

  const _SearchAnimatedHeader({
    required this.title,
    required this.collapsed,
    required this.onNotifications,
    required this.onSettings,
    required this.onProfile,
    required this.t,
  });

  @override
  State<_SearchAnimatedHeader> createState() => _SearchAnimatedHeaderState();

  @override
  Size get preferredSize => const Size.fromHeight(64);
}

class _SearchAnimatedHeaderState extends State<_SearchAnimatedHeader> {
  bool _compact = false;
  bool _menuOpen = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _compact = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 3, 12, 4),
            child: LiquidGlass(
              borderRadius: BorderRadius.circular(18),
              opacity: 0.16,
              blur: 24,
              borderWidth: 0.7,
              child: SizedBox(
                height: 54,
                child: Row(
                  children: [
                    if (!_compact || _menuOpen) ...[
                      const SizedBox(width: 14),
                      Expanded(child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 220),
                        opacity: 1,
                        child: Text(widget.title, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                      )),
                      IconButton(onPressed: widget.onNotifications, icon: const Icon(Icons.notifications_none_rounded, color: Colors.white70)),
                      IconButton(onPressed: widget.onSettings, icon: const Icon(Icons.settings_outlined, color: Colors.white70)),
                    ] else
                      const Spacer(),
                    IconButton(
                      onPressed: () {
                        if (_compact) {
                          setState(() => _menuOpen = !_menuOpen);
                        } else {
                          widget.onProfile();
                        }
                      },
                      icon: FutureBuilder<Map<String, dynamic>?>(
                        future: SupabaseService.getProfile(),
                        builder: (context, snapshot) {
                          final avatar = snapshot.data?['avatar_url']?.toString();
                          return CircleAvatar(
                            radius: 15,
                            backgroundColor: Colors.white.withOpacity(0.14),
                            backgroundImage: avatar != null && avatar.isNotEmpty ? NetworkImage(avatar) : null,
                            child: avatar == null || avatar.isEmpty
                                ? const Icon(Icons.person_outline_rounded, color: Colors.white, size: 19)
                                : null,
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
            ),
          ),
          if (_compact && _menuOpen)
            Positioned(
              top: 62,
              right: 12,
              width: 228,
              child: Material(
                color: Colors.transparent,
                child: LiquidGlass(
                  borderRadius: BorderRadius.circular(18),
                  opacity: 0.24,
                  blur: 30,
                  borderWidth: 0.8,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(dense: true, title: Text(widget.title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
                      ListTile(dense: true, leading: const Icon(Icons.notifications_none, color: Colors.white70), title: Text(widget.t('Notificaciones', 'Notifications'), style: const TextStyle(color: Colors.white)), onTap: () { setState(() => _menuOpen = false); widget.onNotifications(); }),
                      ListTile(dense: true, leading: const Icon(Icons.settings_outlined, color: Colors.white70), title: Text(widget.t('Ajustes', 'Settings'), style: const TextStyle(color: Colors.white)), onTap: () { setState(() => _menuOpen = false); widget.onSettings(); }),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
