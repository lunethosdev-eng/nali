import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions;
import 'package:nali/services/spotify_web_import_service.dart';
import 'package:nali/services/supabase_service.dart';

/// Escrituras de playlists. Lanza una excepción si nada quedó guardado,
/// porque Supabase no da error cuando RLS bloquea un update.
class PlaylistStore {
  static String _id(Map<String, dynamic> p) => '${p['id'] ?? ''}';

  static Future<void> update(
      Map<String, dynamic> playlist, Map<String, dynamic> patch) async {
    final id = _id(playlist);
    var saved = await SpotifyWebImportService.instance.updateImported(id, patch);
    if (SupabaseService.currentUser != null) {
      try {
        final rows = await SupabaseService.kokoro
            .from('playlists')
            .update(patch)
            .eq('id', id)
            .select('id');
        if (rows.isNotEmpty) saved = true;
      } catch (_) {
        if (!saved) rethrow;
      }
    }
    if (!saved) throw StateError('La base de datos no permitió guardar el cambio.');
    playlist.addAll(patch);
  }

  /// Sube una portada nueva y la deja guardada. Devuelve false si se canceló.
  static Future<bool> changeCover(Map<String, dynamic> playlist) async {
    final file = await ImagePicker().pickImage(
        source: ImageSource.gallery, maxWidth: 1200, imageQuality: 88);
    if (file == null) return false;
    final url = await uploadCover(file);
    await update(playlist, {'cover_url': url});
    return true;
  }

  static Future<String> uploadCover(XFile file) async {
    final uid = SupabaseService.currentUser?.id;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    if (uid == null) {
      if (kIsWeb) throw StateError('Inicia sesión para cambiar la portada.');
      final dir = await getApplicationDocumentsDirectory();
      return (await File(file.path).copy('${dir.path}/cover_$stamp.jpg')).path;
    }
    final path = 'playlist_covers/$uid/$stamp.jpg';
    final storage = SupabaseService.kokoro.storage.from('avatars');
    await storage.uploadBinary(path, await file.readAsBytes(),
        fileOptions: const FileOptions(contentType: 'image/jpeg'));
    return storage.getPublicUrl(path);
  }

  static Future<void> saveOrder(Map<String, dynamic> playlist,
      List<Map<String, dynamic>> songs, bool embedded) async {
    if (embedded) {
      final id = _id(playlist);
      final copy = songs.map((s) => Map<String, dynamic>.from(s)).toList();
      var saved = await SpotifyWebImportService.instance
          .updateImported(id, {'tracks': copy});
      if (SupabaseService.currentUser != null && playlist['tracks_json'] != null) {
        final rows = await SupabaseService.kokoro
            .from('playlists')
            .update({'tracks_json': copy})
            .eq('id', id)
            .select('id');
        if (rows.isNotEmpty) saved = true;
      }
      if (!saved) throw StateError('No se pudo guardar el orden.');
      playlist['tracks'] = copy;
      return;
    }
    await Future.wait([
      for (var i = 0; i < songs.length; i++) _savePosition(_id(playlist), songs[i], i),
    ]);
  }

  static Future<void> _savePosition(
      String playlistId, Map<String, dynamic> row, int position) async {
    final table = SupabaseService.kokoro.from('playlist_songs');
    // row['_row_id'] conserva el id de la fila aunque se mezcle con la canción.
    final rowId = row['_row_id'];
    final update = table.update({'position': position}).eq('playlist_id', playlistId);
    final rows = rowId != null
        ? await update.eq('id', rowId).select('position')
        : await update.eq('song_id', row['song_id']).select('position');
    if (rows.isEmpty) {
      throw StateError('Supabase no permitió guardar el orden (revisa RLS).');
    }
  }
}
