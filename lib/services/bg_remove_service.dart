import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Quita fondo de PNG/JPG de forma ligera en dispositivo.
///
/// Heurística: asume fondo uniforme (esquinas) y hace transparente
/// por distancia de color. No es segmentación ML completa; sirve para
/// stickers simples. Para resultados pro hace falta un modelo on-device
/// (p. ej. mediapipe) en una pasada posterior.
class BgRemoveService {
  BgRemoveService._();
  static final instance = BgRemoveService._();

  Future<File?> removeBackground(File input, {double tolerance = 42}) async {
    try {
      final bytes = await input.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return null;

      // Sample corner colors as background estimate
      final corners = [
        decoded.getPixel(0, 0),
        decoded.getPixel(decoded.width - 1, 0),
        decoded.getPixel(0, decoded.height - 1),
        decoded.getPixel(decoded.width - 1, decoded.height - 1),
      ];
      final avgR = corners.map((p) => p.r).reduce((a, b) => a + b) / 4;
      final avgG = corners.map((p) => p.g).reduce((a, b) => a + b) / 4;
      final avgB = corners.map((p) => p.b).reduce((a, b) => a + b) / 4;

      final out = img.Image(width: decoded.width, height: decoded.height, numChannels: 4);
      for (var y = 0; y < decoded.height; y++) {
        for (var x = 0; x < decoded.width; x++) {
          final p = decoded.getPixel(x, y);
          final dr = (p.r - avgR).abs();
          final dg = (p.g - avgG).abs();
          final db = (p.b - avgB).abs();
          final dist = (dr + dg + db) / 3;
          final a = dist < tolerance ? 0 : p.a.toInt();
          out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), a);
        }
      }

      final png = img.encodePng(out);
      final dir = input.parent;
      final dest = File(
          '${dir.path}/bg_removed_${DateTime.now().millisecondsSinceEpoch}.png');
      await dest.writeAsBytes(png);
      return dest;
    } catch (e) {
      debugPrint('BgRemoveService: $e');
      return null;
    }
  }
}
