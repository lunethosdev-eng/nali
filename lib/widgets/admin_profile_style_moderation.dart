import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/supabase_service.dart';
import 'liquid_glass.dart';

/// Owner-only moderation queue for community profile styles.
/// Database RLS remains the authority; the client never uses a service key.
class AdminProfileStyleModerationPanel extends StatefulWidget {
  const AdminProfileStyleModerationPanel({super.key});

  @override
  State<AdminProfileStyleModerationPanel> createState() =>
      _AdminProfileStyleModerationPanelState();
}

class _AdminProfileStyleModerationPanelState
    extends State<AdminProfileStyleModerationPanel> {
  final _client = Supabase.instance.client;
  List<Map<String, dynamic>> _pending = [];
  bool _loading = true;
  String? _error;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!SupabaseService.isOwner) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _client
          .from('profile_styles')
          .select(
              'id,author_id,name,style_key,description,preview_url,style_config,created_at')
          .eq('status', 'pending')
          .order('created_at', ascending: true)
          .limit(100);
      if (!mounted) return;
      setState(() => _pending = List<Map<String, dynamic>>.from(rows));
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _friendlyError(Object error) {
    final raw = error.toString();
    if (raw.contains('permission') || raw.contains('42501')) {
      return 'La base de datos todavía no permite la moderación. Ejecuta el SQL incluido en este parche.';
    }
    if (raw.contains('profile_styles')) {
      return 'No se pudo consultar profile_styles. Comprueba que la tabla exista y ejecuta la migración incluida.';
    }
    return raw;
  }

  Future<void> _review(Map<String, dynamic> style, String status) async {
    final id = style['id']?.toString();
    if (id == null || id.isEmpty || _busy.contains(id)) return;
    final approved = status == 'published';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xff19191f),
        title: Text(approved ? 'Aprobar estilo' : 'Rechazar estilo',
            style: const TextStyle(color: Colors.white)),
        content: Text(
          approved
              ? '“${style['name'] ?? 'Este estilo'}” aparecerá en el marketplace.'
              : '“${style['name'] ?? 'Este estilo'}” no se publicará.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor:
                    approved ? const Color(0xff4c9b78) : const Color(0xffb94e58)),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(approved ? 'Aprobar' : 'Rechazar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy.add(id));
    try {
      final result = await _client
          .from('profile_styles')
          .update({'status': status})
          .eq('id', id)
          .eq('status', 'pending')
          .select('id')
          .maybeSingle();
      if (result == null) {
        throw StateError('El estilo ya fue revisado o dejó de estar pendiente.');
      }
      if (!mounted) return;
      setState(() => _pending.removeWhere((item) => item['id'].toString() == id));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(approved ? 'Estilo publicado.' : 'Estilo rechazado.'),
      ));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo revisar: ${_friendlyError(error)}')));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(
            child: Text('${_pending.length} estilos pendientes',
                style: const TextStyle(color: Colors.white60, fontSize: 12)),
          ),
          IconButton(
            tooltip: 'Actualizar',
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
          ),
        ]),
        if (_error != null)
          LiquidGlass(
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(_error!,
                  style: const TextStyle(color: Color(0xffffa5a5), fontSize: 12)),
            ),
          )
        else if (_pending.isEmpty)
          LiquidGlass(
            borderRadius: BorderRadius.circular(14),
            child: const Padding(
              padding: EdgeInsets.all(18),
              child: Row(children: [
                Icon(Icons.check_circle_outline, color: Colors.white38),
                SizedBox(width: 10),
                Expanded(
                  child: Text('No hay estilos esperando revisión.',
                      style: TextStyle(color: Colors.white60)),
                ),
              ]),
            ),
          )
        else
          ..._pending.map(_buildStyleCard),
      ],
    );
  }

  Widget _buildStyleCard(Map<String, dynamic> style) {
    final id = style['id'].toString();
    final preview = style['preview_url']?.toString() ?? '';
    final busy = _busy.contains(id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LiquidGlass(
        blur: 14,
        opacity: .08,
        borderRadius: BorderRadius.circular(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (preview.startsWith('https://'))
            ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
              child: Image.network(preview,
                  width: double.infinity,
                  height: 150,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox(height: 12)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 6),
            child: Text(style['name']?.toString() ?? 'Estilo sin nombre',
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 16)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Text(
              '${style['style_key'] ?? 'sin ID'} · autor ${style['author_id']?.toString().substring(0, 8) ?? 'desconocido'}',
              style: const TextStyle(color: Colors.white38, fontSize: 10),
            ),
          ),
          if ((style['description']?.toString() ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
              child: Text(style['description'].toString(),
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ),
          if (style['style_config'] != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
              child: Text('Configuración: ${style['style_config']}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white30, fontSize: 10)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
            child: Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: busy ? null : () => _review(style, 'rejected'),
                  icon: const Icon(Icons.close_rounded, size: 17),
                  label: const Text('Rechazar'),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xffff9299)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: busy ? null : () => _review(style, 'published'),
                  icon: const Icon(Icons.check_rounded, size: 17),
                  label: const Text('Aprobar'),
                  style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xff367d61)),
                ),
              ),
            ]),
          ),
          if (busy)
            const LinearProgressIndicator(minHeight: 2, color: Color(0xff75c9a4)),
        ]),
      ),
    );
  }
}
