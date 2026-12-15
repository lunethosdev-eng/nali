import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Offline downloads: in-app storage OR device Music folder.
class DownloadService {
  static final DownloadService instance = DownloadService._();
  DownloadService._();

  static const _metaKey = 'pokke_offline_tracks';

  Future<Directory> get inAppDir async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/offline_music');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<List<Map<String, dynamic>>> listOffline() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getStringList(_metaKey) ?? [];
    final tracks = raw.map((e) {
      final parts = e.split('|||');
      return {
        'id': parts.isNotEmpty ? parts[0] : '',
        'title': parts.length > 1 ? parts[1] : '',
        'artist': parts.length > 2 ? parts[2] : '',
        'path': parts.length > 3 ? parts.sublist(3).join('|||') : '',
      };
    }).where((track) {
      final path = (track['path'] ?? '').toString();
      return path.isNotEmpty && File(path).existsSync();
    }).toList();
    if (tracks.length != raw.length) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_metaKey, tracks.map((track) =>
        '${track['id']}|||${track['title']}|||${track['artist']}|||${track['path']}').toList());
    }
    return tracks;
  }

  Future<void> _saveMeta(String id, String title, String artist, String path) async {
    final p = await SharedPreferences.getInstance();
    final list = p.getStringList(_metaKey) ?? [];
    list.removeWhere((e) => e.startsWith('$id|||'));
    list.add('$id|||$title|||$artist|||$path');
    await p.setStringList(_metaKey, list);
  }

  Future<String?> downloadInApp({
    required String id,
    required String title,
    required String artist,
    required String url,
    void Function(double)? onProgress,
  }) async {
    final dir = await inAppDir;
    final safe = title.replaceAll(RegExp(r'[^\w\s-]'), '').replaceAll(' ', '_');
    final path = '${dir.path}/$id\_$safe.mp3';
    final partial = '$path.part';
    try {
      await Dio().download(
        url,
        partial,
        deleteOnError: true,
        onReceiveProgress: (r, t) {
          if (t > 0 && onProgress != null) onProgress(r / t);
        },
      );
      final temp = File(partial);
      final target = File(path);
      if (await target.exists()) await target.delete();
      await temp.rename(path);
      await _saveMeta(id, title, artist, path);
      return path;
    } catch (_) {
      final temp = File(partial);
      if (await temp.exists()) await temp.delete();
      rethrow;
    }
  }

  Future<String?> downloadToDeviceMusic({
    required String title,
    required String artist,
    required String url,
    void Function(double)? onProgress,
  }) async {
    final base = await getTemporaryDirectory();
    final staging = Directory('${base.path}/nali_music_exports');
    if (!await staging.exists()) await staging.create(recursive: true);
    final safe = '${artist}_$title'.replaceAll(RegExp(r'[^\w\s.-]'), '').replaceAll(' ', '_');
    final stagedPath = '${staging.path}/${DateTime.now().microsecondsSinceEpoch}_$safe.mp3';
    final partialPath = '$stagedPath.part';
    try {
      await Dio().download(url, partialPath, deleteOnError: true, onReceiveProgress: (r, t) {
        if (t > 0 && onProgress != null) onProgress(r / t);
      });
      final partial = File(partialPath);
      await partial.rename(stagedPath);
      if (Platform.isAndroid) {
        final published = await const MethodChannel('nali/storage').invokeMethod<String>(
          'publishMusicFile',
          {'path': stagedPath, 'title': title, 'artist': artist},
        );
        if (published == null || published.isEmpty) throw StateError('Android no confirmó el archivo publicado.');
        return published;
      }
      final documents = await getApplicationDocumentsDirectory();
      final destination = File('${documents.path}/$safe.mp3');
      final staged = File(stagedPath);
      await staged.copy(destination.path);
      return destination.path;
    } catch (_) {
      final partial = File(partialPath);
      if (await partial.exists()) await partial.delete();
      rethrow;
    } finally {
      final staged = File(stagedPath);
      if (await staged.exists()) await staged.delete();
    }
  }

  Future<bool> deleteOffline(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final entries = prefs.getStringList(_metaKey) ?? [];
    final matches = entries.where((entry) => entry.startsWith('$id|||')).toList();
    for (final entry in matches) {
      final parts = entry.split('|||');
      if (parts.length >= 4) {
        final path = parts.sublist(3).join('|||');
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
    }
    entries.removeWhere((entry) => entry.startsWith('$id|||'));
    await prefs.setStringList(_metaKey, entries);
    return matches.isNotEmpty;
  }

  Future<void> clearOffline() async {
    final tracks = await listOffline();
    for (final track in tracks) {
      final file = File((track['path'] ?? '').toString());
      if (await file.exists()) await file.delete();
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_metaKey);
  }
}
