// Mis plugins instalados

import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import '../models/plugin_models.dart';
import '../services/plugin_store_service.dart';
import '../services/plugin_runtime_service.dart';
import 'plugin_detail_screen.dart';

class MyPluginsScreen extends StatefulWidget {
  const MyPluginsScreen({super.key});

  @override
  State<MyPluginsScreen> createState() => _MyPluginsScreenState();
}

class _MyPluginsScreenState extends State<MyPluginsScreen> {
  final _service = PluginStoreService.instance;
  List<PluginListing> _installed = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await PluginRuntimeService.instance.load();
    final local = PluginRuntimeService.instance.installed;
    final remote = await _service.fetchInstalled();
    // Prefer local records; fall back to remote catalog entries
    final byId = {for (final p in remote) p.id: p};
    final merged = <PluginListing>[];
    for (final r in local) {
      final base = byId[r.id];
      merged.add(PluginListing(
        id: r.id,
        manifest: base?.manifest ?? PluginManifest(
          id: r.id,
          name: r.name,
          version: r.version,
          developerId: '',
          developerName: '',
          category: PluginCategory.utilities,
          description: '',
        ),
        isInstalled: true,
        installedVersion: r.version,
      ));
    }
    if (!mounted) return;
    setState(() {
      _installed = merged.isNotEmpty ? merged : remote;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: Color(0xfffc3c44)));
    }
    if (_installed.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.extension_off_rounded, size: 48, color: Colors.white.withOpacity(0.25)),
              const SizedBox(height: 16),
              Text(
                'No tienes plugins instalados',
                style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 15),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Explora la pestaña Descubrir para personalizar Nali.',
                style: TextStyle(color: Colors.white.withOpacity(0.35), fontSize: 13),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      color: const Color(0xfffc3c44),
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        itemCount: _installed.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) {
          final p = _installed[i];
          return FutureBuilder<bool>(
            future: PluginRuntimeService.instance.hasRollback(p.id),
            builder: (context, rollbackSnapshot) => LiquidGlass(
            borderRadius: BorderRadius.circular(14),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: Colors.white.withOpacity(0.08),
                child: const Icon(Icons.extension_rounded, color: Colors.white54, size: 20),
              ),
              title: Text(p.manifest.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500)),
              subtitle: Text(
                'v${p.installedVersion ?? p.manifest.version}',
                style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
              ),
              trailing: PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, color: Colors.white54),
                color: const Color(0xFF1C1C1E),
                onSelected: (value) async {
                  if (value == 'detail') {
                    Navigator.push(context, MaterialPageRoute(builder: (_) => PluginDetailScreen(pluginId: p.id, initial: p)));
                  } else if (value == 'rollback') {
                    final result = await PluginRuntimeService.instance.rollbackPlugin(p.id);
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result.message)));
                    _load();
                  } else if (value == 'uninstall') {
                    await PluginRuntimeService.instance.uninstall(p.id);
                    _load();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'detail', child: Text('Ver ficha', style: TextStyle(color: Colors.white))),
                  if (rollbackSnapshot.data == true) const PopupMenuItem(value: 'rollback', child: Text('Revertir a versión anterior', style: TextStyle(color: Colors.white))),
                  const PopupMenuItem(value: 'uninstall', child: Text('Desinstalar', style: TextStyle(color: Colors.redAccent))),
                ],
              ),
            ),
          ));
        },
      ),
    );
  }
}
