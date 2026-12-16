import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:nali/widgets/custom_app_background.dart';
import '../services/plugin_store_service.dart';

class DeveloperPluginsScreen extends StatefulWidget {
  const DeveloperPluginsScreen({super.key});
  @override State<DeveloperPluginsScreen> createState() => _DeveloperPluginsScreenState();
}

class _DeveloperPluginsScreenState extends State<DeveloperPluginsScreen> {
  final _service = PluginStoreService.instance;
  List<Map<String, dynamic>> _plugins = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try { final rows = await _service.fetchDeveloperPlugins(); if (mounted) setState(() => _plugins = rows); }
    catch (e) { if (mounted) setState(() => _error = '$e'); }
    finally { if (mounted) setState(() => _loading = false); }
  }

  Future<void> _newVersion(Map<String, dynamic> plugin) async {
    final versionController = TextEditingController();
    final changelogController = TextEditingController();
    final details = await showDialog<Map<String, String>>(context: context, builder: (dialogContext) => AlertDialog(
      backgroundColor: const Color(0xff202026),
      title: const Text('Nueva versión', style: TextStyle(color: Colors.white)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: versionController, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Versión (ej. 1.1.0)', labelStyle: TextStyle(color: Colors.white54))),
        TextField(controller: changelogController, maxLines: 3, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Cambios', labelStyle: TextStyle(color: Colors.white54))),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(dialogContext, {'version': versionController.text.trim(), 'changelog': changelogController.text.trim()}), child: const Text('Continuar'))],
    ));
    versionController.dispose(); changelogController.dispose();
    if (details == null) return;
    if (!RegExp(r'^\d+\.\d+\.\d+([+-][0-9A-Za-z.-]+)?$').hasMatch(details['version'] ?? '')) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Usa una versión semántica, por ejemplo 1.1.0.')));
      return;
    }
    final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['zip'], withData: true);
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty || file.size > 25 * 1024 * 1024) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Selecciona un ZIP válido de máximo 25 MB.')));
      return;
    }
    try {
      final versionId = await _service.uploadPluginVersion(pluginId: plugin['id'].toString(), version: details['version']!, changelog: details['changelog'] ?? '', bytes: bytes);
      final manifest = Map<String, dynamic>.from(plugin['manifest'] as Map? ?? {});
      manifest['version'] = details['version'];
      final permissions = (manifest['permissions'] is List) ? (manifest['permissions'] as List).map((e) => e.toString()).toList() : <String>[];
      final capabilities = (manifest['capabilities'] is List) ? (manifest['capabilities'] as List).map((e) => e.toString()).toList() : <String>[];
      final review = await _service.submitPluginForReview(pluginId: plugin['id'].toString(), versionId: versionId, manifest: manifest, permissions: permissions, capabilities: capabilities, sizeBytes: bytes.length, sha256: sha256.convert(bytes).toString());
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(review?['error'] == null ? 'Nueva versión enviada a Nali Guardian.' : 'Versión guardada; revisión pendiente de reintento: ${review?['error']}')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo subir la versión: $e'))); }
  }

  String _statusLabel(String status) => switch (status) {
    'draft' => 'Borrador', 'analyzing' => 'Analizando', 'pending_human_review' => 'Revisión humana',
    'approved' => 'Aprobado · listo para publicar', 'published' => 'Publicado',
    'rejected' => 'Rechazado', 'suspended' => 'Suspendido', _ => status,
  };

  @override
  Widget build(BuildContext context) => CustomAppBackground(child: Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: Colors.white, title: const Text('Mis plugins'), actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
    body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: const TextStyle(color: Colors.white70)))) : RefreshIndicator(
      onRefresh: _load,
      child: _plugins.isEmpty ? ListView(children: const [SizedBox(height: 160), Center(child: Text('Todavía no has enviado plugins.', style: TextStyle(color: Colors.white60)))]) : ListView.separated(
        padding: const EdgeInsets.all(16), itemCount: _plugins.length, separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, index) {
          final p = _plugins[index];
          final latest = p['latest_version'] as Map<String, dynamic>?;
          final status = (latest?['status'] ?? p['status'] ?? 'draft').toString();
          final version = (latest?['version'] ?? p['current_version'] ?? '—').toString();
          final canPublish = status == 'approved';
          return Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: const Color(0xdd202027), borderRadius: BorderRadius.circular(18), border: Border.all(color: Colors.white12)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text((p['name'] ?? 'Plugin').toString(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16))), Text('v$version', style: const TextStyle(color: Colors.white54, fontSize: 12))]),
            const SizedBox(height: 5), Text((p['description'] ?? '').toString(), style: const TextStyle(color: Colors.white60, fontSize: 13)),
            const SizedBox(height: 10), Text(_statusLabel(status), style: TextStyle(color: canPublish ? Colors.greenAccent : status == 'rejected' ? Colors.redAccent : Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8), Text('${p['download_count'] ?? 0} descargas · ${p['rating_count'] ?? 0} valoraciones', style: const TextStyle(color: Colors.white38, fontSize: 11)),
            Wrap(alignment: WrapAlignment.end, spacing: 6, children: [TextButton.icon(onPressed: () => _newVersion(p), icon: const Icon(Icons.upload_file), label: const Text('Nueva versión')), if (canPublish && latest != null) FilledButton.icon(onPressed: () async {
              try { await _service.publishApprovedPlugin(pluginId: p['id'].toString(), versionId: latest['id'].toString()); await _load(); if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Plugin publicado en la tienda.'))); }
              catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo publicar: $e'))); }
            }, icon: const Icon(Icons.publish), label: const Text('Publicar'))]),
          ]));
        },
      ),
    ),
  ));
}
