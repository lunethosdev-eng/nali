// Nali Developer Center (skeleton)
// Visible only to approved developers.

import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/custom_app_background.dart';
import '../services/plugin_store_service.dart';
import '../../services/supabase_service.dart';
import 'developer_applications_admin_screen.dart';
import '../../screens/profile_style_marketplace_screen.dart';
import 'ai_studio_screen.dart';
import 'listening_card_theme_publish_screen.dart';
import 'my_plugins_screen.dart';
import 'plugin_publish_screen.dart';
import 'developer_plugins_screen.dart';
import 'plugin_admin_review_screen.dart';

class DeveloperCenterScreen extends StatefulWidget {
  const DeveloperCenterScreen({super.key});

  @override
  State<DeveloperCenterScreen> createState() => _DeveloperCenterScreenState();
}

class _DeveloperCenterScreenState extends State<DeveloperCenterScreen> {
  final _service = PluginStoreService.instance;
  bool _isDev = false;
  bool _isAdmin = false;
  bool _loading = true;

  // Application form
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _intentCtrl = TextEditingController();
  final _expCtrl = TextEditingController();
  bool _submitting = false;
  bool _termsAccepted = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final ok = await _service.isDeveloper();
    if (!mounted) return;
    setState(() {
      _isDev = ok;
      _isAdmin = SupabaseService.isOwner;
      _loading = false;
    });
  }

  Future<void> _submitApplication() async {
    if (_nameCtrl.text.trim().isEmpty || _emailCtrl.text.trim().isEmpty || _intentCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Completa los campos obligatorios')));
      return;
    }
    if (!_termsAccepted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Debes aceptar los términos de desarrollador')));
      return;
    }
    setState(() => _submitting = true);
    final error = await _service.applyAsDeveloper(
      publicName: _nameCtrl.text.trim(),
      email: _emailCtrl.text.trim(),
      intent: _intentCtrl.text.trim(),
      previousExperience: _expCtrl.text.trim().isEmpty ? null : _expCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    final ok = error == null;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok
            ? 'Solicitud enviada. Puedes recibir una decisión antes de 24 horas; ese plazo es solo el objetivo máximo de revisión.'
            : error),
        backgroundColor: ok ? Colors.green.shade800 : Colors.red.shade800,
        duration: Duration(seconds: ok ? 4 : 8),
      ),
    );
    if (ok) Navigator.pop(context);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _intentCtrl.dispose();
    _expCtrl.dispose();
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
          title: const Text('Developer Center', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator(color: Color(0xfffc3c44)))
            : _isAdmin
                ? _buildAdminDashboard()
                : _isDev
                    ? _buildDashboard()
                    : _buildApplicationForm(),
      ),
    );
  }

  Widget _buildAdminDashboard() => ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
    LiquidGlass(borderRadius: BorderRadius.circular(16), child: const Padding(padding: EdgeInsets.all(16), child: Text('Panel de administración · Las solicitudes pueden aprobarse o rechazarse inmediatamente. El objetivo de 24 horas no es un temporizador obligatorio.', style: TextStyle(color: Colors.white70, height: 1.4)))),
    const SizedBox(height: 14),
    LiquidGlass(borderRadius: BorderRadius.circular(14), child: ListTile(leading: const Icon(Icons.fact_check_rounded, color: Color(0xfffc3c44)), title: const Text('Revisar solicitudes', style: TextStyle(color: Colors.white)), subtitle: const Text('Consultar el formulario completo y aprobar o rechazar', style: TextStyle(color: Colors.white54, fontSize: 12)), trailing: const Icon(Icons.chevron_right, color: Colors.white38), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DeveloperApplicationsAdminScreen())))),
  ]);

  Widget _buildApplicationForm() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
      children: [
        LiquidGlass(
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Programa de Desarrolladores Nali',
                  style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  'Usas la misma cuenta Nali con la que ya iniciaste sesión. No se crea otra cuenta. La revisión suele completarse dentro de 24 horas, pero administración puede aprobar o rechazar antes; no tienes que esperar ese plazo. Nali AI Studio solo se habilita si eres aprobado.',
                  style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 13, height: 1.4),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        _field('Nombre público del desarrollador *', _nameCtrl),
        _field('Correo electrónico *', _emailCtrl, keyboard: TextInputType.emailAddress),
        _field('¿Qué deseas desarrollar? *', _intentCtrl, maxLines: 3),
        _field('Experiencia previa (opcional)', _expCtrl, maxLines: 2),
        const SizedBox(height: 12),
        Text(
          'Al enviar aceptas los términos: prohibido malware, robo de información, recopilación no autorizada, vulneración de privacidad, código malicioso, ocultación de comportamientos y violación de propiedad intelectual.',
          style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 11, height: 1.35),
        ),
        const SizedBox(height: 12),
        LiquidGlass(
          borderRadius: BorderRadius.circular(12),
          child: CheckboxListTile(
            value: _termsAccepted,
            activeColor: const Color(0xfffc3c44),
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              'Acepto los términos: prohíbo malware, robo de datos, recolección no autorizada, vulneración de privacidad, código malicioso y violación de PI.',
              style: TextStyle(color: Colors.white.withOpacity(0.75), fontSize: 12, height: 1.35),
            ),
            onChanged: (v) => setState(() => _termsAccepted = v ?? false),
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xfffc3c44),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: _submitting ? null : _submitApplication,
            child: _submitting
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('Enviar solicitud', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        ),
      ],
    );
  }

  Widget _buildDashboard() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
      children: [
        LiquidGlass(
          borderRadius: BorderRadius.circular(16),
          child: const Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Emblema: Nali Plugin Developer', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                SizedBox(height: 6),
                Text('Tu cuenta está aprobada. Puedes publicar plugins y usar Nali AI Studio.', style: TextStyle(color: Colors.white54, fontSize: 13)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _menuTile(Icons.add_box_rounded, 'Crear plugin', 'Diseñar con AI Studio y generar plugin.json', onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AiStudioScreen()))),
        _menuTile(Icons.publish_rounded, 'Publicar plugin', 'Subir ZIP, registrar versión y enviar a Nali Guardian', onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PluginPublishScreen()))),
        _menuTile(Icons.palette_outlined, 'Crear estilo de perfil', 'Publicar un estilo visual para el marketplace', onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileStyleMarketplaceScreen(allowPublish: true)))),
        _menuTile(Icons.style_rounded, 'Publicar tema Listening Card', 'Enviar un tema visual declarativo a revisión', onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ListeningCardThemePublishScreen()))),
        Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(14),
        child: ListTile(
          leading: const Icon(Icons.auto_awesome_rounded, color: Color(0xfffc3c44)),
          title: const Text('Nali AI Studio', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w500)),
          subtitle: Text('Generación asistida por IA', style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12)),
          trailing: const Icon(Icons.chevron_right, color: Colors.white38),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AiStudioScreen())),
        ),
      ),
    ),
        _menuTile(Icons.inventory_2_rounded, 'Mis plugins', 'Gestionar versiones, revisión y publicación', onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DeveloperPluginsScreen()))),
        _menuTile(Icons.admin_panel_settings_outlined, 'Revisión de plugins · Admin', 'Aprobar o rechazar versiones que requieren revisión humana', onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PluginAdminReviewScreen()))),
        _menuTile(Icons.analytics_rounded, 'Estadísticas', 'Descargas, valoraciones y publicaciones', onTap: _showDeveloperStats),
        _menuTile(Icons.description_rounded, 'Documentación', 'Guía de desarrollo y API de proveedores', onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _DeveloperDocsScreen()))),
      ],
    );
  }

  Future<void> _showDeveloperStats() async {
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator(color: Color(0xfffc3c44))));
    try {
      final stats = await _service.fetchDeveloperStats();
      if (!mounted) return;
      Navigator.pop(context);
      showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xff202026),
        title: const Text('Estadísticas de desarrollador', style: TextStyle(color: Colors.white)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          _statLine('Plugins', '${stats['plugin_count']}'),
          _statLine('Publicados', '${stats['published_count']}'),
          _statLine('Descargas', '${stats['downloads']}'),
          _statLine('Valoraciones', '${stats['ratings']}'),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cerrar'))],
      ));
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudieron cargar las estadísticas: $e')));
    }
  }

  Widget _statLine(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(children: [Expanded(child: Text(label, style: const TextStyle(color: Colors.white70))), Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))]),
  );

  Widget _field(String label, TextEditingController ctrl, {TextInputType? keyboard, int maxLines = 1}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(12),
        child: TextField(
          controller: ctrl,
          keyboardType: keyboard,
          maxLines: maxLines,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: TextStyle(color: Colors.white.withOpacity(0.5)),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
      ),
    );
  }

  Widget _menuTile(IconData icon, String title, String subtitle, {VoidCallback? onTap}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(14),
        child: ListTile(
          leading: Icon(icon, color: const Color(0xfffc3c44)),
          title: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500)),
          subtitle: Text(subtitle, style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12)),
          trailing: const Icon(Icons.chevron_right, color: Colors.white38),
          onTap: onTap ?? () {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Disponible en la siguiente fase de implementación')),
            );
          },
        ),
      ),
    );
  }
}


class _DeveloperDocsScreen extends StatelessWidget {
  const _DeveloperDocsScreen();
  @override
  Widget build(BuildContext context) => CustomAppBackground(child: Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(backgroundColor: Colors.transparent, title: const Text('Documentación de Nali Plugins', style: TextStyle(color: Colors.white))),
    body: ListView(padding: const EdgeInsets.all(16), children: const [
      Text('Plugins declarativos', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
      SizedBox(height: 8),
      Text('Los plugins usan plugin.json y assets declarativos. No se aceptan DEX, código ejecutable, JavaScript ni scripts. Cada paquete debe declarar nombre, versión, categoría, permisos y capabilities.', style: TextStyle(color: Colors.white70, height: 1.5)),
      SizedBox(height: 16),
      Text('Flujo de publicación', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
      SizedBox(height: 8),
      Text('1. Crea el manifiesto. 2. Valida permisos y capacidades. 3. Sube una versión. 4. Envía a revisión de Nali Guardian. 5. Corrige observaciones y espera aprobación. 6. La tienda muestra únicamente versiones publicadas.', style: TextStyle(color: Colors.white70, height: 1.5)),
      SizedBox(height: 16),
      Text('Capacidades conocidas', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
      SizedBox(height: 8),
      Text('ui.theme · ui.home_widgets · ui.icons · audio.visualizer · player.extension · lyrics.provider · music.provider · social · utility', style: TextStyle(color: Colors.white70, height: 1.5)),
    ]),
  ));
}
