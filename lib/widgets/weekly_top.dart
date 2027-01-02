import 'package:nali/services/unified_search_service.dart';
import 'package:flutter/material.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/tops_service.dart';

class WeeklyTop extends StatefulWidget {
  const WeeklyTop({super.key, required this.songs});
  final List<Map<String, dynamic>> songs;

  @override
  State<WeeklyTop> createState() => _WeeklyTopState();
}

class _WeeklyTopState extends State<WeeklyTop> {
  bool _artists = false;

  @override
  Widget build(BuildContext context) {
    final rows =
        (_artists ? TopsService.instance.artists : widget.songs).take(10).toList();
    return Column(children: [
      Row(children: [
        const SizedBox(width: 16),
        for (final artists in [false, true])
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(artists ? 'Artistas' : 'Canciones'),
              selected: _artists == artists,
              showCheckmark: false,
              onSelected: (_) => setState(() => _artists = artists),
            ),
          ),
      ]),
      for (var i = 0; i < rows.length; i++)
        ListTile(
          leading: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 24, child: Text('${i + 1}', style: TextStyle(color: i == 0 ? const Color(0xfffc3c44) : Colors.white38, fontSize: 18, fontWeight: FontWeight.w800))),
            _TopCover(row: rows[i], artist: _artists, size: i == 0 ? 56 : 46),
          ]),
          title: Text('${rows[i][_artists ? 'artist' : 'title']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white)),
          subtitle: _artists
              ? null
              : Text('${rows[i]['artist']}',
                  maxLines: 1, style: const TextStyle(color: Colors.white54)),
          trailing: Text(
              '${rows[i]['play_count']} reprod.\n${rows[i]['listeners']} oyentes',
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.white54, fontSize: 11)),
          onTap: () => _artists
              ? Navigator.pushNamed(context, '/artist',
                  arguments: {'name': rows[i]['artist']})
              : PlayerController.instance.playPlaylist(rows, startIndex: i),
        ),
    ]);
  }
}

class _TopCover extends StatelessWidget {
  const _TopCover({required this.row, required this.artist, required this.size});
  final Map<String, dynamic> row;
  final bool artist;
  final double size;
  static final _cache = <String, Future<String>>{};

  Future<String> _find() async {
    final known = '${row['cover_url'] ?? ''}';
    if (!artist && known.isNotEmpty) return known;
    // YouTube u otro proveedor: busca la portada.
    try {
      final q = artist ? '${row['artist']}' : '${row['title']} ${row['artist']}';
      final found = await UnifiedSearchService.instance.search(q, limitPerProvider: 3);
      for (final s in found.all) {
        final url = '${s['cover_url'] ?? ''}';
        if (url.isNotEmpty) return url;
      }
    } catch (_) {}
    return '';
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
        future: _cache.putIfAbsent('$artist|${row['title']}|${row['artist']}', _find),
        builder: (_, snap) {
          final url = snap.data ?? '';
          return ClipRRect(
            borderRadius: BorderRadius.circular(artist ? size : 10),
            child: Container(
              width: size,
              height: size,
              color: Colors.white10,
              child: url.isEmpty
                  ? const Icon(Icons.music_note_rounded, color: Colors.white38)
                  : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.music_note_rounded, color: Colors.white38)),
            ),
          );
        },
      );
}
