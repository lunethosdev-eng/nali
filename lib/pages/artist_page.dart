import 'package:flutter/material.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/artist_image_service.dart';

class ArtistList extends StatefulWidget {
  ArtistList({super.key});

  @override
  State<ArtistList> createState() => _ArtistListState();
}

class _Artist {
  _Artist(this.name);
  final String name;
  String? image;
  int songs = 0;
}

class _ArtistListState extends State<ArtistList> {
  static const _accent = Color(0xfffc3c44);
  // "032. Run!" es una pista, no un artista: esas filas vienen invertidas.
  static final _track = RegExp(r'^\d{1,3}\.\s');

  List<_Artist> _all = [];
  final _images = <String, Future<String?>>{};
  String _query = '';
  bool _bySongs = false, _loading = true, _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final map = <String, _Artist>{};
      for (var from = 0;; from += 1000) {
        final rows = await SupabaseService.ukiyo
            .from('songs')
            .select('title, artist, cover_url')
            .order('artist')
            .range(from, from + 999);
        for (final s in rows) {
          var name = '${s['artist'] ?? ''}'.trim();
          if (_track.hasMatch(name)) name = '${s['title'] ?? ''}'.trim();
          if (name.isEmpty) continue;
          final a = map.putIfAbsent(name.toLowerCase(), () => _Artist(name));
          a.songs++;
          final cover = '${s['cover_url'] ?? ''}';
          if (a.image == null && cover.isNotEmpty) a.image = cover;
        }
        if (rows.length < 1000) break;
      }
      if (!mounted) return;
      setState(() {
        _all = map.values.toList();
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _failed = true; });
    }
  }

  List<_Artist> get _visible {
    final list = _all.where((a) => a.name.toLowerCase().contains(_query)).toList();
    list.sort((a, b) {
      if (_bySongs && a.songs != b.songs) return b.songs - a.songs;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  void _open(_Artist a) => Navigator.pushNamed(context, '/artist',
      arguments: <String, dynamic>{'name': a.name, 'image_url': a.image});

  Widget _avatar(_Artist a) {
    final fallback = ColoredBox(
      color: const Color(0xff232326),
      child: Center(
        child: Text(a.name.characters.first.toUpperCase(),
            style: const TextStyle(color: Colors.white54, fontSize: 30, fontWeight: FontWeight.w700)),
      ),
    );
    Widget net(String url) => Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback);
    return ClipOval(
      child: a.image != null
          ? net(a.image!)
          : FutureBuilder<String?>(
              future: _images.putIfAbsent(a.name, () async => await ArtistImageService.imageFor(a.name)),
              builder: (_, snap) => snap.data == null ? fallback : net(snap.data!),
            ),
    );
  }

  Widget _sortChip(String label, bool value) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Text(label),
          selected: _bySongs == value,
          showCheckmark: false,
          onSelected: (_) => setState(() => _bySongs = value),
          selectedColor: Colors.white,
          backgroundColor: const Color(0xff1c1c1e),
          side: BorderSide.none,
          shape: const StadiumBorder(),
          labelStyle: TextStyle(color: _bySongs == value ? Colors.black : Colors.white, fontWeight: FontWeight.w600),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final list = _visible;
    final columns = (MediaQuery.sizeOf(context).width / 130).floor().clamp(2, 7);
    return Scaffold(
      backgroundColor: const Color(0xFF0C0C0E),
      body: RefreshIndicator(
        color: _accent,
        onRefresh: _load,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            const SliverAppBar.large(
              backgroundColor: Color(0xFF0C0C0E),
              surfaceTintColor: Colors.transparent,
              foregroundColor: Colors.white,
              title: Text('Artistas', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              sliver: SliverToBoxAdapter(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TextField(
                    onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Buscar artista',
                      hintStyle: const TextStyle(color: Colors.white38),
                      prefixIcon: const Icon(Icons.search_rounded, color: Colors.white38),
                      filled: true,
                      fillColor: const Color(0xff1c1c1e),
                      contentPadding: EdgeInsets.zero,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(children: [_sortChip('A–Z', false), _sortChip('Más canciones', true)]),
                ]),
              ),
            ),
            if (_loading)
              const SliverFillRemaining(child: Center(child: CircularProgressIndicator(color: _accent)))
            else if (list.isEmpty)
              SliverFillRemaining(
                child: Center(
                  child: Text(
                    _failed ? 'No se pudo cargar. Desliza para reintentar.' : 'No hay artistas con ese nombre.',
                    style: const TextStyle(color: Colors.white54),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 18,
                    childAspectRatio: .68,
                  ),
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final a = list[i];
                    return InkWell(
                      onTap: () => _open(a),
                      borderRadius: BorderRadius.circular(16),
                      child: Column(children: [
                        AspectRatio(aspectRatio: 1, child: _avatar(a)),
                        const SizedBox(height: 8),
                        Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                        Text(a.songs == 1 ? '1 canción' : '${a.songs} canciones', maxLines: 1,
                            style: const TextStyle(color: Colors.white38, fontSize: 11)),
                      ]),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
