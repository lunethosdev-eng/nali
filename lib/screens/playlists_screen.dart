import 'dart:typed_data';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nali/services/nali_links.dart';
import 'package:nali/widgets/liquid_sheet.dart';
import 'package:nali/services/playlist_store.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/spotify_web_import_service.dart';
import 'package:nali/screens/playlist_detail_screen.dart';

class PlaylistsScreen extends StatefulWidget {
  const PlaylistsScreen({super.key});

  @override
  State<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends State<PlaylistsScreen> {
  List<Map<String, dynamic>> _playlists = [];
  bool _loading = true;

  String t(String es, String en) => SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final uid = SupabaseService.currentUser?.id;
      if (uid == null) {
        await SpotifyWebImportService.instance.load();
        setState(() {
          _playlists = SpotifyWebImportService.instance.imported
              .map((p) => {
                    'id': p['id'],
                    'name': p['name'],
                    'cover_url': p['cover_url'],
                    'source': 'spotify_web',
                    'track_count': p['track_count'],
                    'tracks': p['tracks'],
                    'local_import': true,
                  })
              .toList();
          _loading = false;
        });
        return;
      }
      List<Map<String, dynamic>> remote = [];
      try {
        final res = await SupabaseService.kokoro
            .from('playlists')
            .select()
            .eq('user_id', uid)
            .order('created_at', ascending: false);
        remote = List<Map<String, dynamic>>.from(res);
      } catch (_) {}

      // Merge Spotify web imports stored locally (even if Supabase mirror failed).
      await SpotifyWebImportService.instance.load();
      // Hydrate tracks from tracks_json when playlist_songs empty
      remote = remote.map((pl) {
        final m = Map<String, dynamic>.from(pl);
        final tj = m['tracks_json'];
        if (tj is List && tj.isNotEmpty && m['tracks'] == null) {
          m['tracks'] = tj;
          m['track_count'] = m['track_count'] ?? tj.length;
        }
        return m;
      }).toList();

      final local = SpotifyWebImportService.instance.imported.map((p) {
        return {
          'id': p['supabase_id'] ?? p['id'],
          'name': p['name'],
          'cover_url': p['cover_url'],
          'source': p['source'] ?? 'spotify_web',
          'track_count': p['track_count'] ?? (p['tracks'] as List?)?.length ?? 0,
          'tracks': p['tracks'],
          'local_import': true,
          'created_at': p['created_at'],
        };
      }).toList();

      // Prefer remote; append local-only (no supabase_id match).
      final remoteIds = remote.map((e) => e['id']?.toString()).toSet();
      final merged = [
        ...remote,
        ...local.where((e) => !remoteIds.contains(e['id']?.toString())),
      ];
      setState(() => _playlists = merged);
    } catch (_) {
      await SpotifyWebImportService.instance.load();
      setState(() => _playlists = SpotifyWebImportService.instance.imported);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _create() async {
    final nameCtrl = TextEditingController();
    XFile? cover;
    Uint8List? preview;
    var saving = false;
    var public = SettingsService.instance.playlistDefaultPrivacy == 'public';
    await showLiquidSheet<void>(
      context: context,
      maxHeightFactor: .85,
      child: StatefulBuilder(builder: (ctx, setModal) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(t('Nueva playlist', 'New playlist'),
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w800)),
            const SizedBox(height: 18),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.6, end: 1),
              duration: const Duration(milliseconds: 700),
              curve: Curves.elasticOut,
              builder: (_, v, child) => Transform.scale(scale: v, child: child),
              child: GestureDetector(
                onTap: () async {
                final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1200, imageQuality: 88);
                if (f == null) return;
                final bytes = await f.readAsBytes();
                if (ctx.mounted) setModal(() { cover = f; preview = bytes; });
              },
              child: AnimatedContainer(
                  duration: const Duration(milliseconds: 450),
                  curve: Curves.easeOutBack,
                  width: preview == null ? 180 : 200,
                  height: preview == null ? 180 : 200,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xfffc3c44), Color(0xff6a2cff)]),
                    boxShadow: const [
                      BoxShadow(
                          color: Color(0x66fc3c44),
                          blurRadius: 36,
                          offset: Offset(0, 14))
                    ],
                    image: preview == null
                        ? null
                        : DecorationImage(
                            image: MemoryImage(preview!), fit: BoxFit.cover),
                  ),
                  child: preview == null
                      ? const Icon(Icons.add_photo_alternate_rounded,
                          color: Colors.white, size: 52)
                      : null,
                ),
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: nameCtrl,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                hintText: t('Nombre de la playlist', 'Playlist name'),
                hintStyle: const TextStyle(color: Colors.white38),
                filled: true,
                fillColor: Colors.white10,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none),
              ),
            ),
            SwitchListTile(
              value: public,
              activeColor: const Color(0xfffc3c44),
              title: Text(t('Playlist pública', 'Public playlist'),
                  style: const TextStyle(color: Colors.white)),
              onChanged: (v) => setModal(() => public = v),
            ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xfffc3c44), padding: const EdgeInsets.symmetric(vertical: 15)),
                onPressed: saving ? null : () async {
                  final name = nameCtrl.text.trim();
                  final uid = SupabaseService.currentUser?.id;
                  if (name.isEmpty) return;
                  if (uid == null) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('Inicia sesión para crear playlists.', 'Sign in to create playlists.'))));
                    Navigator.pop(ctx);
                    return;
                  }
                  setModal(() => saving = true);
                  try {
                    final url = cover == null ? null : await PlaylistStore.uploadCover(cover!);
                    await SupabaseService.kokoro.from('playlists').insert({
                      'user_id': uid,
                      'name': name,
                      'is_public': public,
                      if (url != null) 'cover_url': url,
                    });
                    if (ctx.mounted) Navigator.pop(ctx);
                    await _load();
                  } catch (e) {
                    if (ctx.mounted) setModal(() => saving = false);
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                  }
                },
                child: Text(t('Crear', 'Create'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        );
      }),
    );
  }

  void _options(Map<String, dynamic> pl) {
    Future<void> run(Future<void> Function() action) async {
      try {
        await action();
        await _load();
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }

    showLiquidSheet<void>(
      context: context,
      child: Builder(builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.photo_outlined, color: Colors.white),
          title: Text(t('Cambiar portada', 'Change cover'), style: const TextStyle(color: Colors.white)),
          onTap: () { Navigator.pop(ctx); run(() async { await PlaylistStore.changeCover(pl); }); },
        ),
        ListTile(
          leading: const Icon(Icons.ios_share, color: Colors.white),
          title: Text(t('Compartir', 'Share'), style: const TextStyle(color: Colors.white)),
          onTap: () {
            Navigator.pop(ctx);
            NaliLinks.share('${pl['name']}', NaliLinks.playlist('${pl['id']}'),
                description: t('Escucha esta playlist en Nali', 'Listen to this playlist on Nali'));
          },
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline, color: Color(0xfffc3c44)),
          title: Text(t('Eliminar playlist', 'Delete playlist'), style: const TextStyle(color: Color(0xfffc3c44))),
          onTap: () async {
            Navigator.pop(ctx);
            final ok = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
              title: Text(t('¿Eliminar "${pl['name']}"?', 'Delete "${pl['name']}"?')),
              content: Text(t('No se puede deshacer.', 'This cannot be undone.')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t('Cancelar', 'Cancel'))),
                TextButton(onPressed: () => Navigator.pop(d, true), child: Text(t('Eliminar', 'Delete'))),
              ],
            ));
            if (ok != true) return;
            run(() async {
              if (SupabaseService.currentUser != null) {
                await SupabaseService.kokoro.from('playlists').delete().eq('id', pl['id']);
              }
              await SpotifyWebImportService.instance.removeImported('${pl['id']}');
            });
          },
        ),
      ])),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = (width / 190).floor().clamp(2, 6);
    final tile = (width - 40 - (columns - 1) * 14) / columns;
    return Scaffold(
      backgroundColor: SettingsService.instance.amoled ? Colors.black : const Color(0xff0b0b0d),
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          SliverAppBar.large(
            backgroundColor: const Color(0xff0b0b0d),
            surfaceTintColor: Colors.transparent,
            foregroundColor: Colors.white,
            title: Text(t('Playlists', 'Playlists'), style: const TextStyle(fontWeight: FontWeight.w800)),
            actions: [
              IconButton(tooltip: t('Nueva', 'New'), onPressed: _create, icon: const Icon(Icons.add_rounded, color: Color(0xfffc3c44), size: 28)),
            ],
          ),
          if (_loading)
            const SliverFillRemaining(child: Center(child: CircularProgressIndicator(color: Color(0xfffc3c44))))
          else if (_playlists.isEmpty)
            SliverFillRemaining(
              child: Center(child: FilledButton(onPressed: _create, child: Text(t('Crear tu primera playlist', 'Create your first playlist')))),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns, crossAxisSpacing: 14, mainAxisSpacing: 16, mainAxisExtent: tile + 46),
                itemCount: _playlists.length,
                itemBuilder: (_, i) {
                  final pl = _playlists[i];
                  return GestureDetector(
                    onTap: () => Navigator.push(context, CupertinoPageRoute(builder: (_) => PlaylistDetailScreen(playlist: pl))).then((_) => _load()),
                    onLongPress: () => _options(pl),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      playlistCover(pl['cover_url'], tile, radius: 12),
                      const SizedBox(height: 7),
                      Text('${pl['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 14.5)),
                      Text(pl['is_public'] == true ? t('Pública', 'Public') : 'Playlist',
                          style: const TextStyle(color: Colors.white54, fontSize: 12.5)),
                    ]),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
