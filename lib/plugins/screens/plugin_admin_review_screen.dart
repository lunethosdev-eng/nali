import 'package:flutter/material.dart';
import 'package:nali/widgets/custom_app_background.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class PluginAdminReviewScreen extends StatefulWidget {
  const PluginAdminReviewScreen({super.key});
  @override State<PluginAdminReviewScreen> createState() => _PluginAdminReviewScreenState();
}

class _PluginAdminReviewScreenState extends State<PluginAdminReviewScreen> {
  final _db = Supabase.instance.client;
  List<Map<String, dynamic>> _queue = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final response = await _db.functions.invoke('nali-plugin-review', body: {'action': 'list'});
      if (response.status != 200 || response.data is! Map) throw StateError('No autorizado o respuesta inválida: ${response.data}');
      final rows = (response.data['queue'] as List? ?? const []);
      if (mounted) setState(() => _queue = rows.map((e) => Map<String, dynamic>.from(e)).toList());
    } catch (e) { if (mounted) setState(() => _error = '$e'); }
    finally { if (mounted) setState(() => _loading = false); }
  }

  Future<void> _review(Map<String, dynamic> item, String decision) async {
    final reason = TextEditingController();
    final accepted = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      backgroundColor: const Color(0xff202026),
      title: Text(decision == 'approved' ? 'Aprobar versión' : 'Rechazar versión', style: const TextStyle(color: Colors.white)),
      content: TextField(controller: reason, maxLines: 3, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Nota para el desarrollador (opcional)', labelStyle: TextStyle(color: Colors.white54))),
      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Confirmar'))],
    ));
    if (accepted != true) { reason.dispose(); return; }
    try {
      final response = await _db.functions.invoke('nali-plugin-review', body: {'action': 'review', 'version_id': item['id'], 'decision': decision, 'reason': reason.text.trim()});
      if (response.status != 200) throw StateError('${response.data}');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(decision == 'approved' ? 'Versión aprobada. El desarrollador ya puede publicarla.' : 'Versión rechazada.')));
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo revisar: $e'))); }
    finally { reason.dispose(); }
  }

  @override
  Widget build(BuildContext context) => CustomAppBackground(child: Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: Colors.white, title: const Text('Revisión de plugins'), actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
    body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Acceso administrativo no disponible. $_error', style: const TextStyle(color: Colors.white70)))) : _queue.isEmpty ? const Center(child: Text('No hay plugins pendientes de revisión humana.', style: TextStyle(color: Colors.white60))) : ListView.separated(
      padding: const EdgeInsets.all(16), itemCount: _queue.length, separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, index) {
        final item = _queue[index];
        final scan = item['scan'] as Map<String, dynamic>? ?? {};
        final findings = (scan['findings'] as List? ?? const []).map((e) => e.toString()).toList();
        return Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: const Color(0xdd202027), borderRadius: BorderRadius.circular(18), border: Border.all(color: Colors.white12)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text((item['plugin_name'] ?? item['plugin_id']).toString(), style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
          Text('v${item['version']} · ${item['developer_name']}', style: const TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 8), Text((item['plugin_description'] ?? '').toString(), style: const TextStyle(color: Colors.white70, fontSize: 13)),
          const SizedBox(height: 8), Text('Riesgo: ${item['risk_level'] ?? 'moderate'} · Confianza: ${scan['confidence'] ?? '—'}', style: const TextStyle(color: Colors.amberAccent, fontSize: 12)),
          if (findings.isNotEmpty) ...[const SizedBox(height: 6), for (final finding in findings.take(6)) Padding(padding: const EdgeInsets.only(bottom: 3), child: Text('• $finding', style: const TextStyle(color: Colors.white60, fontSize: 12)))],
          const SizedBox(height: 12), Row(children: [Expanded(child: OutlinedButton(onPressed: () => _review(item, 'rejected'), child: const Text('Rechazar'))), const SizedBox(width: 10), Expanded(child: FilledButton(onPressed: () => _review(item, 'approved'), child: const Text('Aprobar')))]),
        ]));
      },
    ),
  ));
}
