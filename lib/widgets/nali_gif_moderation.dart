import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// GIF de la comunidad pendientes, con vista previa y audio.
class NaliGifModeration extends StatefulWidget {
  const NaliGifModeration({super.key});
  @override
  State<NaliGifModeration> createState() => _NaliGifModerationState();
}

class _NaliGifModerationState extends State<NaliGifModeration> {
  final _player = AudioPlayer();
  List<dynamic> _items = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _call(Map<String, dynamic> body) async {
    try {
      final res = await Supabase.instance.client.functions.invoke('nali-moderate-gif', body: body);
      if (body['action'] == 'list' && mounted) setState(() => _items = res.data['items'] as List);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _load() => _call({'action': 'list'});

  Future<void> _decide(String id, bool approve) async {
    await _call({'action': 'decide', 'id': id, 'approve': approve});
    await _load();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('GIF por revisar (${_items.length})', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
        ]),
        if (_error != null) Text(_error!, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
        for (final g in _items)
          Card(
            color: const Color(0xff1c1c1e),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                Image.network('${g['url']}', height: 180),
                Text('${g['title']}', style: const TextStyle(color: Colors.white)),
                if (g['audio'] != null)
                  TextButton.icon(onPressed: () => _player.play(UrlSource('${g['audio']}')),
                      icon: const Icon(Icons.volume_up_rounded), label: const Text('Escuchar audio')),
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  TextButton(onPressed: () => _decide('${g['id']}', false), child: const Text('Rechazar', style: TextStyle(color: Colors.redAccent))),
                  FilledButton(onPressed: () => _decide('${g['id']}', true), child: const Text('Aprobar')),
                ]),
              ]),
            ),
          ),
      ]);
}
