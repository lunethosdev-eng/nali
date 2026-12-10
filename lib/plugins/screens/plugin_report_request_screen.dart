// Reportes de desarrolladores / plugins y pedidos oficiales (proveedores, temas, etc.)

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/custom_app_background.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/supabase_service.dart';

enum PluginFeedbackKind { report, officialRequest }

class PluginReportRequestScreen extends StatefulWidget {
  const PluginReportRequestScreen({
    super.key,
    required this.kind,
    this.pluginId,
    this.developerUserId,
    this.initialTitle,
  });

  final PluginFeedbackKind kind;
  final String? pluginId;
  final String? developerUserId;
  final String? initialTitle;

  @override
  State<PluginReportRequestScreen> createState() => _PluginReportRequestScreenState();
}

class _PluginReportRequestScreenState extends State<PluginReportRequestScreen> {
  final _titleCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  bool _sending = false;

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  @override
  void initState() {
    super.initState();
    if (widget.initialTitle != null) _titleCtrl.text = widget.initialTitle!;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final user = SupabaseService.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('Inicia sesión con tu cuenta Nali', 'Sign in with your Nali account'))),
      );
      return;
    }
    if (_titleCtrl.text.trim().isEmpty || _bodyCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('Completa título y detalle', 'Fill title and details'))),
      );
      return;
    }
    setState(() => _sending = true);
    try {
      final res = await Supabase.instance.client.functions.invoke(
        'nali-plugin-feedback-v2',
        body: {
          'kind': widget.kind == PluginFeedbackKind.report ? 'report' : 'official_request',
          'title': _titleCtrl.text.trim(),
          'body': _bodyCtrl.text.trim(),
          'plugin_id': widget.pluginId,
          'developer_user_id': widget.developerUserId,
        },
      );
      if (!mounted) return;
      if (res.status >= 200 && res.status < 300) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.kind == PluginFeedbackKind.report
                  ? t('Reporte enviado. Gracias.', 'Report sent. Thank you.')
                  : t(
                      'Pedido registrado. Agrupamos votos y avisamos a administración (24 h / 3 días).',
                      'Request recorded. We aggregate votes and notify admin (24h / 3 days).',
                    ),
            ),
            backgroundColor: Colors.green.shade800,
          ),
        );
        Navigator.pop(context);
      } else {
        final msg = res.data is Map ? (res.data['error'] ?? res.data).toString() : '${res.status}';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: Colors.red.shade800),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e'), backgroundColor: Colors.red.shade800),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isReport = widget.kind == PluginFeedbackKind.report;
    return CustomAppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(
            isReport ? t('Reportar', 'Report') : t('Pedir oficialmente', 'Official request'),
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          forceMaterialTransparency: true,
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
          children: [
            Text(
              isReport
                  ? t(
                      'Reporta plugins o desarrolladores que rompan las reglas de seguridad. Usa tu cuenta Nali actual.',
                      'Report plugins or developers that break security rules. Use your current Nali account.',
                    )
                  : t(
                      'Pide un proveedor, tema o función oficial nativa. Agrupamos cuántas personas lo piden y lo enviamos a lunethos.dev@gmail.com.',
                      'Request an official native provider, theme or feature. We aggregate how many people ask and email lunethos.dev@gmail.com.',
                    ),
              style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 16),
            LiquidGlass(
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    TextField(
                      controller: _titleCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        labelText: t('Título', 'Title'),
                        labelStyle: const TextStyle(color: Colors.white54),
                        border: InputBorder.none,
                      ),
                    ),
                    TextField(
                      controller: _bodyCtrl,
                      maxLines: 6,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        labelText: t('Detalle', 'Details'),
                        labelStyle: const TextStyle(color: Colors.white54),
                        border: InputBorder.none,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xfffc3c44),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: _sending ? null : _submit,
                child: _sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(t('Enviar', 'Send')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
