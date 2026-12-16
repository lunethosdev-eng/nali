import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:nali/widgets/custom_app_background.dart';
import '../models/plugin_models.dart';
import '../services/plugin_store_service.dart';

/// Real developer submission flow: draft -> private ZIP upload -> Guardian review.
/// Plugin packages remain declarative; arbitrary executable code is not accepted.
class PluginPublishScreen extends StatefulWidget {
  const PluginPublishScreen({super.key});
  @override
  State<PluginPublishScreen> createState() => _PluginPublishScreenState();
}

class _PluginPublishScreenState extends State<PluginPublishScreen> {
  final _service = PluginStoreService.instance;
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _version = TextEditingController(text: '1.0.0');
  final _changelog = TextEditingController();
  final _manifest = TextEditingController(text: '{\n  "schema_version": 1,\n  "capabilities": [],\n  "permissions": [],\n  "assets": []\n}');
  PluginCategory _category = PluginCategory.utilities;
  PlatformFile? _package;
  bool _busy = false;
  String? _status;

  @override
  void dispose() {
    _name.dispose(); _description.dispose(); _version.dispose();
    _changelog.dispose(); _manifest.dispose();
    super.dispose();
  }

  Future<void> _pickPackage() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom, allowedExtensions: const ['zip'], withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    if (file.size > 25 * 1024 * 1024) {
      setState(() => _status = 'El ZIP supera el límite de 25 MB.');
      return;
    }
    if (file.bytes == null || file.bytes!.isEmpty) {
      setState(() => _status = 'No se pudo leer el ZIP. Vuelve a seleccionarlo.');
      return;
    }
    setState(() { _package = file; _status = null; });
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_name.text.trim().isEmpty || _description.text.trim().isEmpty || _package?.bytes == null) {
      setState(() => _status = 'Completa el nombre, descripción y selecciona el ZIP del plugin.');
      return;
    }
    if (!RegExp(r'^\d+\.\d+\.\d+([+-][0-9A-Za-z.-]+)?$').hasMatch(_version.text.trim())) {
      setState(() => _status = 'Usa una versión semántica, por ejemplo 1.0.0.');
      return;
    }
    Map<String, dynamic> manifest;
    try {
      final decoded = jsonDecode(_manifest.text);
      if (decoded is! Map) throw const FormatException('El manifiesto debe ser un objeto JSON.');
      manifest = Map<String, dynamic>.from(decoded);
    } catch (e) {
      setState(() => _status = 'plugin.json no es válido: $e');
      return;
    }
    setState(() { _busy = true; _status = 'Creando borrador…'; });
    try {
      manifest['name'] = manifest['name'] ?? _name.text.trim();
      manifest['version'] = _version.text.trim();
      manifest['category'] = _category.databaseKey;
      final pluginId = await _service.createDraftPlugin(
        name: _name.text.trim(), description: _description.text.trim(),
        category: _category, manifest: manifest,
      );
      if (!mounted) return;
      setState(() => _status = 'Subiendo paquete privado…');
      final versionId = await _service.uploadPluginVersion(
        pluginId: pluginId, version: _version.text.trim(),
        changelog: _changelog.text.trim(), bytes: _package!.bytes!,
      );
      if (!mounted) return;
      setState(() => _status = 'Enviando a Nali Guardian…');
      final permissions = (manifest['permissions'] is List)
          ? (manifest['permissions'] as List).map((e) => e.toString()).toList() : <String>[];
      final capabilities = (manifest['capabilities'] is List)
          ? (manifest['capabilities'] as List).map((e) => e.toString()).toList() : <String>[];
      final review = await _service.submitPluginForReview(
        pluginId: pluginId, versionId: versionId, manifest: manifest,
        permissions: permissions, capabilities: capabilities,
        sizeBytes: _package!.size,
        sha256: sha256.convert(_package!.bytes!).toString(),
      );
      if (!mounted) return;
      if (review == null || review['error'] != null) {
        setState(() => _status = 'El borrador y ZIP quedaron guardados, pero Guardian no confirmó la revisión. Detalle: ${review?['error'] ?? 'sin respuesta'}. Puedes reintentar desde Mis plugins.');
      } else {
        setState(() => _status = 'Enviado a revisión. Estado: ${review['status'] ?? review['decision'] ?? 'recibido'}. ID: $pluginId');
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Plugin enviado a revisión de Nali Guardian.')));
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'No se pudo completar la publicación: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => CustomAppBackground(child: Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: Colors.white, title: const Text('Publicar plugin')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Borrador y revisión', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      const Text('El ZIP se almacena en privado. Nali Guardian comprueba propietario, firma ZIP, tamaño y SHA-256, y analiza manifiesto, permisos y capacidades. La aprobación automática no publica hasta que confirmes.', style: TextStyle(color: Colors.white60, height: 1.4)),
      const SizedBox(height: 18),
      _field(_name, 'Nombre del plugin'),
      _field(_description, 'Descripción', maxLines: 3),
      DropdownButtonFormField<PluginCategory>(
        value: _category, dropdownColor: const Color(0xff25252d),
        decoration: _decoration('Categoría'), style: const TextStyle(color: Colors.white),
        items: PluginCategory.values.map((c) => DropdownMenuItem(value: c, child: Text(c.databaseKey))).toList(),
        onChanged: _busy ? null : (v) => setState(() => _category = v ?? PluginCategory.utilities),
      ),
      const SizedBox(height: 12),
      Row(children: [Expanded(child: _field(_version, 'Versión')), const SizedBox(width: 10), Expanded(child: _field(_changelog, 'Cambios', maxLines: 1))]),
      const SizedBox(height: 12),
      _field(_manifest, 'plugin.json · manifiesto declarativo', maxLines: 9, mono: true),
      const SizedBox(height: 12),
      OutlinedButton.icon(onPressed: _busy ? null : _pickPackage, icon: const Icon(Icons.folder_zip_outlined), label: Text(_package?.name ?? 'Seleccionar paquete ZIP')),
      const SizedBox(height: 8),
      if (_status != null) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(12)), child: Text(_status!, style: const TextStyle(color: Colors.white70))),
      const SizedBox(height: 16),
      FilledButton.icon(onPressed: _busy ? null : _submit, icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.verified_outlined), label: Text(_busy ? 'Procesando…' : 'Enviar a revisión')),
    ]),
  ));

  InputDecoration _decoration(String label) => InputDecoration(labelText: label, labelStyle: const TextStyle(color: Colors.white54), filled: true, fillColor: Colors.white10, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none));
  Widget _field(TextEditingController controller, String label, {int maxLines = 1, bool mono = false}) => Padding(padding: const EdgeInsets.only(bottom: 12), child: TextField(controller: controller, maxLines: maxLines, style: TextStyle(color: Colors.white, fontFamily: mono ? 'monospace' : null, fontSize: mono ? 12 : 14), decoration: _decoration(label)));
}
