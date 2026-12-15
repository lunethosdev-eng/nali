// Centro de seguridad / Nali Guardian view for the user

import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/custom_app_background.dart';
import '../services/plugin_store_service.dart';
import '../models/plugin_models.dart';

class SecurityCenterScreen extends StatefulWidget {
  const SecurityCenterScreen({super.key});

  @override
  State<SecurityCenterScreen> createState() => _SecurityCenterScreenState();
}

class _SecurityCenterScreenState extends State<SecurityCenterScreen> {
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
    final list = await _service.fetchInstalled();
    if (!mounted) return;
    setState(() {
      _installed = list;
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
          title: const Text('Centro de seguridad', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.shield_rounded, color: Color(0xfffc3c44)),
                              SizedBox(width: 10),
                              Text('Nali Guardian', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Gestiona permisos, revisa plugins activos y revoca acceso cuando lo necesites. Los plugins comunitarios son declarativos y no ejecutan código arbitrario.',
                            style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 13, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text('Plugins activos', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 10),
                  if (_installed.isEmpty)
                    LiquidGlass(
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'No hay plugins instalados. Cuando instales extensiones aparecerán aquí con sus permisos.',
                          style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 13),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  else
                    ..._installed.map((p) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: LiquidGlass(
                            borderRadius: BorderRadius.circular(14),
                            child: ListTile(
                              leading: const Icon(Icons.extension_rounded, color: Colors.white54),
                              title: Text(p.manifest.name, style: const TextStyle(color: Colors.white)),
                              subtitle: Text(
                                p.manifest.permissions.isEmpty
                                    ? 'Sin permisos especiales'
                                    : '${p.manifest.permissions.length} permiso(s)',
                                style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
                              ),
                              trailing: TextButton(
                                onPressed: () async {
                                  await _service.uninstall(p.id);
                                  _load();
                                },
                                child: const Text('Desactivar', style: TextStyle(color: Colors.redAccent, fontSize: 13)),
                              ),
                            ),
                          ),
                        )),
                  const SizedBox(height: 24),
                  const Text('Alertas de seguridad', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 10),
                  LiquidGlass(
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No hay alertas activas. Cuando Nali Guardian detecte riesgos o un administrador suspenda una versión, se mostrará aquí.',
                        style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 13, height: 1.4),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
