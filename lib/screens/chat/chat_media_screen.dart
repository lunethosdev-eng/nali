import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Fotos, videos, archivos y enlaces de la conversación (ya descifrados).
class ChatMediaScreen extends StatefulWidget {
  const ChatMediaScreen({
    super.key,
    required this.title,
    required this.messages,
    required this.onImage,
    required this.onVideo,
    required this.onFile,
  });
  final String title;
  final List<Map<String, dynamic>> messages;
  final void Function(Map<String, dynamic> message, String url) onImage;
  final void Function(String url) onVideo;
  final void Function(Map<String, dynamic> message) onFile;

  @override
  State<ChatMediaScreen> createState() => _ChatMediaScreenState();
}

class _ChatMediaScreenState extends State<ChatMediaScreen> {
  int _tab = 0;
  int _columns = 3;
  int _startColumns = 3;

  String _url(Map m) =>
      '${m['local_media_path'] ?? m['signed_media_url'] ?? m['media_url'] ?? ''}';

  List<Map<String, dynamic>> _of(Set<String> types) => widget.messages
      .where((m) => m['one_time_locked'] != true && m['one_time'] != true && types.contains(m['message_type']))
      .toList()
      .reversed
      .toList();

  List<String> get _links => widget.messages.reversed
      .where((m) => m['message_type'] == 'text')
      .expand((m) => RegExp(r'https?://\S+').allMatches('${m['body']}').map((r) => r.group(0)!))
      .toList();

  Widget _empty(String text) => Center(key: ValueKey(text), child: Text(text, style: const TextStyle(color: Colors.white54)));

  Widget _grid(List<Map<String, dynamic>> items, bool video) {
    if (items.isEmpty) return _empty(video ? 'Aún no hay videos' : 'Aún no hay fotos');
    return GestureDetector(
      key: ValueKey(video),
      onScaleStart: (_) => _startColumns = _columns,
      onScaleUpdate: (d) {
        if (d.pointerCount < 2) return;
        final next = (_startColumns / d.scale).round().clamp(2, 6);
        if (next != _columns) setState(() => _columns = next);
      },
      child: GridView.builder(
        padding: const EdgeInsets.fromLTRB(2, 2, 2, 40),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _columns, mainAxisSpacing: 2, crossAxisSpacing: 2),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final m = items[i];
          final url = _url(m);
          Widget tile;
          if (video) {
            tile = const ColoredBox(
                color: Color(0xff1c1c1e),
                child: Icon(Icons.play_circle_fill_rounded, color: Colors.white70, size: 36));
          } else if (url.startsWith('http')) {
            tile = Image.network(url, fit: BoxFit.cover, cacheWidth: 400,
                errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white38));
          } else {
            tile = Image.file(File(url), fit: BoxFit.cover, cacheWidth: 400,
                errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white38));
          }
          return GestureDetector(
            onTap: () => video ? widget.onVideo(url) : widget.onImage(m, url),
            child: tile,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final files = _of({'file'});
    final links = _links;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text(widget.title)),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
          child: SizedBox(
            width: double.infinity,
            child: CupertinoSlidingSegmentedControl<int>(
              groupValue: _tab,
              backgroundColor: const Color(0xff1c1c1e),
              thumbColor: const Color(0xff48484a),
              children: const {
                0: Text('Fotos', style: TextStyle(color: Colors.white, fontSize: 13)),
                1: Text('Videos', style: TextStyle(color: Colors.white, fontSize: 13)),
                2: Text('Archivos', style: TextStyle(color: Colors.white, fontSize: 13)),
                3: Text('Enlaces', style: TextStyle(color: Colors.white, fontSize: 13)),
              },
              onValueChanged: (v) => setState(() => _tab = v ?? 0),
            ),
          ),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            child: switch (_tab) {
              0 => _grid(_of({'image', 'gif'}), false),
              1 => _grid(_of({'video'}), true),
              2 => files.isEmpty
                  ? _empty('Aún no hay archivos')
                  : ListView(key: const ValueKey('files'), children: [
                      for (final m in files)
                        ListTile(
                          leading: const Icon(Icons.insert_drive_file_outlined, color: Colors.white70),
                          title: Text('${m['file_name'] ?? m['body'] ?? 'Archivo'}', style: const TextStyle(color: Colors.white)),
                          onTap: () => widget.onFile(m),
                        ),
                    ]),
              _ => links.isEmpty
                  ? _empty('Aún no hay enlaces')
                  : ListView(key: const ValueKey('links'), children: [
                      for (final link in links)
                        ListTile(
                          leading: const Icon(Icons.link_rounded, color: Colors.white70),
                          title: Text(link, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
                          trailing: const Icon(Icons.copy_rounded, color: Colors.white38, size: 18),
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: link));
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enlace copiado')));
                          },
                        ),
                    ]),
            },
          ),
        ),
      ]),
    );
  }
}
