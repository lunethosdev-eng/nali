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
          leading: Text('${i + 1}',
              style: const TextStyle(
                  color: Colors.white38,
                  fontSize: 18,
                  fontWeight: FontWeight.w800)),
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
