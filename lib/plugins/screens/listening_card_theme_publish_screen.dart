import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:nali/widgets/custom_app_background.dart';
import 'package:nali/widgets/liquid_glass.dart';

class ListeningCardThemePublishScreen extends StatefulWidget {
  const ListeningCardThemePublishScreen({super.key});

  @override
  State<ListeningCardThemePublishScreen> createState() =>
      _ListeningCardThemePublishScreenState();
}

class _ListeningCardThemePublishScreenState
    extends State<ListeningCardThemePublishScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();

  final _colors = <Color>[
    const Color(0xfffc3c44),
    const Color(0xff17171d),
    const Color(0xff292934),
  ];

  final _palette = <Color>[
    const Color(0xfffc3c44),
    const Color(0xff6c8cff),
    const Color(0xffff8a4c),
    const Color(0xff2ee6a6),
    const Color(0xffb07cff),
    const Color(0xffe6c46a),
    const Color(0xfff078a5),
    const Color(0xffe8e8ef),
  ];

  bool _sending = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    if (_name.text.trim().isEmpty || _description.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Completa el nombre y la descripción.'),
        ),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      final response =
          await Supabase.instance.client.functions.invoke(
        'nali-publish-listening-theme',
        body: {
          'name': _name.text.trim(),
          'description': _description.text.trim(),
          'theme': {
            'accent': _colors[0].value,
            'surface': _colors[1].value,
            'surface_alt': _colors[2].value,
            'radius': 20,
            'glass_opacity': 0.18,
          },
        },
      );

      if (response.status < 200 || response.status >= 300) {
        final data = response.data;
        final error = data is Map ? data['error'] : data;
        throw Exception(error?.toString() ?? 'No se pudo enviar a revisión');
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tema enviado a revisión de Nali Guardian.'),
        ),
      );
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error')),
      );
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return CustomAppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const Text(
            'Publicar tema Listening Card',
            style: TextStyle(color: Colors.white),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            LiquidGlass(
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Vista previa',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: _colors[1],
                        border: Border.all(color: Colors.white24),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: _colors[2],
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Icon(
                              Icons.music_note,
                              color: _colors[0],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'LISTENING',
                                  style: TextStyle(
                                    color: _colors[0],
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const Text(
                                  'Track title',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const Text(
                                  'Artist name',
                                  style: TextStyle(color: Colors.white60),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            _field('Nombre del tema', _name),
            _field('Descripción', _description, maxLines: 3),
            const SizedBox(height: 12),
            const Text(
              'Color de acento',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final color in _palette)
                  GestureDetector(
                    onTap: () => setState(() => _colors[0] = color),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: _colors[0] == color
                            ? Border.all(color: Colors.white, width: 3)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            SizedBox(
              height: 50,
              child: ElevatedButton(
                onPressed: _sending ? null : _publish,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xfffc3c44),
                  foregroundColor: Colors.white,
                ),
                child: _sending
                    ? const CircularProgressIndicator(color: Colors.white)
                    : const Text('Enviar a revisión'),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Los temas se publican solo después de la revisión de seguridad. '
              'No se ejecuta código de terceros: el tema usa propiedades '
              'visuales declarativas.',
              style: TextStyle(
                color: Colors.white.withOpacity(0.45),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(12),
        child: TextField(
          controller: controller,
          maxLines: maxLines,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: const TextStyle(color: Colors.white54),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.all(14),
          ),
        ),
      ),
    );
  }
}
