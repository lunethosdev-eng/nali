// Plugin detail / ficha

import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/custom_app_background.dart';
import '../models/plugin_models.dart';
import '../services/plugin_store_service.dart';
import '../services/plugin_runtime_service.dart';

class PluginDetailScreen extends StatefulWidget {
  final String pluginId;
  final PluginListing? initial;

  const PluginDetailScreen({super.key, required this.pluginId, this.initial});

  @override
  State<PluginDetailScreen> createState() => _PluginDetailScreenState();
}

class _PluginDetailScreenState extends State<PluginDetailScreen> {
  final _service = PluginStoreService.instance;
  PluginListing? _plugin;
  List<PluginReview> _reviews = [];
  bool _loading = true;
  bool _installing = false;

  @override
  void initState() {
    super.initState();
    _plugin = widget.initial;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final p = await _service.getPlugin(widget.pluginId);
    final r = await _service.fetchReviews(widget.pluginId);
    if (!mounted) return;
    setState(() {
      _plugin = p ?? widget.initial;
      _reviews = r;
      _loading = false;
    });
  }

  Future<void> _install() async {
    if (_plugin == null) return;
    setState(() => _installing = true);
    final result = await PluginRuntimeService.instance.installPlugin(_plugin!.id);
    if (!mounted) return;
    setState(() => _installing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor: result.ok ? Colors.green.shade800 : Colors.red.shade800,
      ),
    );
    if (result.ok) _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = _plugin;
    return CustomAppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(
            p?.manifest.name ?? 'Plugin',
            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
          ),
        ),
        body: _loading && p == null
            ? const Center(child: CircularProgressIndicator(color: Color(0xfffc3c44)))
            : p == null
                ? const Center(child: Text('Plugin no encontrado', style: TextStyle(color: Colors.white54)))
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                    children: [
                      // Header
                      LiquidGlass(
                        borderRadius: BorderRadius.circular(18),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  color: Colors.white.withOpacity(0.08),
                                ),
                                child: const Icon(Icons.extension_rounded, color: Colors.white38, size: 32),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.manifest.name,
                                      style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      p.manifest.developerName,
                                      style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 13),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'v${p.manifest.version} · ★ ${p.averageRating.toStringAsFixed(1)} (${p.ratingCount})',
                                      style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 12),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      // Install button
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xfffc3c44),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          onPressed: _installing ? null : _install,
                          child: _installing
                              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : Text(p.isInstalled ? 'Abrir / Actualizar' : 'Instalar', style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                      ),
                      const SizedBox(height: 20),
                      // Description
                      _section('Descripción'),
                      const SizedBox(height: 8),
                      Text(
                        p.manifest.description.isEmpty ? 'Sin descripción.' : p.manifest.description,
                        style: TextStyle(color: Colors.white.withOpacity(0.75), height: 1.45, fontSize: 14),
                      ),
                      const SizedBox(height: 20),
                      // Permissions
                      _section('Permisos solicitados'),
                      const SizedBox(height: 8),
                      if (p.manifest.permissions.isEmpty)
                        Text('Ninguno declarado.', style: TextStyle(color: Colors.white.withOpacity(0.45)))
                      else
                        ...p.manifest.permissions.map((perm) => Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                children: [
                                  const Icon(Icons.check_circle_outline, size: 16, color: Colors.white38),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text(perm, style: TextStyle(color: Colors.white.withOpacity(0.7), fontSize: 13))),
                                ],
                              ),
                            )),
                      const SizedBox(height: 24),
                      // Reviews
                      _section('Valoraciones'),
                      const SizedBox(height: 10),
                      if (_reviews.isEmpty)
                        Text('Aún no hay reseñas.', style: TextStyle(color: Colors.white.withOpacity(0.4)))
                      else
                        ..._reviews.take(5).map(_reviewTile),
                    ],
                  ),
      ),
    );
  }

  Widget _section(String title) {
    return Text(
      title,
      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
    );
  }

  Widget _reviewTile(PluginReview r) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(r.userName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500, fontSize: 13)),
                  if (r.isDeveloper) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xfffc3c44).withOpacity(0.2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text('Dev', style: TextStyle(color: Color(0xfffc3c44), fontSize: 10, fontWeight: FontWeight.w600)),
                    ),
                  ],
                  const Spacer(),
                  Text('★ ${r.rating}', style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 12)),
                ],
              ),
              if (r.comment != null && r.comment!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(r.comment!, style: TextStyle(color: Colors.white.withOpacity(0.65), fontSize: 13, height: 1.35)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
