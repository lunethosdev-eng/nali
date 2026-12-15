// Términos y avisos de seguridad para todos los usuarios de plugins

import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/widgets/custom_app_background.dart';

class PluginSafetyTermsScreen extends StatelessWidget {
  const PluginSafetyTermsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomAppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          title: const Text('Términos de plugins', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          forceMaterialTransparency: true,
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + kToolbarHeight + 12, 16, 40),
          children: [
            LiquidGlass(
              borderRadius: BorderRadius.circular(16),
              child: const Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Usa tu cuenta Nali',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Para instalar plugins, dejar reseñas o gestionar permisos solo necesitas la sesión que ya usas en Nali. No se crea una cuenta aparte.',
                      style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            _card(
              title: 'Verificación y riesgos',
              body:
                  'Los plugins de la comunidad pasan por controles técnicos y por Nali Guardian (análisis automático). Aun así, ningún sistema es perfecto. Un plugin puede estar mal configurado, pedir permisos innecesarios o comportarse de forma inesperada.',
            ),
            _card(
              title: 'Qué puedes hacer tú',
              body:
                  '• Revisa los permisos antes de instalar.\n'
                  '• Usa el Centro de seguridad para desactivar o desinstalar.\n'
                  '• Denuncia reseñas o plugins sospechosos.\n'
                  '• Prefiere desarrolladores con emblema verificado.',
            ),
            _card(
              title: 'Qué no pueden hacer los plugins comunitarios',
              body:
                  'Los paquetes comunitarios son declarativos: no ejecutan código arbitrario dentro de Nali. No deben acceder a contraseñas, claves de Supabase ni archivos privados. Si algo pide acceso sensible, no lo instales y repórtalo.',
            ),
            _card(
              title: 'Reseñas',
              body:
                  'Solo puedes valorar un plugin si lo has instalado. Una reseña por usuario y plugin, editable. Usa tu perfil Nali actual (nombre y foto de perfil).',
            ),
            _card(
              title: 'Desarrolladores y Nali AI Studio',
              body:
                  'Publicar plugins y usar Nali AI Studio requiere aprobación en el Programa de Desarrolladores. La IA es una herramienta de ayuda; todo plugin sigue pasando por revisión de seguridad antes de publicarse.',
            ),
            const SizedBox(height: 8),
            Text(
              'Al usar la tienda aceptas estos términos y el derecho de Nali a suspender plugins o cuentas que abusen del sistema.',
              style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 12, height: 1.35),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _card({required String title, required String body}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14)),
              const SizedBox(height: 8),
              Text(body, style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4)),
            ],
          ),
        ),
      ),
    );
  }
}
