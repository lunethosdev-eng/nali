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
    return showLiquidSheet(
      context: context,
      maxHeightFactor: 0.48,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _t('Compartir', 'Share'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.55),
                    fontSize: 13,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.link_rounded, color: Colors.white70),
                title: Text(
                  _t('Copiar enlace', 'Copy link'),
                  style: const TextStyle(color: Colors.white),
                ),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: link));
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(_t('Copiado', 'Copied')),
                    ),
                  );
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading:
                    const Icon(Icons.ios_share_rounded, color: Colors.white70),
                title: Text(
                  _t('Más apps…', 'More apps…'),
                  style: const TextStyle(color: Colors.white),
                ),
                onTap: () {
                  Navigator.pop(context);
                  NaliLinks.share(
                    title,
                    Uri.tryParse(link) ?? Uri.parse(link),
                    description: subtitle ?? text.split('\n').first,
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
