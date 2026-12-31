import 'dart:convert';

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nali/services/lyrics_service.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/unified_search_service.dart';

class SocialStoryDraft {
  final XFile? media;
  final String mediaType;
  final String caption;
  final String audience;
  final String kind;
  final String background;
  const SocialStoryDraft({required this.media, required this.mediaType, required this.caption, required this.audience, required this.kind, required this.background});
}

class _Stroke {
  final List<Offset> points;
  final Color color;
  final double width;
  const _Stroke(this.points, this.color, this.width);
  Map<String, dynamic> toJson() => {'points': points.map((p) => [p.dx, p.dy]).toList(), 'color': color.value, 'width': width};
}

Future<SocialStoryDraft?> showSocialStoryEditor(BuildContext context) =>
    Navigator.of(context).push<SocialStoryDraft>(PageRouteBuilder(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, __, ___) => const Scaffold(
        backgroundColor: Color(0xff08090c),
        body: SafeArea(child: _SocialStoryEditor()),
      ),
      transitionsBuilder: (_, animation, __, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        child: SlideTransition(
          position: Tween<Offset>(begin: const Offset(0, .035), end: Offset.zero)
              .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    ));

class _SocialStoryEditor extends StatefulWidget {
  const _SocialStoryEditor();
  @override
  State<_SocialStoryEditor> createState() => _SocialStoryEditorState();
}

class _SocialStoryEditorState extends State<_SocialStoryEditor> {
  final _picker = ImagePicker();
  final _caption = TextEditingController();
  final _captionFocus = FocusNode();
  XFile? _media;
  String _mediaType = 'text';
  String _audience = 'friends';
  String _kind = 'story';
  String _sticker = '';
  Color _brush = const Color(0xff7b7cff);
  Color _thoughtBackground = const Color(0xff242428);
  final List<Color> _thoughtPalettes = const [Color(0xff242428), Color(0xff30303a), Color(0xff353044), Color(0xff3b3038), Color(0xff30383a)];
  double _brushWidth = 4;
  final List<_Stroke> _strokes = [];
  List<Offset> _activePoints = [];
  String? _songTitle;
  String? _songArtist;
  String? _songCover;
  String? _songProvider;
  String? _songTrackId;
  String? _lyrics;
  bool _loadingLyrics = false;
  int _lyricIndex = 0;
  final List<String> _stickers = ['✨','💜','🌙','🦋','⭐','🎧','🫧','💿','🌸','🖤'];

  @override
  void dispose() { _caption.dispose(); _captionFocus.dispose(); super.dispose(); }

  Future<void> _pickMedia(bool video) async {
    final file = video
      ? await _picker.pickVideo(source: ImageSource.gallery, maxDuration: const Duration(seconds: 60))
      : await _picker.pickImage(source: ImageSource.gallery, imageQuality: 88);
    if (file != null && mounted) setState(() { _media = file; _mediaType = video ? 'video' : 'image'; _kind = 'story'; });
  }

  Future<void> _attachNowPlaying() async {
    final player = PlayerController.instance;
    var results = <Map<String, dynamic>>[
      if (player.currentSong != null) Map<String, dynamic>.from(player.currentSong!),
      for (final song in player.queue) Map<String, dynamic>.from(song),
    ];
    var searching = false;
    var request = 0;
    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context, isScrollControlled: true, backgroundColor: const Color(0xff17171b), showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SizedBox(height: MediaQuery.sizeOf(ctx).height * .6, child: Column(children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: TextField(
            textInputAction: TextInputAction.search,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Buscar canciones', hintStyle: const TextStyle(color: Colors.white38),
              prefixIcon: const Icon(Icons.search, color: Colors.white54),
              filled: true, fillColor: Colors.white10,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
            ),
            onSubmitted: (q) async {
              final current = ++request;
              refresh(() => searching = true);
              try {
                final found = await UnifiedSearchService.instance.search(q);
                if (ctx.mounted && current == request) results = List<Map<String, dynamic>>.from(found.all);
              } catch (_) {}
              if (ctx.mounted && current == request) refresh(() => searching = false);
            },
          )),
          if (searching) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: ListView.builder(itemCount: results.length, itemBuilder: (_, i) {
            final item = results[i];
            return ListTile(leading: const Icon(Icons.music_note, color: Colors.white70), title: Text((item['title'] ?? 'Canción').toString(), style: const TextStyle(color: Colors.white)), subtitle: Text((item['artist'] ?? '').toString(), style: const TextStyle(color: Colors.white54)), onTap: () => Navigator.pop(ctx, item));
          })),
        ])),
      )),
    );
    if (selected == null) return;
    setState(() { _songTitle = (selected['title'] ?? 'Canción').toString(); _songArtist = (selected['artist'] ?? '').toString(); _songCover = (selected['cover_url'] ?? selected['artwork_url'] ?? selected['thumbnail'] ?? '').toString(); _songProvider = (selected['provider'] ?? selected['source'] ?? '').toString(); _songTrackId = (selected['id'] ?? selected['track_id'] ?? selected['videoId'] ?? '').toString(); _loadingLyrics = true; });
    try {
      final raw = await LyricsService.fetch(title: _songTitle!, artist: _songArtist!, album: selected['album']?.toString(), durationSeconds: int.tryParse(selected['duration']?.toString() ?? ''));
      if (mounted) setState(() { _lyrics = raw; _loadingLyrics = false; });
    } catch (_) { if (mounted) setState(() => _loadingLyrics = false); }
  }

  void _finish() {
    final metadata = <String, dynamic>{
      'nali_social_v': 2,
      'kind': _kind,
      'stickers': [_sticker, ..._strokes.map((s) => s.toJson())].where((e) => e != '').toList(),
      'song': _songTitle,
      'artist': _songArtist,
      'cover': _songCover,
      'provider': _songProvider,
      'track_id': _songTrackId,
      'lyrics_lrc': _lyrics,
      'lyrics_preview_index': _lyricIndex,
      'song_position_ms': (() { final current = PlayerController.instance.currentSong; return current != null && current['title'] == _songTitle && current['artist'] == _songArtist ? PlayerController.instance.position.inMilliseconds : 0; })(),
      'background_color': _thoughtBackground.value,
    };
    Navigator.pop(context, SocialStoryDraft(media: _media, mediaType: _kind == 'thought' ? 'text' : _mediaType, caption: _caption.text.trim(), audience: _audience, kind: _kind, background: jsonEncode(metadata)));
  }

  @override
  Widget build(BuildContext context) {
    final lyricLines = _lyrics == null ? <String>[] : _lyrics!.split(RegExp(r'\r?\n')).where((l) => RegExp(r'^\[\d+:\d+').hasMatch(l)).map((l) => l.replaceFirst(RegExp(r'^\[[^]]+\]'), '').trim()).where((l) => l.isNotEmpty).toList();
    final songLine = lyricLines.isEmpty ? null : lyricLines.first;
    return SizedBox.expand(child: Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(18, 12, 18, 8), child: Row(children: [
        const Expanded(child: Text('Crear en Nali', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700))),
        IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white70)),
      ])),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 18), child: SegmentedButton<String>(
        segments: const [ButtonSegment<String>(value: 'story', label: Text('Historia'), icon: Icon(Icons.auto_awesome_outlined)), ButtonSegment<String>(value: 'thought', label: Text('Pensamiento'), icon: Icon(Icons.chat_bubble_outline))],
        selected: {_kind}, onSelectionChanged: (v) => setState(() { _kind = v.first; if (_kind == 'thought') { _media = null; _mediaType = 'thought'; } else if (_mediaType == 'thought') _mediaType = 'text'; }),
      )),
      Expanded(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(height: _kind == 'thought' ? 245 : 390, decoration: BoxDecoration(color: _kind == 'thought' ? _thoughtBackground : const Color(0xff17171b), borderRadius: BorderRadius.circular(_kind == 'thought' ? 30 : 24), border: Border.all(color: Colors.white10)), clipBehavior: Clip.antiAlias, child: Stack(children: [
          Positioned.fill(child: _media == null ? ColoredBox(color: _kind == 'thought' ? _thoughtBackground : const Color(0xff17171b)) : _mediaType == 'image' ? Image.file(File(_media!.path), fit: BoxFit.cover, errorBuilder: (_,__,___) => const Center(child: Icon(Icons.image, color: Colors.white54, size: 48))) : const Center(child: Icon(Icons.videocam, color: Colors.white54, size: 48))),
          if (_kind == 'story') Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.translucent, onPanStart: (d) => setState(() => _activePoints = [d.localPosition]), onPanUpdate: (d) => setState(() => _activePoints.add(d.localPosition)), onPanEnd: (_) => setState(() { if (_activePoints.isNotEmpty) _strokes.add(_Stroke(List.of(_activePoints), _brush, _brushWidth)); _activePoints = []; }), child: CustomPaint(painter: _StoryDrawingPainter(_strokes, _activePoints, _brush, _brushWidth)))),
          if (_caption.text.isNotEmpty && _kind != 'thought') Positioned(left: 20, right: 20, bottom: 62, child: Text(_caption.text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w700, shadows: [Shadow(color: Colors.black87, blurRadius: 12)]))),
          if (_sticker.isNotEmpty) Positioned(top: 28, right: 24, child: Text(_sticker, style: const TextStyle(fontSize: 42))),
          if (_songTitle != null) Positioned(left: 14, right: 14, top: 14, child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.black.withValues(alpha: .58), borderRadius: BorderRadius.circular(18)), child: Row(children: [const Icon(Icons.album_rounded, color: Colors.white), const SizedBox(width: 10), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(_songTitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)), Text(_songArtist ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12))])), const Icon(Icons.graphic_eq, color: Colors.white)]))),
          if (_kind == 'story')
            Positioned(
              right: 7,
              top: 10,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _StoryTool(icon: Icons.text_fields_rounded, tooltip: 'Añadir texto', onTap: () => _captionFocus.requestFocus()),
                _StoryTool(icon: Icons.photo_outlined, tooltip: 'Elegir foto', onTap: () => _pickMedia(false)),
                _StoryTool(icon: Icons.videocam_outlined, tooltip: 'Elegir vídeo', onTap: () => _pickMedia(true)),
                _StoryTool(icon: Icons.music_note_rounded, tooltip: 'Añadir música', onTap: _attachNowPlaying),
                _StoryTool(icon: Icons.brush_rounded, tooltip: 'Cambiar trazo', onTap: () => setState(() => _brush = _brush == const Color(0xff7b7cff) ? Colors.white : const Color(0xff7b7cff))),
                _StoryTool(icon: Icons.undo_rounded, tooltip: 'Deshacer trazo', onTap: _strokes.isEmpty ? null : () => setState(() => _strokes.removeLast())),
              ]),
            ),
          if (songLine != null) Positioned(left: 16, right: 16, bottom: 16, child: Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: Colors.black.withValues(alpha: .66), borderRadius: BorderRadius.circular(14)), child: Text(songLine, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)))),
          if (_media == null && _kind == 'thought') Positioned.fill(child: IgnorePointer(child: Center(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Text(_caption.text.isEmpty ? 'Escribe una nota…' : _caption.text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 25, height: 1.15, fontWeight: FontWeight.w600)))))),
        ])),
        const SizedBox(height: 12),
        if (_kind == 'thought') ...[
          const Text('Color de la nota', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
          const SizedBox(height: 9),
          Wrap(spacing: 12, children: _thoughtPalettes.map((color) => GestureDetector(onTap: () => setState(() => _thoughtBackground = color), child: Container(width: 34, height: 34, decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: _thoughtBackground == color ? Colors.white : Colors.white24, width: _thoughtBackground == color ? 2.5 : 1))))).toList()),
          const SizedBox(height: 14),
        ],
        TextField(controller: _caption, focusNode: _captionFocus, maxLength: _kind == 'thought' ? 60 : 500, minLines: _kind == 'thought' ? 1 : 2, maxLines: _kind == 'thought' ? 2 : 4, onChanged: (_) => setState(() {}), style: const TextStyle(color: Colors.white), decoration: InputDecoration(hintText: _kind == 'thought' ? 'Deja una nota…' : 'Añade un texto…', hintStyle: const TextStyle(color: Colors.white38), filled: true, fillColor: Colors.white.withValues(alpha: .06), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none))),
        if (_kind == 'thought') ActionChip(avatar: const Icon(Icons.music_note), label: Text(_songTitle == null ? 'Añadir música' : 'Cambiar música'), onPressed: _attachNowPlaying),
        if (_kind == 'story' && _songTitle != null)
          Padding(padding: const EdgeInsets.only(top: 4), child: Text('Música: $_songTitle', style: const TextStyle(color: Colors.white60, fontSize: 12))),
        const SizedBox(height: 8),
        if (_kind == 'story') Wrap(spacing: 8, children: _stickers.map((s) => InkWell(onTap: () => setState(() => _sticker = s), child: Padding(padding: const EdgeInsets.all(5), child: Text(s, style: const TextStyle(fontSize: 25))))).toList()),
        if (_loadingLyrics) const LinearProgressIndicator(minHeight: 2),
        if (_songTitle != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_lyrics == null ? 'Canción añadida · No se encontraron letras sincronizadas.' : 'Letras encontradas · Se guardará una vista previa para el pensamiento.', style: const TextStyle(color: Colors.white60, fontSize: 12))),
        const SizedBox(height: 8),
        if (_kind == 'story') DropdownButtonFormField<String>(initialValue: _audience, dropdownColor: const Color(0xff25252d), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Audiencia', labelStyle: TextStyle(color: Colors.white60)), items: const [DropdownMenuItem(value: 'friends', child: Text('Solo amigos')), DropdownMenuItem(value: 'public', child: Text('Público'))], onChanged: (v) => setState(() => _audience = v ?? 'friends')),
      ]))),
      Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), child: SizedBox(width: double.infinity, child: FilledButton(onPressed: _caption.text.trim().isEmpty && _media == null ? null : _finish, child: Text(_kind == 'thought' ? 'Compartir nota · 24 h' : 'Compartir historia · 24 h')))),
    ]));
  }
}

class _StoryTool extends StatelessWidget {
  const _StoryTool({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0x99000000),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 38, height: 38, child: Icon(icon, color: Colors.white, size: 19)),
        ),
      ),
    ),
  );
}

class _StoryDrawingPainter extends CustomPainter {
  final List<_Stroke> strokes;
  final List<Offset> active;
  final Color color;
  final double width;
  _StoryDrawingPainter(this.strokes, this.active, this.color, this.width);
  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in [...strokes, if (active.isNotEmpty) _Stroke(active, color, width)]) {
      final paint = Paint()..color = stroke.color..strokeWidth = stroke.width..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
      if (stroke.points.length == 1) canvas.drawCircle(stroke.points.first, stroke.width / 2, paint..style = PaintingStyle.fill);
      for (var i = 1; i < stroke.points.length; i++) canvas.drawLine(stroke.points[i - 1], stroke.points[i], paint);
    }
  }
  @override
  bool shouldRepaint(covariant _StoryDrawingPainter old) => true;
}
