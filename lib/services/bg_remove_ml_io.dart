import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';
import 'package:image/image.dart' as img;

Future<File?> mlkitRemoveBackground(File input) async {
  final segmenter = SelfieSegmenter(
    mode: SegmenterMode.stream,
    enableRawSizeMask: true,
  );
  try {
    final inputImage = InputImage.fromFilePath(input.path);
    final mask = await segmenter.processImage(inputImage);
    if (mask == null) return null;

    final bytes = await input.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;

    final confidences = mask.confidences;
    final mw = mask.width;
    final mh = mask.height;
    final out =
        img.Image(width: decoded.width, height: decoded.height, numChannels: 4);

    for (var y = 0; y < decoded.height; y++) {
      for (var x = 0; x < decoded.width; x++) {
        final mx = (x * mw / decoded.width).floor().clamp(0, mw - 1);
        final my = (y * mh / decoded.height).floor().clamp(0, mh - 1);
        final c = confidences[my * mw + mx];
        final p = decoded.getPixel(x, y);
        final a = (c * 255).round().clamp(0, 255);
        out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), a);
      }
    }

    final png = img.encodePng(out);
    final dest = File(
        '${input.parent.path}/bg_ml_${DateTime.now().millisecondsSinceEpoch}.png');
    await dest.writeAsBytes(png);
    return dest;
  } catch (e) {
    debugPrint('mlkitRemoveBackground: $e');
    return null;
  } finally {
    await segmenter.close();
  }
}
