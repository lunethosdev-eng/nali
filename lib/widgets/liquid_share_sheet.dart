import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/widgets/liquid_sheet.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/nali_links.dart';

/// Global Liquid Glass share sheet used from player, playlists, profile, etc.
class LiquidShareSheet {
  LiquidShareSheet._();

  static String _t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  static Future<void> show(
    BuildContext context, {
    required String title,
    String? subtitle,
    required String link,
    String? shareText,
  }) {
    final text = shareText ??
        (SettingsService.instance.locale == 'en'
            ? '$title\n$link'
            : '$title\n$link');
    var color = 0;
    const palettes = [
      [Color(0xfffc3c44), Color(0xff3a0d18)],
      [Color(0xff6a5cff), Color(0xff130f36)],
      [Color(0xff14b8a6), Color(0xff06211f)],
      [Color(0xff3a3a3e), Color(0xff0c0c0e)],
    ];
    return showLiquidSheet(
      context: context,
      maxHeightFactor: 0.7,
      child: StatefulBuilder(
        builder: (ctx, setSheet) => SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Vista previa tipo embed del enlace.
            AnimatedContainer(
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: palettes[color]),
                border: Border.all(color: Colors.white12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('NALI',
                      style: TextStyle(
                          color: Colors.white70,
                          letterSpacing: 4,
                          fontSize: 11,
                          fontWeight: FontWeight.w900)),
                  const SizedBox(height: 36),
                  Text(title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800)),
                  if (subtitle != null && subtitle.isNotEmpty)
                    Text(subtitle,
                        style: const TextStyle(color: Colors.white70)),
                  const SizedBox(height: 12),
                  Text(link,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white54, fontSize: 11)),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < palettes.length; i++)
                GestureDetector(
                  onTap: () => setSheet(() => color = i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: palettes[i][0],
                      border: Border.all(
                          color: Colors.white,
                          width: color == i ? 3 : 0.5),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14)),
                  icon: const Icon(Icons.link_rounded),
                  label: Text(_t('Copiar', 'Copy')),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: link));
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(_t('Copiado', 'Copied'))));
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: palettes[color][0],
                      padding: const EdgeInsets.symmetric(vertical: 14)),
                  icon: const Icon(Icons.ios_share_rounded),
                  label: Text(_t('Enviar', 'Send')),
                  onPressed: () {
                    Navigator.pop(ctx);
                    NaliLinks.share(title, Uri.parse(link),
                        description: subtitle ?? text.split('\n').first);
                  },
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
