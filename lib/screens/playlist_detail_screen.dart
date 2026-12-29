import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/nali_links.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/playlist_store.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/liquid_sheet.dart';

const _accent = Color(0xfffc3c44);

/// Portada desde URL o archivo local, con marcador si no hay.
Widget playlistCover(Object? cover, double size, {double radius = 8}) {
  final value = cover?.toString() ?? '';
  final ph = ColoredBox(
    color: const Color(0xff2c2c2e),
    child: Icon(Icons.music_note_rounded, color: Colors.white24, size: size * .4),
  );
  Widget image = ph;
  if (value.startsWith('http')) {
    image = Image.network(value,
        fit: BoxFit.cover,
        cacheWidth: (size * 3).round(),
        errorBuilder: (_, __, ___) => ph);
  } else if (value.isNotEmpty && !kIsWeb) {
    image = Image.file(File(value), fit: BoxFit.cover, errorBuilder: (_, __, ___) => ph);
  }
  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: SizedBox.square(dimension: size, child: image),
  );
}

class PlaylistDetailScreen extends StatefulWidget {
  final Map<String, dynamic> playlist;
  const PlaylistDetailScreen({super.key, required this.playlist});

  @override
  State<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends State<PlaylistDetailScreen> {
  late final Map<String, dynamic> _playlist = Map<String, dynamic>.from(widget.playlist);
  List<Map<String, dynamic>> _songs = [];
  bool _loading = true;
  bool _embedded = false;
  bool _owner = false;
  String _sort = SettingsService.instance.playlistDefaultSort;
  Future<void> _saving = Future.value();

  String t(String es, String en) => SettingsService.instance.locale == 'en' ? en : es;
  String get _id => '${_playlist['id'] ?? ''}';
  String get _name => '${_playlist['name'] ?? 'Playlist'}';
  bool get _isPublic => _playlist['is_public'] == true;

  List<Map<String, dynamic>> get _visible {
    if (_sort == 'title' || _sort == 'artist') {
      return [..._songs]..sort((a, b) =>
          '${a[_sort] ?? ''}'.toLowerCase().compareTo('${b[_sort] ?? ''}'.toLowerCase()));
    }
    return _sort == 'recent' ? _songs.reversed.toList() : _songs;
  }

  bool get _canReorder => _owner && _sort == 'manual';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await _resolveOwner();
    await _load();
  }

  Future<void> _resolveOwner() async {
    final uid = SupabaseService.currentUser?.id;
    var owner = _playlist['local_import'] == true;
    var ownerId = _playlist['user_id']?.toString();
    if (ownerId == null && uid != null) {
      try {
        final row = await SupabaseService.kokoro
            .from('playlists').select('user_id').eq('id', _id).maybeSingle();
        ownerId = row?['user_id']?.toString();
      } catch (_) {}
    }
    owner = owner || (uid != null && uid == ownerId);
    if (mounted) setState(() => _owner = owner);
  }

  Future<void> _load() async {
    var out = <Map<String, dynamic>>[];
    var embedded = false;
    try {
      final tracks = _playlist['tracks'] ?? _playlist['tracks_json'];
      if (tracks is List && tracks.isNotEmpty) {
        embedded = true;
        out = tracks
            .map((e) => Map<String, dynamic>.from(e as Map))
            .where((e) => e['missing'] != true)
            .toList();
      } else {
        final rows = await SupabaseService.kokoro
            .from('playlist_songs')
            .select()
            .eq('playlist_id', _id)
            .order('position', ascending: true);
        for (final r in List<Map<String, dynamic>>.from(rows)) {
          Map<String, dynamic>? song;
          final sid = '${r['song_id'] ?? ''}';
          if ('${r['title'] ?? ''}'.isEmpty && sid.isNotEmpty) {
            try {
              song = await SupabaseService.ukiyo.from('songs').select().eq('id', sid).maybeSingle();
            } catch (_) {}
          }
          out.add({
            ...r,
            if (song != null) ...song,
            if (song != null) 'audio_url': song['audio_url'] ?? song['stream_url'] ?? r['stream_url'],
            '_row_id': r['id'],
          });
        }
      }
    } catch (e) {
      _toast('${t('No se pudo cargar', 'Could not load')}: $e');
    }
    if (mounted) {
      setState(() {
        _songs = out;
        _embedded = embedded;
        _loading = false;
      });
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      _toast('$e');
    }
    if (mounted) setState(() {});
  }

  void _onReorder(int from, int to) {
    setState(() {
      if (to > from) to -= 1;
      _songs.insert(to, _songs.removeAt(from));
    });
    HapticFeedback.selectionClick();
    // Los guardados van en cola para que dos arrastres seguidos no se pisen.
    final snapshot = [..._songs];
    _saving = _saving.then((_) async {
      try {
        await PlaylistStore.saveOrder(_playlist, snapshot, _embedded);
      } catch (e) {
        _toast('$e');
        await _load();
      }
    });
  }

  Future<void> _play({int index = 0, bool shuffle = false}) async {
    final list = _visible;
    if (list.isEmpty) return;
    HapticFeedback.mediumImpact();
    await PlayerController.instance.playPlaylist(list, startIndex: index, shuffle: shuffle);
    if (mounted) Navigator.pushNamed(context, '/player', arguments: list[index]);
  }

  Future<void> _remove(Map<String, dynamic> song) => _guard(() async {
        if (_embedded) {
          final next = [..._songs]..remove(song);
          await PlaylistStore.saveOrder(_playlist, next, true);
          _songs = next;
          return;
        }
        final q = SupabaseService.kokoro.from('playlist_songs').delete().eq('playlist_id', _id);
        song['_row_id'] != null
            ? await q.eq('id', song['_row_id'])
            : await q.eq('song_id', song['song_id']);
        _songs.remove(song);
      });

  Future<void> _rename() async {
    final controller = TextEditingController(text: _name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xff1c1c1e),
        title: Text(t('Nombre', 'Name'), style: const TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('Cancelar', 'Cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: Text(t('Guardar', 'Save'))),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await _guard(() => PlaylistStore.update(_playlist, {'name': name}));
  }

  Future<void> _changeCover() => _guard(() async {
        await PlaylistStore.changeCover(_playlist);
      });

  void _menu(GlobalKey anchor) {
    showLiquidDropMenu<void>(context: context, anchorKey: anchor, items: [
      if (_owner) ...[
        LiquidMenuItem(icon: Icons.photo_outlined, label: t('Cambiar portada', 'Change cover'), onTap: _changeCover),
        LiquidMenuItem(icon: Icons.edit_outlined, label: t('Cambiar nombre', 'Rename'), onTap: _rename),
        LiquidMenuItem(
            icon: _isPublic ? Icons.lock_outline : Icons.public,
            label: _isPublic ? t('Hacer privada', 'Make private') : t('Hacer pública', 'Make public'),
            onTap: () => _guard(() => PlaylistStore.update(_playlist, {'is_public': !_isPublic}))),
      ],
      LiquidMenuItem(
          icon: Icons.ios_share,
          label: t('Compartir', 'Share'),
          onTap: () => NaliLinks.share(_name, NaliLinks.playlist(_id),
              description: t('Escucha mi playlist en Nali', 'Listen to my playlist on Nali'))),
      for (final o in [
        ('manual', t('Orden manual', 'Manual order')),
        ('title', t('Por título', 'By title')),
        ('artist', t('Por artista', 'By artist')),
        ('recent', t('Recientes', 'Recent')),
      ])
        LiquidMenuItem(
            icon: _sort == o.$1 ? Icons.check_rounded : Icons.swap_vert_rounded,
            label: o.$2,
            dividerBefore: o.$1 == 'manual',
            onTap: () => setState(() => _sort = o.$1)),
    ]);
  }

  void _songMenu(Map<String, dynamic> song) {
    showLiquidSheet<void>(
      context: context,
      child: Builder(
        builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: playlistCover(song['cover_url'], 44),
            title: Text('${song['title'] ?? ''}', style: const TextStyle(color: Colors.white)),
            subtitle: Text('${song['artist'] ?? ''}', style: const TextStyle(color: Colors.white54)),
          ),
          const Divider(height: 1, color: Colors.white12),
          ListTile(
            leading: const Icon(Icons.play_arrow_rounded, color: Colors.white),
            title: Text(t('Reproducir', 'Play'), style: const TextStyle(color: Colors.white)),
            onTap: () {
              Navigator.pop(ctx);
              _play(index: _visible.indexOf(song));
            },
          ),
          if (_owner)
            ListTile(
              leading: const Icon(Icons.delete_outline, color: _accent),
              title: Text(t('Quitar de la playlist', 'Remove from playlist'),
                  style: const TextStyle(color: _accent)),
              onTap: () {
                Navigator.pop(ctx);
                _remove(song);
              },
            ),
        ]),
      ),
    );
  }

  Future<void> _addSongs() async {
    var results = <Map<String, dynamic>>[];
    var started = false;
    var request = 0;
    final added = <String>{};
    await showLiquidSheet<void>(
      context: context,
      maxHeightFactor: .75,
      child: StatefulBuilder(builder: (ctx, setSheet) {
        Future<void> search(String q) async {
          final mine = ++request;
          final clean = q.replaceAll(RegExp(r'[,()%]'), ' ').trim();
          try {
            final res = clean.isEmpty
                ? await SupabaseService.getSongs(limit: 30)
                : List<Map<String, dynamic>>.from(await SupabaseService.ukiyo
                    .from('songs').select()
                    .or('title.ilike.%$clean%,artist.ilike.%$clean%')
                    .limit(40));
            if (mine == request && ctx.mounted) setSheet(() => results = res);
          } catch (_) {
            if (mine == request && ctx.mounted) setSheet(() => results = []);
          }
        }

        if (!started) {
          started = true;
          search('');
        }
        return SizedBox(
          height: MediaQuery.sizeOf(ctx).height * .7,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                style: const TextStyle(color: Colors.white),
                onChanged: search,
                decoration: InputDecoration(
                  hintText: t('Buscar canciones', 'Search songs'),
                  hintStyle: const TextStyle(color: Colors.white38),
                  prefixIcon: const Icon(Icons.search, color: Colors.white38),
                  filled: true,
                  fillColor: Colors.white10,
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: results.length,
                itemBuilder: (_, i) {
                  final s = results[i];
                  final key = '${s['id']}';
                  return ListTile(
                    leading: playlistCover(s['cover_url'], 44),
                    title: Text('${s['title'] ?? ''}', maxLines: 1, style: const TextStyle(color: Colors.white)),
                    subtitle: Text('${s['artist'] ?? ''}', maxLines: 1, style: const TextStyle(color: Colors.white54)),
                    trailing: Icon(added.contains(key) ? Icons.check_circle : Icons.add_circle_outline, color: _accent),
                    onTap: added.contains(key)
                        ? null
                        : () async {
                            setSheet(() => added.add(key));
                            try {
                              if (_embedded) {
                                final next = [..._songs, Map<String, dynamic>.from(s)];
                                await PlaylistStore.saveOrder(_playlist, next, true);
                                if (mounted) setState(() => _songs = next);
                              } else if (await PlaylistActions.addSong(playlistId: _id, song: s)) {
                                await _load();
                              } else {
                                throw StateError(t('No se pudo añadir', 'Could not add'));
                              }
                            } catch (e) {
                              if (ctx.mounted) setSheet(() => added.remove(key));
                              _toast('$e');
                            }
                          },
                  );
                },
              ),
            ),
          ]),
        );
      }),
    );
  }

  final _menuKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final bg = SettingsService.instance.amoled ? Colors.black : const Color(0xff0b0b0d);
    final songs = _visible;
    final width = MediaQuery.sizeOf(context).width;
    final coverSize = (width * .62).clamp(180.0, 320.0);
    final top = MediaQuery.paddingOf(context).top;
    final cover = _playlist['cover_url'];
    final ambient = !SettingsService.instance.effectiveReduceAnimations &&
        SettingsService.instance.allowExpensiveEffects &&
        '${cover ?? ''}'.startsWith('http');

    return Scaffold(
      backgroundColor: bg,
      body: Stack(children: [
        if (ambient)
          Positioned(
            top: 0, left: 0, right: 0, height: coverSize + 220,
            child: RepaintBoundary(
              child: ShaderMask(
                shaderCallback: (r) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white54, Colors.transparent],
                ).createShader(r),
                blendMode: BlendMode.dstIn,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 60, sigmaY: 60, tileMode: TileMode.clamp),
                  child: Image.network('$cover', fit: BoxFit.cover, cacheWidth: 120),
                ),
              ),
            ),
          ),
        CustomScrollView(
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, top + 64, 20, 12),
                child: Column(children: [
                  GestureDetector(
                    onTap: _owner ? _changeCover : null,
                    child: DecoratedBox(
                      decoration: const BoxDecoration(boxShadow: [
                        BoxShadow(color: Colors.black45, blurRadius: 32, offset: Offset(0, 14)),
                      ]),
                      child: playlistCover(cover, coverSize, radius: 14),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(_name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w700, letterSpacing: -.3)),
                  const SizedBox(height: 4),
                  Text(
                      '${_songs.length} ${t('canciones', 'songs')}${_isPublic ? ', ${t('pública', 'public')}' : ''}',
                      style: const TextStyle(color: Colors.white54, fontSize: 13)),
                  const SizedBox(height: 18),
                  Row(children: [
                    _pill(Icons.play_arrow_rounded, t('Reproducir', 'Play'), () => _play()),
                    const SizedBox(width: 12),
                    _pill(Icons.shuffle_rounded, t('Aleatorio', 'Shuffle'), () => _play(shuffle: true)),
                  ]),
                ]),
              ),
            ),
            if (_loading)
              const SliverToBoxAdapter(
                  child: Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator(color: _accent))))
            else
              SliverReorderableList(
                itemCount: songs.length,
                onReorder: _onReorder,
                onReorderStart: (_) => HapticFeedback.mediumImpact(),
                proxyDecorator: (child, index, animation) => ScaleTransition(
                  scale: animation.drive(Tween(begin: 1.0, end: 1.03)),
                  child: Material(
                    color: const Color(0xff2c2c2e),
                    elevation: 12,
                    borderRadius: BorderRadius.circular(14),
                    child: child,
                  ),
                ),
                itemBuilder: (_, i) {
                  final song = songs[i];
                  final row = _row(song, i);
                  return _canReorder
                      ? ReorderableDelayedDragStartListener(key: ObjectKey(song), index: i, child: row)
                      : KeyedSubtree(key: ObjectKey(song), child: row);
                },
              ),
            if (!_loading && _owner)
              SliverToBoxAdapter(
                child: TextButton.icon(
                  onPressed: _addSongs,
                  icon: const Icon(Icons.add_rounded, color: _accent),
                  label: Text(t('Añadir canciones', 'Add songs'), style: const TextStyle(color: _accent)),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 120)),
          ],
        ),
        Positioned(
          top: top + 8, left: 14, right: 14,
          child: Row(children: [
            _circle(Icons.arrow_back_ios_new_rounded, t('Volver', 'Back'), () => Navigator.maybePop(context)),
            const Spacer(),
            KeyedSubtree(key: _menuKey, child: _circle(Icons.more_horiz_rounded, t('Opciones', 'Options'), () => _menu(_menuKey))),
          ]),
        ),
      ]),
    );
  }

  Widget _row(Map<String, dynamic> song, int i) {
    final s = SettingsService.instance;
    final size = switch (s.playlistListLayout) { 'compact' => 40.0, 'large' => 58.0, _ => 48.0 };
    return InkWell(
      onTap: () => _play(index: i),
      child: Padding(
        padding: const EdgeInsets.only(left: 20),
        child: Row(children: [
          if (s.playlistShowNumbers)
            SizedBox(width: 26, child: Text('${i + 1}', style: const TextStyle(color: Colors.white38, fontSize: 13))),
          playlistCover(song['cover_url'], size, radius: 6),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Colors.white10, width: .6))),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${song['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 15.5)),
                    const SizedBox(height: 2),
                    Text('${song['artist'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white54, fontSize: 13)),
                  ]),
                ),
                IconButton(
                    tooltip: t('Opciones', 'Options'),
                    onPressed: () => _songMenu(song),
                    icon: const Icon(Icons.more_horiz_rounded, color: Colors.white54)),
                if (_canReorder && s.playlistDragHandles)
                  ReorderableDragStartListener(
                    index: i,
                    child: const Padding(
                      padding: EdgeInsets.fromLTRB(6, 10, 16, 10),
                      child: Icon(Icons.drag_handle_rounded, color: Colors.white38),
                    ),
                  )
                else
                  const SizedBox(width: 8),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _pill(IconData icon, String label, VoidCallback onTap) => Expanded(
        child: FilledButton.icon(
          onPressed: onTap,
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white.withOpacity(.10),
            foregroundColor: _accent,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          icon: Icon(icon),
          label: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      );

  Widget _circle(IconData icon, String tip, VoidCallback onTap) => LiquidGlass(
        borderRadius: BorderRadius.circular(22),
        child: IconButton(tooltip: tip, onPressed: onTap, icon: Icon(icon, size: 20, color: Colors.white)),
      );
}

/// Shared helper used by player "Add to playlist" menu.
class PlaylistActions {
  static String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  static Future<bool> addSong({
    required String playlistId,
    required Map<String, dynamic> song,
  }) async {
    try {
      int pos = 0;
      try {
        final rows = await SupabaseService.kokoro
            .from('playlist_songs')
            .select('position')
            .eq('playlist_id', playlistId)
            .order('position', ascending: false)
            .limit(1);
        if (rows is List && rows.isNotEmpty) {
          pos = ((rows.first['position'] as int?) ?? 0) + 1;
        }
      } catch (_) {}

      await SupabaseService.kokoro.from('playlist_songs').insert({
        'playlist_id': playlistId,
        'song_id': song['id']?.toString(),
        'title': song['title']?.toString() ?? '',
        'artist': song['artist']?.toString() ?? '',
        'cover_url': song['cover_url']?.toString(),
        'stream_url': song['audio_url'] ?? song['stream_url'],
        'duration': (song['duration_seconds'] ?? song['duration']) is num
            ? ((song['duration_seconds'] ?? song['duration']) as num).round()
            : null,
        'position': pos,
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> showAddToPlaylistSheet(
    BuildContext context, {
    required Map<String, dynamic> song,
  }) async {
    final uid = SupabaseService.currentUser?.id;
    if (uid == null) return;
    List<Map<String, dynamic>> lists = [];
    try {
      final res = await SupabaseService.kokoro
          .from('playlists')
          .select()
          .eq('user_id', uid)
          .order('created_at', ascending: false);
      lists = List<Map<String, dynamic>>.from(res);
    } catch (_) {}

    if (!context.mounted) return;
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return LiquidGlass(
          blur: 28,
          opacity: 0.14,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          child: lists.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                      t('No tienes playlists. Crea una en Biblioteca.',
                          'No playlists yet. Create one in Library.'),
                      style: const TextStyle(color: Colors.white70)),
                )
              : ListView(
                  shrinkWrap: true,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                      child: Text(t('Añadir a playlist', 'Add to playlist'),
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w700)),
                    ),
                    ...lists.map((pl) {
                      return ListTile(
                        leading:
                            const Icon(Icons.queue_music, color: Colors.white70),
                        title: Text(pl['name'] ?? '',
                            style: const TextStyle(color: Colors.white)),
                        onTap: () async {
                          final ok = await addSong(
                            playlistId: (pl['id'] ?? '').toString(),
                            song: song,
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(ok
                                    ? t('Añadida', 'Added')
                                    : t('Error al añadir (¿tabla playlist_songs?)',
                                        'Add failed (playlist_songs table?)')),
                              ),
                            );
                          }
                        },
                      );
                    }),
                    const SizedBox(height: 16),
                  ],
                ),
        );
      },
    );
  }
}
