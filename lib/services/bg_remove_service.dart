import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'bg_remove_ml_stub.dart'
    if (dart.library.io) 'bg_remove_ml_io.dart' as ml;

/// Quitar fondo: ML on-device (selfie segmentation) → fallback heurístico.
class BgRemoveService {
  BgRemoveService._();
  static final instance = BgRemoveService._();

  Future<File?> removeBackground(
    File input, {
    double tolerance = 42,
    bool preferMl = true,
  }) async {
    if (preferMl && !kIsWeb) {
      try {
        final out = await ml.mlkitRemoveBackground(input);
        if (out != null) return out;
      } catch (e) {
        debugPrint('BgRemove ML: $e');
      }
    }
    return _heuristicCorners(input, tolerance: tolerance);
  }

  Future<File?> _heuristicCorners(File input, {double tolerance = 42}) async {
    try {
      final bytes = await input.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return null;

      final corners = [
        decoded.getPixel(0, 0),
        decoded.getPixel(decoded.width - 1, 0),
        decoded.getPixel(0, decoded.height - 1),
        decoded.getPixel(decoded.width - 1, decoded.height - 1),
      ];
      final avgR = corners.map((p) => p.r).reduce((a, b) => a + b) / 4;
      final avgG = corners.map((p) => p.g).reduce((a, b) => a + b) / 4;
      final avgB = corners.map((p) => p.b).reduce((a, b) => a + b) / 4;

      final out =
          img.Image(width: decoded.width, height: decoded.height, numChannels: 4);
      for (var y = 0; y < decoded.height; y++) {
        for (var x = 0; x < decoded.width; x++) {
          final p = decoded.getPixel(x, y);
          final dist =
              ((p.r - avgR).abs() + (p.g - avgG).abs() + (p.b - avgB).abs()) /
                  3;
          final a = dist < tolerance ? 0 : p.a.toInt();
          out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), a);
        }
      }

      final png = img.encodePng(out);
      final dest = File(
          '${input.parent.path}/bg_removed_${DateTime.now().millisecondsSinceEpoch}.png');
      await dest.writeAsBytes(png);
      return dest;
    } catch (e) {
      debugPrint('BgRemove heuristic: $e');
      return null;
    }
  }
}
