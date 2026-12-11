import 'dart:convert';
// Nali AI Studio — assisted plugin creation (Phase 4 foundation)
// All AI calls go through nali-ai-router Edge Function.

import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/custom_app_background.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AiStudioScreen extends StatefulWidget {
  const AiStudioScreen({super.key});

  @override
  State<AiStudioScreen> createState() => _AiStudioScreenState();
}

class _AiStudioScreenState extends State<AiStudioScreen> {
  final _promptCtrl = TextEditingController();
  final _resultCtrl = TextEditingController();
  bool _loading = false;
  String? _lastProvider;
  String? _lastModel;
  List<String> _detectedPermissions = [];
  List<String> _detectedCapabilities = [];

  Future<void> _generate() async {
    final prompt = _promptCtrl.text.trim();
    if (prompt.isEmpty) return;

    setState(() {
      _loading = true;
      _resultCtrl.text = '';
    });

    try {
      final res = await Supabase.instance.client.functions.invoke(
        'nali-ai-router',
        body: {
          'profile': 'balanced',
          'operation': 'ai_studio_generate',
          'messages': [
            {
              'role': 'system',
              'content':
                  'Eres el asistente de Nali AI Studio. Creas plugins DECLARATIVOS para Nali (plugin.json + assets/). '
                  'NUNCA generes código ejecutable, DEX, JS ni scripts. '
                  'Responde en este orden: 1) Resumen 2) plugin.json completo válido 3) Lista de assets sugeridos 4) Permisos/capabilities 5) Pasos de prueba. '
                  'Capacidades permitidas: ui.theme, ui.home_widgets, ui.icons, audio.visualizer, player.extension, lyrics.provider, music.provider, social, utility. '
                  'Si el usuario pide un proveedor musical, incluye un bloque providers[] con endpoint, kind (music|lyrics), paths y headers de ejemplo.',
            },
            {'role': 'user', 'content': prompt},
          ],
        },
      );

      if (res.status == 200 && res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);
        _lastProvider = data['provider']?.toString();
        _lastModel = data['model']?.toString();
        final choices = data['choices'] as List?;
        String content = data.toString();
        if (choices != null && choices.isNotEmpty) {
          final first = choices[0];
          if (first is Map) {
            final message = first['message'];
            if (message is Map && message['content'] != null) {
              content = message['content'].toString();
            } else if (message != null) {
              content = message.toString();
            }
          }
        }
        _resultCtrl.text = content;
        _extractManifestHints(content);
      } else {
        _resultCtrl.text = 'Error: ${res.data ?? res.status}';
      }
    } catch (e) {
      _resultCtrl.text =
          'No se pudo contactar con el router de IA.\nAsegúrate de haber configurado GROQ_API_KEY y/o OPENROUTER_API_KEY en Supabase Secrets.\n\n$e';
    }

    if (mounted) setState(() => _loading = false);
  }


  void _extractManifestHints(String content) {
    final perms = <String>{};
    final caps = <String>{};
    // Try fenced JSON first
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```', multiLine: true);
    final matches = fence.allMatches(content);
    final blobs = <String>[
      for (final m in matches) m.group(1) ?? '',
      content,
    ];
    for (final blob in blobs) {
      try {
        final start = blob.indexOf('{');
        final end = blob.lastIndexOf('}');
        if (start < 0 || end <= start) continue;
        final decoded = jsonDecode(blob.substring(start, end + 1));
        if (decoded is Map) {
          final p = decoded['permissions'];
          final c = decoded['capabilities'];
          if (p is List) perms.addAll(p.map((e) => e.toString()));
          if (c is List) caps.addAll(c.map((e) => e.toString()));
          // Infer from providers block
          if (decoded['providers'] is List) {
            for (final prov in decoded['providers'] as List) {
              if (prov is Map) {
                final kind = (prov['kind'] ?? '').toString();
                if (kind == 'music') caps.add('music.provider');
                if (kind == 'lyrics') caps.add('lyrics.provider');
              }
            }
          }
        }
      } catch (_) {}
    }
    setState(() {
      _detectedPermissions = perms.toList()..sort();
      _detectedCapabilities = caps.toList()..sort();
    });
  }

  @override
  void dispose() {
    _promptCtrl.dispose();
    _resultCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomAppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: const Text(
            'Nali AI Studio',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
          children: [
            LiquidGlass(
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Describe lo que quieres construir',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Ejemplos: “tema oscuro con animación de ondas”, '
                      '“visualizador de audio circular”, “proveedor de letras”.',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.45),
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _promptCtrl,
                      maxLines: 4,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Escribe aquí…',
                        hintStyle:
                            TextStyle(color: Colors.white.withOpacity(0.3)),
                        border: InputBorder.none,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xfffc3c44),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _loading ? null : _generate,
                child: _loading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text(
                        'Generar con IA',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
              ),
            ),
            if (_lastProvider != null) ...[
              const SizedBox(height: 8),
              Text(
                'Proveedor: $_lastProvider · Modelo: $_lastModel',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.4),
                  fontSize: 11,
                ),
              ),
            ],
            const SizedBox(height: 18),
            const Text(
              'Resultado',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 8),
            LiquidGlass(
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: TextField(
                  controller: _resultCtrl,
                  maxLines: 18,
                  readOnly: true,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.85),
                    fontSize: 13,
                    height: 1.4,
                  ),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                  ),
                ),
              ),
            ),
            if (_detectedPermissions.isNotEmpty ||
                _detectedCapabilities.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Permisos / capabilities detectados automáticamente',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.55),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final permission in _detectedPermissions)
                    Chip(
                      label: Text(
                        permission,
                        style:
                            const TextStyle(fontSize: 11, color: Colors.white),
                      ),
                      backgroundColor:
                          const Color(0xfffc3c44).withOpacity(0.35),
                      side: BorderSide.none,
                      visualDensity: VisualDensity.compact,
                    ),
                  for (final capability in _detectedCapabilities)
                    Chip(
                      label: Text(
                        capability,
                        style:
                            const TextStyle(fontSize: 11, color: Colors.white),
                      ),
                      backgroundColor: Colors.white.withOpacity(0.12),
                      side: BorderSide.none,
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
