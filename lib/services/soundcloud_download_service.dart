import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Descarga MP3 de SoundCloud desde una URL progresiva firmada.
/// Guarda en la carpeta de la app; el usuario puede moverla desde el gestor
/// de archivos o compartirla.
class SoundCloudDownloadService {
  SoundCloudDownloadService._();
  static final SoundCloudDownloadService instance =
      SoundCloudDownloadService._();

  Future<File?> download({
    required String url,
    required String title,
    void Function(int received, int total)? onProgress,
  }) async {
    if (url.trim().isEmpty) return null;

    http.Client? client;
    try {
      client = http.Client();
      final request = http.Request('GET', Uri.parse(url));
      request.headers['User-Agent'] =
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36';

      final streamedResponse = await client.send(request);
      if (streamedResponse.statusCode != 200) {
        debugPrint('SoundCloud download HTTP ${streamedResponse.statusCode}');
        return null;
      }

      final dir = await _downloadDir();
      final safeTitle = _sanitize(title);
      final file = File('${dir.path}/$safeTitle.mp3');

      final sink = file.openWrite();
      int received = 0;
      final total = streamedResponse.contentLength ?? 0;

      await for (final chunk in streamedResponse.stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();

      return file;
    } catch (e) {
      debugPrint('SoundCloud download error: $e');
      return null;
    } finally {
      client?.close();
    }
  }

  Future<Directory> _downloadDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/SoundCloud');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  String _sanitize(String name) {
    var safe = name.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();
    safe = safe.replaceAll(RegExp(r'\s+'), ' ');
    if (safe.length > 80) safe = safe.substring(0, 80);
    if (safe.isEmpty) safe = 'soundcloud_track';
    return safe;
  }
}
