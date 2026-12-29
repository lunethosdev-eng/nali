import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/call_tone_service.dart';
import 'package:nali/widgets/chat/nali_chat_ui.dart';

/// Preferencias que solo viven en este dispositivo, una por conversación.
class ChatLocalStyle {
  String entrance = 'pop'; // pop | slide | fade
  bool gradient = false;
  bool showTimes = true;
  String quickEmoji = '❤️';

  static Future<ChatLocalStyle> load(String id) async {
    final s = ChatLocalStyle();
    final raw = (await SharedPreferences.getInstance()).getString('chat_local_$id');
    if (raw != null) {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      s.entrance = j['entrance'] ?? s.entrance;
      s.gradient = j['gradient'] ?? s.gradient;
      s.showTimes = j['times'] ?? s.showTimes;
      s.quickEmoji = j['emoji'] ?? s.quickEmoji;
    }
    return s;
  }

  Future<void> save(String id) async => (await SharedPreferences.getInstance()).setString(
      'chat_local_$id',
      jsonEncode({'entrance': entrance, 'gradient': gradient, 'times': showTimes, 'emoji': quickEmoji}));
}

class ChatAppearance {
  ChatAppearance({
    required this.background,
    required this.bubble,
    required this.fontSize,
    required this.bubbleStyle,
    required this.fontFamily,
    required this.tone,
    required this.typing,
    required this.ttl,
    required this.local,
    this.global = false,
    this.wallpaper,
    this.wallpaperName = 'chat-background.jpg',
  });
  int background, bubble, ttl;
  double fontSize;
  String bubbleStyle, fontFamily, tone, typing, wallpaperName;
  bool global;
  Uint8List? wallpaper;
  ChatLocalStyle local;
}

class ChatAppearanceScreen extends StatefulWidget {
  const ChatAppearanceScreen({super.key, required this.value, this.wallpaperUrl});
  final ChatAppearance value;
  final String? wallpaperUrl;

  @override
  State<ChatAppearanceScreen> createState() => _ChatAppearanceScreenState();
}

class _ChatAppearanceScreenState extends State<ChatAppearanceScreen> {
  late final v = widget.value;
  int _replay = 0;

  static const _bubbles = [0xff3478f6, 0xff5856d6, 0xffaf52de, 0xffd6456b, 0xffc7641b, 0xff248a5a, 0xff0f7c8c, 0xff48484a];
  static const _backgrounds = [0xff000000, 0xff0f1012, 0xff101417, 0xff15131c, 0xff0e1a18, 0xff1b1416];
  static const _walls = ['pradera_pixel', 'sakura_nocturna', 'luz_de_sakura', 'alas_celestes', 'higanbana', 'tinta_estelar'];

  void _set(VoidCallback change) {
    HapticFeedback.selectionClick();
    setState(() {
      change();
      _replay++;
    });
  }

  Widget _card(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 8),
            child: Text(title, style: const TextStyle(color: Colors.white54, fontSize: 13)),
          ),
          Material(
            color: const Color(0xff1c1c1e),
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
            ),
          ),
        ]),
      );

  Widget _chips<T>(Map<T, String> options, T selected, ValueChanged<T> onPick) => Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final e in options.entries)
            ChoiceChip(
              label: Text(e.value),
              selected: selected == e.key,
              showCheckmark: false,
              selectedColor: Colors.white,
              backgroundColor: const Color(0xff2c2c2e),
              side: BorderSide.none,
              labelStyle: TextStyle(color: selected == e.key ? Colors.black : Colors.white),
              onSelected: (_) => _set(() => onPick(e.key)),
            ),
        ],
      );

  Widget _colors(List<int> values, int selected, ValueChanged<int> onPick) => Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final c in values)
            GestureDetector(
              onTap: () => _set(() => onPick(c)),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Color(c),
                  shape: BoxShape.circle,
                  border: Border.all(color: selected == c ? Colors.white : Colors.white24, width: selected == c ? 3 : 1),
                ),
              ),
            ),
        ],
      );

  Widget _preview() {
    final text = TextStyle(
        color: Colors.white,
        fontSize: v.fontSize,
        fontFamily: v.fontFamily == 'default' ? null : v.fontFamily);
    Widget bubble(bool mine, String body, int i) => NaliBubble(
          key: ValueKey('$_replay-$i'),
          mine: mine,
          animate: true,
          entrance: v.local.entrance,
          gradient: v.local.gradient,
          style: v.bubbleStyle,
          color: mine ? Color(v.bubble) : chatPeer,
          reactions: i == 0 ? v.local.quickEmoji : null,
          child: Text(body, style: text),
        );
    final image = v.wallpaper != null
        ? MemoryImage(v.wallpaper!) as ImageProvider
        : (widget.wallpaperUrl?.isNotEmpty ?? false)
            ? NetworkImage(widget.wallpaperUrl!)
            : null;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Color(v.background),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white12),
        image: image == null
            ? null
            : DecorationImage(image: image, fit: BoxFit.cover, colorFilter: const ColorFilter.mode(Colors.black38, BlendMode.darken)),
      ),
      child: Column(children: [bubble(false, '¿Escuchaste la nueva?', 0), bubble(true, 'Sí, está buenísima', 1)]),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('Personalizar'),
          actions: [TextButton(onPressed: () => Navigator.pop(context, v), child: const Text('Listo'))],
        ),
        body: Column(children: [
          _preview(),
          Expanded(
            child: ListView(padding: const EdgeInsets.only(bottom: 30), children: [
              _card('Color de tus burbujas', [
                _colors(_bubbles, v.bubble, (c) => v.bubble = c),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Degradado suave', style: TextStyle(color: Colors.white)),
                  value: v.local.gradient,
                  onChanged: (x) => _set(() => v.local.gradient = x),
                ),
              ]),
              _card('Forma', [
                _chips({'rounded': 'Redonda', 'pill': 'Cápsula', 'soft': 'Suave', 'outline': 'Contorno'}, v.bubbleStyle, (x) => v.bubbleStyle = x),
              ]),
              _card('Animación de mensajes', [
                _chips({'pop': 'Rebote', 'slide': 'Deslizar', 'fade': 'Aparecer'}, v.local.entrance, (x) => v.local.entrance = x),
              ]),
              _card('Reacción con doble toque', [
                _chips({for (final e in ['❤️', '🔥', '😂', '👍', '🥺', '✨']) e: e}, v.local.quickEmoji, (x) => v.local.quickEmoji = x),
              ]),
              _card('Fondo', [
                _colors(_backgrounds, v.background, (c) => v.background = c),
                const SizedBox(height: 12),
                SizedBox(
                  height: 110,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final w in _walls)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: GestureDetector(
                          onTap: () async {
                            final data = await rootBundle.load('assets/chat_styles/$w.jpg');
                            if (mounted) _set(() { v.wallpaper = data.buffer.asUint8List(); v.wallpaperName = '$w.jpg'; });
                          },
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.asset('assets/chat_styles/$w.jpg', width: 78, fit: BoxFit.cover, cacheWidth: 240),
                          ),
                        ),
                      ),
                  ]),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: const Text('Usar una foto mía'),
                  onPressed: () async {
                    final file = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 88, maxWidth: 2000);
                    if (file == null) return;
                    final bytes = await file.readAsBytes();
                    if (mounted) _set(() { v.wallpaper = bytes; v.wallpaperName = file.name; });
                  },
                ),
              ]),
              _card('Texto', [
                _chips({for (final f in ['default', 'Nothing', 'Clamofte', 'Rogbold', 'Alkia']) f: f == 'default' ? 'Sistema' : f}, v.fontFamily, (x) => v.fontFamily = x),
                Slider(value: v.fontSize.clamp(13, 22), min: 13, max: 22, divisions: 9, onChanged: (x) => setState(() => v.fontSize = x)),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mostrar hora', style: TextStyle(color: Colors.white)),
                  value: v.local.showTimes,
                  onChanged: (x) => _set(() => v.local.showTimes = x),
                ),
              ]),
              _card('Mensajes temporales', [
                _chips({0: 'No', 480: '8 min', 3600: '1 hora', 86400: '1 día', 259200: '3 días', 604800: '7 días'}, v.ttl, (x) => v.ttl = x),
              ]),
              _card('Tono de llamada', [
                _chips({'nokia-ringtone': 'Nokia', 'bells': 'Bells', 'miss': 'Miss', 'oshino': 'Oshino', 'pli': 'Pli', 'pulsi': 'Pulsi', 'turip': 'Turip', 'overtime-timer': 'Overtime', 'heart-boom': 'Heart Boom'}, v.tone, (x) {
                  v.tone = x;
                  CallToneService.instance.previewIncoming(x);
                }),
              ]),
              _card('Guardar para', [
                _chips({false: 'Este chat', true: 'Todos los chats'}, v.global, (x) => v.global = x),
                if (v.global)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Para todos los chats solo se guardan forma, fuente y tono.', style: TextStyle(color: Colors.white54, fontSize: 12)),
                  ),
              ]),
            ]),
          ),
        ]),
      );
}
