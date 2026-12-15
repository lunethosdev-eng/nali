import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../widgets/liquid_glass.dart';

class DeveloperApplicationsAdminScreen extends StatefulWidget {
  const DeveloperApplicationsAdminScreen({super.key});
  @override
  State<DeveloperApplicationsAdminScreen> createState() => _DeveloperApplicationsAdminScreenState();
}

class _DeveloperApplicationsAdminScreenState extends State<DeveloperApplicationsAdminScreen> {
  final _client = Supabase.instance.client;
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final response = await _client.functions.invoke('nali-developer-review', body: {'action': 'list'});
      if (response.status < 200 || response.status >= 300) throw StateError('${response.data}');
      final rows = response.data is Map ? response.data['applications'] : null;
      _items = rows is List ? rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : [];
    } catch (e) { _error = e.toString(); }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _review(Map<String, dynamic> item, String decision) async {
    String reason = '';
    if (decision == 'rejected') {
      final controller = TextEditingController();
      final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xff17171c), title: const Text('Rechazar solicitud', style: TextStyle(color: Colors.white)),
        content: TextField(controller: controller, maxLines: 3, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(hintText: 'Motivo (opcional)', hintStyle: TextStyle(color: Colors.white38))),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')), TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Rechazar'))],
      ));
      if (accepted != true) { controller.dispose(); return; }
      reason = controller.text.trim(); controller.dispose();
    } else {
      final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xff17171c), title: const Text('Aprobar desarrollador', style: TextStyle(color: Colors.white)),
        content: Text('Aprobar a ${item['public_name']}? El permiso se activa inmediatamente.', style: const TextStyle(color: Colors.white70)),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')), TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Aprobar'))],
      ));
      if (accepted != true) return;
    }
    try {
      final response = await _client.functions.invoke('nali-developer-review', body: {'action': 'review', 'id': item['id'], 'decision': decision, 'reason': reason});
      if (response.status < 200 || response.status >= 300) throw StateError('${response.data}');
      final data = response.data is Map ? Map<String, dynamic>.from(response.data as Map) : <String, dynamic>{};
      final email = data['email'] is Map ? Map<String, dynamic>.from(data['email'] as Map) : <String, dynamic>{};
      final applicantSent = email['applicant_sent'] == true;
      final adminSent = email['admin_sent'] == true;
      final message = applicantSent && adminSent
          ? 'Solicitud actualizada. Se enviaron los dos correos.'
          : data['status'] != null
              ? 'Solicitud actualizada. Correo solicitante: ${applicantSent ? "enviado" : "pendiente"}; correo administrador: ${adminSent ? "enviado" : "pendiente"}. Revisa Resend si falla.'
              : 'Solicitud actualizada.';
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo revisar: $e'))); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff09090d), appBar: AppBar(backgroundColor: Colors.transparent, title: const Text('Solicitudes de desarrollador', style: TextStyle(color: Colors.white)), actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded, color: Colors.white))]),
    body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null ? Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent))) : RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Puedes revisar y decidir en cualquier momento. Las 24 horas son un objetivo de revisión, no una espera obligatoria.', style: TextStyle(color: Colors.white54)),
      const SizedBox(height: 14),
      if (_items.isEmpty) const Text('No hay solicitudes.', style: TextStyle(color: Colors.white54)),
      for (final item in _items) Padding(padding: const EdgeInsets.only(bottom: 10), child: LiquidGlass(borderRadius: BorderRadius.circular(16), child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Text(item['public_name']?.toString() ?? 'Developer', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16))), Text(item['status']?.toString() ?? 'pending', style: const TextStyle(color: Colors.white54, fontSize: 11))]),
        const SizedBox(height: 6), Text(item['email']?.toString() ?? '', style: const TextStyle(color: Colors.white70)),
        const SizedBox(height: 8), Text(item['intent']?.toString() ?? '', style: const TextStyle(color: Colors.white)),
        if ((item['previous_experience'] ?? '').toString().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(item['previous_experience'].toString(), style: const TextStyle(color: Colors.white54))),
        Padding(padding: const EdgeInsets.only(top: 6), child: Text('Enviada: ${item['created_at'] ?? '—'}', style: const TextStyle(color: Colors.white38, fontSize: 10))),
        if (item['status'] == 'pending') Row(children: [Expanded(child: OutlinedButton(onPressed: () => _review(item, 'rejected'), child: const Text('Rechazar'))), const SizedBox(width: 8), Expanded(child: FilledButton(onPressed: () => _review(item, 'approved'), child: const Text('Aprobar')))]),
      ]))))
    ])),
  );
}
