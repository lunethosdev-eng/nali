import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nali/services/settings_service.dart';

/// Shared custom background used on Home, Library, Search and Settings.
/// Profile intentionally does NOT use this (looks bad on edit screens).
///
/// Fixes:
/// - RepaintBoundary + gaplessPlayback to avoid scroll flicker
/// - GIF kept alive with a stable key so it doesn't restart / freeze randomly
/// - Dark scrim so content stays readable
class CustomAppBackground extends StatelessWidget {
  const CustomAppBackground({
    super.key,
    this.scrimOpacity = 0.55,
    this.child,
  });

  final double scrimOpacity;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: SettingsService.instance,
      builder: (context, _) {
        final path = SettingsService.instance.homeBackgroundPath;
        final dataUrl = SettingsService.instance.homeBackgroundDataUrl;
        final hasFile =
            !kIsWeb && path != null && path.isNotEmpty && File(path).existsSync();

        Uint8List? webBytes;
        if (kIsWeb && dataUrl != null && dataUrl.isNotEmpty) {
          try {
            final b64 =
                dataUrl.contains(',') ? dataUrl.split(',').last : dataUrl;
            webBytes = base64Decode(b64);
          } catch (_) {}
        }

        final isGif = (path != null && path.toLowerCase().endsWith('.gif')) ||
            (dataUrl != null && dataUrl.toLowerCase().contains('image/gif'));

        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF0C0C0E)),
            if (hasFile)
              Positioned.fill(
                child: RepaintBoundary(
                  child: Image.file(
                    File(path!),
                    key: ValueKey('bg_file_${path}_$isGif'),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    filterQuality:
                        isGif ? FilterQuality.low : FilterQuality.medium,
                    // Keep GIF frames; avoid rebuild resets.
                    excludeFromSemantics: true,
                  ),
                ),
              ),
            if (webBytes != null)
              Positioned.fill(
                child: RepaintBoundary(
                  child: Image.memory(
                    webBytes,
                    key: ValueKey(
                      'bg_mem_${webBytes.length}_$isGif',
                    ),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    filterQuality:
                        isGif ? FilterQuality.low : FilterQuality.medium,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
            if (hasFile || webBytes != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withOpacity(scrimOpacity * 0.7),
                          Colors.black.withOpacity(scrimOpacity),
                          Colors.black.withOpacity(
                            (scrimOpacity + 0.15).clamp(0.0, 0.92),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (child != null) child!,
          ],
        );
      },
    );
  }
}
