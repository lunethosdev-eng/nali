import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:nali/services/social_gif_service.dart';
import 'package:nali/services/social_gif_community_service.dart';

/// Selector de GIF. Devuelve el SocialGif elegido con Navigator.pop.
class NaliGifSheet extends StatefulWidget {
  const NaliGifSheet({super.key, required this.onUpload});
  /// Publica un GIF en la comunidad y devuelve el mensaje a mostrar.
  final Future<String?> Function() onUpload;

  @override
  State<NaliGifSheet> createState() => _NaliGifSheetState();
}

class _NaliGifSheetState extends State<NaliGifSheet> {
  static const _tabs = ['GIPHY', 'Stickers', 'Favoritos', 'Comunidad'];
  final _query = TextEditingController();
  int _tab = 0, _request = 0;
  bool _loading = false;
  String? _notice;
  List<SocialGif> _items = [];
  Set<String> _favorites = {};
  final _community = <String, CommunityGif>{};

  @override
  void initState() {
    super.initState();
    _search('reaction');
    _loadFavoriteIds();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadFavoriteIds() async {
    try {
      final mine = await SocialGifService.instance.favorites();
      final shared = await SocialGifCommunityService.instance.favoriteIds();
      if (mounted) setState(() => _favorites = {...mine.map((g) => g.id), ...shared.map((id) => id.startsWith('community:') ? id : 'community:$id')});
    } catch (_) {}
  }

  Future<List<SocialGif>> _communityGifs({bool onlyFavorites = false}) async {
    final rows = await SocialGifCommunityService.instance.popular(limit: 40);
    final wanted = rows.where((g) => !onlyFavorites || _favorites.contains('community:${g.id}'));
    final list = await Future.wait(wanted.map((g) async {
      try {
        final url = await SocialGifCommunityService.instance.signedPreviewUrl(g);
        _community['community:${g.id}'] = g;
        return SocialGif(id: 'community:${g.id}', title: g.title, previewUrl: url, gifUrl: url, width: g.width, height: g.height);
      } catch (_) {
        return null;
      }
    }));
    return list.whereType<SocialGif>().toList();
  }

  Future<void> _run(Future<List<SocialGif>> Function() load) async {
    final request = ++_request;
    setState(() { _loading = true; _notice = null; _items = []; });
    try {
      final items = await load();
      if (mounted && request == _request) setState(() => _items = items);
    } catch (e) {
      if (mounted && request == _request) setState(() => _notice = 'No se pudo cargar: $e');
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _search(String text) => _run(() => SocialGifService.instance.search(text, stickers: _tab == 1));

  void _select(int tab) {
    setState(() => _tab = tab);
    if (tab < 2) _search(_query.text.trim().isEmpty ? 'reaction' : _query.text);
    if (tab == 2) {
      _run(() async => [
            ...await SocialGifService.instance.favorites(),
            ...await _communityGifs(onlyFavorites: true),
          ]);
    }
    if (tab == 3) _run(_communityGifs);
  }

  Future<void> _toggle(SocialGif gif) async {
    final add = !_favorites.contains(gif.id);
    void apply(bool on) => setState(() => on ? _favorites.add(gif.id) : _favorites.remove(gif.id));
    apply(add);
    try {
      final shared = _community[gif.id];
      if (shared != null) {
        await SocialGifCommunityService.instance.toggleFavorite(shared.id, add);
      } else {
        await SocialGifService.instance.toggleFavorite(gif);
      }
      if (mounted && _tab == 2 && !add) setState(() => _items.removeWhere((g) => g.id == gif.id));
    } catch (e) {
      if (mounted) {
        apply(!add);
        setState(() => _notice = 'No se pudo guardar el favorito: $e');
      }
    }
  }

  Future<void> _pick(SocialGif gif) async {
    final shared = _community[gif.id];
    var chosen = gif;
    if (shared != null) {
      try {
        // Enlace de un año: con el de una hora el GIF enviado dejaba de verse.
        final url = await Supabase.instance.client.storage.from('social-media').createSignedUrl(shared.storagePath, 31536000);
        chosen = SocialGif(id: gif.id, title: gif.title, previewUrl: url, gifUrl: url, width: gif.width, height: gif.height);
        await SocialGifCommunityService.instance.recordUse(shared.id);
      } catch (_) {}
    }
    if (mounted) Navigator.pop(context, chosen);
  }

  /// Sube el GIF, opcionalmente con audio, y pide la moderación.
  Future<String?> _publish() async {
    final withAudio = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Lleva audio?'),
        content: const Text('Los GIF con audio los revisa una persona.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Sin audio')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Elegir audio')),
        ],
      ),
    );
    if (withAudio == null) return null;
    PlatformFile? audio;
    if (withAudio) {
      final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['mp3', 'm4a', 'ogg', 'wav'], withData: true);
      audio = picked?.files.single;
      if (audio?.bytes == null) return null;
      if (audio!.size > 2 * 1024 * 1024) return 'El audio supera 2 MB.';
    }
    final message = await widget.onUpload();
    // Solo se modera si la subida del GIF salió bien.
    if (message == null || !message.startsWith('GIF enviado')) return message;
    final client = Supabase.instance.client;
    String? audioPath;
    if (audio != null) {
      audioPath = 'community-gifs/${client.auth.currentUser!.id}/${DateTime.now().microsecondsSinceEpoch}.${audio.extension}';
      await client.storage.from('social-media').uploadBinary(audioPath, audio.bytes!);
    }
    final res = await client.functions.invoke('nali-moderate-gif', body: {'action': 'submit', 'audio_path': audioPath});
    final result = res.data['result'];
    return result == 'approve' ? 'GIF aprobado.' : result == 'reject' ? 'El GIF no cumple las normas.' : 'GIF en revisión manual.';
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 10, 12, media.viewInsets.bottom + 8),
      child: SizedBox(
        height: (media.size.height - media.viewInsets.bottom) * .72,
        child: Column(children: [
          TextField(
            controller: _query,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _select(_tab == 1 ? 1 : 0),
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Buscar en GIPHY',
              hintStyle: const TextStyle(color: Colors.white38),
              prefixIcon: const Icon(Icons.search_rounded, color: Colors.white38),
              filled: true,
              fillColor: const Color(0xff2c2c2e),
              contentPadding: EdgeInsets.zero,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
            ),
          ),
          Row(children: [
            Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
            for (var i = 0; i < _tabs.length; i++)
              TextButton(
                onPressed: () => _select(i),
                child: Text(_tabs[i], style: TextStyle(color: _tab == i ? Colors.white : Colors.white38, fontWeight: FontWeight.w700)),
              ),
            ]))),
            IconButton(
              tooltip: 'Publicar GIF',
              icon: const Icon(Icons.add_circle_outline_rounded, color: Colors.white70),
              onPressed: () async {
                try {
                  final message = await _publish();
                  if (mounted && message != null) setState(() => _notice = message);
                } catch (e) {
                  if (mounted) setState(() => _notice = 'No se pudo completar: $e');
                }
              },
            ),
          ]),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_notice != null)
            Padding(padding: const EdgeInsets.all(6), child: Text(_notice!, maxLines: 3, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12))),
          Expanded(
            child: _items.isEmpty && !_loading
                ? const Center(child: Text('No hay GIFs aquí todavía.', style: TextStyle(color: Colors.white38)))
                : GridView.builder(
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 200, crossAxisSpacing: 6, mainAxisSpacing: 6),
                    itemCount: _items.length,
                    itemBuilder: (_, i) {
                      final gif = _items[i];
                      final fav = _favorites.contains(gif.id);
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Stack(fit: StackFit.expand, children: [
                          GestureDetector(
                            onTap: () => _pick(gif),
                            child: Image.network(gif.previewUrl, fit: _tab == 1 ? BoxFit.contain : BoxFit.cover,
                                errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.white10)),
                          ),
                          Positioned(
                            top: 2, right: 2,
                            child: IconButton(
                              onPressed: () => _toggle(gif),
                              icon: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                  color: fav ? const Color(0xffff375f) : Colors.white,
                                  size: 20, shadows: const [Shadow(blurRadius: 6)]),
                            ),
                          ),
                        ]),
                      );
                    },
                  ),
          ),
          const Text('Powered by GIPHY', style: TextStyle(color: Colors.white30, fontSize: 10)),
        ]),
      ),
    );
  }
}
