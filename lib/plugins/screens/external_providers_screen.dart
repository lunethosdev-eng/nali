// Proveedores externos instalados vía plugins
// Se muestra también dentro de Ajustes → Proveedores

import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/custom_app_background.dart';
import 'package:nali/services/custom_provider_service.dart';
import '../services/plugin_runtime_service.dart';

class ExternalProvidersScreen extends StatefulWidget {
  const ExternalProvidersScreen({super.key});

  @override
  State<ExternalProvidersScreen> createState() => _ExternalProvidersScreenState();
}

class _ExternalProvidersScreenState extends State<ExternalProvidersScreen> {
  bool _loading = true;
  List<CustomProviderConfig> _pluginProviders = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await CustomProviderService.instance.load();
    await PluginRuntimeService.instance.load();
    final all = CustomProviderService.instance.providers;
    setState(() {
      _pluginProviders = all.where((p) => p.id.startsWith('plugin.')).toList();
      _loading = false;
    });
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
            'Proveedores externos',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator(color: Color(0xfffc3c44)))
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
                children: [
                  LiquidGlass(
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Los plugins pueden registrar proveedores de streaming, letras o metadatos. '
                        'Aparecen aquí automáticamente al instalar el plugin. Al desinstalarlo se eliminan.',
                        style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 13, height: 1.4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_pluginProviders.isEmpty)
                    LiquidGlass(
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'No hay proveedores de plugins instalados.\nInstala un plugin de categoría Audio / Utilities que declare proveedores.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 13),
                        ),
                      ),
                    )
                  else
                    ..._pluginProviders.map((p) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: LiquidGlass(
                          borderRadius: BorderRadius.circular(14),
                          child: SwitchListTile(
                            activeColor: const Color(0xfffc3c44),
                            title: Text(p.name, style: const TextStyle(color: Colors.white)),
                            subtitle: Text(
                              '${p.kind} · prioridad ${p.priority}',
                              style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
                            ),
                            value: p.enabled,
                            onChanged: (v) async {
                              await CustomProviderService.instance.setEnabled(p.id, v);
                              _load();
                            },
                          ),
                        ),
                      );
                    }),
                ],
              ),
      ),
    );
  }
}
