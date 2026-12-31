import 'package:nali/services/supabase_service.dart';
import 'package:flutter/foundation.dart';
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
    final thought = _kind == 'thought';
    final ready = _caption.text.trim().isNotEmpty || _media != null;
    final lines = (_lyrics ?? '')
        .split('\n')
        .where((l) => RegExp(r'^\[\d+:\d+').hasMatch(l))
        .map((l) => l.replaceFirst(RegExp(r'^\[[^\]]+\]'), '').trim())
        .where((l) => l.isNotEmpty);
    return ColoredBox(
      color: Colors.black,
      child: SafeArea(
        child: Column(children: [
          Row(children: [
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: Colors.white)),
            Expanded(child: Text(thought ? 'Nueva nota' : 'Nueva historia', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700))),
            TextButton(onPressed: ready ? _finish : null, child: const Text('Compartir')),
          ]),
          Expanded(child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 320),
            child: thought ? _thoughtCanvas() : _storyCanvas(lines.isEmpty ? null : lines.first),
          )),
          if (_loadingLyrics) const LinearProgressIndicator(minHeight: 2),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final mode in const [('story', 'HISTORIA'), ('thought', 'NOTA')])
                TextButton(
                  onPressed: () => setState(() {
                    _kind = mode.$1;
                    if (_kind == 'thought') {
                      _media = null;
                      _mediaType = 'thought';
                    } else if (_mediaType == 'thought') {
                      _mediaType = 'text';
                    }
                  }),
                  child: Text(mode.$2, style: TextStyle(color: _kind == mode.$1 ? Colors.white : Colors.white38, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                ),
              if (!thought)
                IconButton(
                  tooltip: 'Audiencia',
                  onPressed: () => setState(() => _audience = _audience == 'friends' ? 'close_friends' : 'friends'),
                  icon: Icon(Icons.stars_rounded, color: _audience == 'friends' ? Colors.white38 : const Color(0xff4cd964)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _songChip() => ActionChip(
        backgroundColor: Colors.black87,
        avatar: const Icon(Icons.music_note_rounded, color: Colors.white, size: 18),
        label: Text(_songTitle == null ? 'Añadir música' : '$_songTitle · $_songArtist', overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
        onPressed: _attachNowPlaying,
      );

  Widget _thoughtCanvas() {
    final avatar = (SupabaseService.currentUser?.userMetadata?['avatar_url'] ?? '').toString();
    return Center(
      key: const ValueKey('thought'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            constraints: const BoxConstraints(maxWidth: 260),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            decoration: BoxDecoration(color: _thoughtBackground, borderRadius: BorderRadius.circular(28)),
            child: TextField(
              controller: _caption,
              autofocus: true,
              maxLength: 60,
              minLines: 1,
              maxLines: 3,
              textAlign: TextAlign.center,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: Colors.white, fontSize: 17),
              decoration: const InputDecoration(border: InputBorder.none, counterText: '', hintText: 'Comparte un pensamiento…', hintStyle: TextStyle(color: Colors.white54)),
            ),
          ),
          Container(width: 14, height: 14, margin: const EdgeInsets.only(right: 60, top: 3, bottom: 6), decoration: BoxDecoration(color: _thoughtBackground, shape: BoxShape.circle)),
          CircleAvatar(radius: 56, backgroundColor: Colors.white10, backgroundImage: avatar.isEmpty ? null : NetworkImage(avatar), child: avatar.isEmpty ? const Icon(Icons.person_rounded, size: 48, color: Colors.white54) : null),
          const SizedBox(height: 20),
          _songChip(),
          const SizedBox(height: 18),
          Wrap(spacing: 14, children: [
            for (final color in _thoughtPalettes)
              GestureDetector(
                onTap: () => setState(() => _thoughtBackground = color),
                child: Container(width: 30, height: 30, decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: color == _thoughtBackground ? Colors.white : Colors.white24, width: 2))),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget _storyCanvas(String? songLine) => Padding(
        key: const ValueKey('story'),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Stack(fit: StackFit.expand, children: [
            if (_media == null)
              const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xff2b2140), Color(0xff15151b), Color(0xff401f28)])))
            else if (_mediaType == 'image')
              kIsWeb ? Image.network(_media!.path, fit: BoxFit.cover) : Image.file(File(_media!.path), fit: BoxFit.cover)
            else
              const ColoredBox(color: Colors.black, child: Icon(Icons.play_circle_outline, color: Colors.white54, size: 72)),
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (d) => setState(() => _activePoints = [d.localPosition]),
              onPanUpdate: (d) => setState(() => _activePoints.add(d.localPosition)),
              onPanEnd: (_) => setState(() {
                if (_activePoints.isNotEmpty) _strokes.add(_Stroke(List.of(_activePoints), _brush, 5));
                _activePoints = [];
              }),
              child: CustomPaint(painter: _StoryDrawingPainter(_strokes, _activePoints, _brush, 5)),
            ),
            if (_sticker.isNotEmpty) Positioned(top: 24, left: 24, child: Text(_sticker, style: const TextStyle(fontSize: 56))),
            Positioned(
              right: 8,
              top: 10,
              child: Column(children: [
                _StoryTool(icon: Icons.text_fields_rounded, tooltip: 'Texto', onTap: () => _captionFocus.requestFocus()),
                _StoryTool(icon: Icons.emoji_emotions_outlined, tooltip: 'Stickers', onTap: () => setState(() => _sticker = _stickers[(_stickers.indexOf(_sticker) + 1) % _stickers.length])),
                _StoryTool(icon: Icons.photo_outlined, tooltip: 'Foto', onTap: () => _pickMedia(false)),
                _StoryTool(icon: Icons.videocam_outlined, tooltip: 'Vídeo', onTap: () => _pickMedia(true)),
                _StoryTool(icon: Icons.music_note_rounded, tooltip: 'Música', onTap: _attachNowPlaying),
                _StoryTool(icon: Icons.palette_outlined, tooltip: 'Color', onTap: () => setState(() => _brush = _brush == Colors.white ? const Color(0xfffc3c44) : Colors.white)),
                _StoryTool(icon: Icons.undo_rounded, tooltip: 'Deshacer', onTap: _strokes.isEmpty ? null : () => setState(() => _strokes.removeLast())),
              ]),
            ),
            Positioned(
              left: 16,
              right: 60,
              bottom: 16,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (songLine != null) Text(songLine, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                if (_songTitle != null) _songChip(),
                TextField(
                  controller: _caption,
                  focusNode: _captionFocus,
                  maxLength: 500,
                  minLines: 1,
                  maxLines: 4,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700),
                  decoration: const InputDecoration(border: InputBorder.none, counterText: '', hintText: 'Escribe algo…', hintStyle: TextStyle(color: Colors.white54)),
                ),
              ]),
            ),
          ]),
        ),
      );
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
