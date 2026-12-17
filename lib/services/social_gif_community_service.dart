import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';

class CommunityGif {
  final String id;
  final String title;
  final String storagePath;
  final int width;
  final int height;
  final int usageCount;
  final String? previewPath;
  const CommunityGif({required this.id, required this.title, required this.storagePath, required this.width, required this.height, required this.usageCount, this.previewPath});
  factory CommunityGif.fromMap(Map<String, dynamic> row) => CommunityGif(
    id: row['id'].toString(), title: (row['title'] ?? 'GIF').toString(),
    storagePath: row['storage_path'].toString(), width: (row['width'] as num?)?.toInt() ?? 0,
    height: (row['height'] as num?)?.toInt() ?? 0, usageCount: (row['usage_count'] as num?)?.toInt() ?? 0, previewPath: row['preview_path']?.toString(),
  );
}

class SocialGifCommunityService {
  SocialGifCommunityService._();
  static final instance = SocialGifCommunityService._();
  final _db = Supabase.instance.client;

  Future<List<CommunityGif>> popular({int limit = 30}) async {
    final rows = await _db.from('social_gifs').select().eq('status', 'approved').order('usage_count', ascending: false).order('created_at', ascending: false).limit(limit.clamp(1, 60).toInt());
    return rows.map((r) => CommunityGif.fromMap(Map<String, dynamic>.from(r))).toList();
  }

  Future<String> signedUrl(CommunityGif gif) => _db.storage.from('social-media').createSignedUrl(gif.storagePath, 3600);
  Future<String> signedPreviewUrl(CommunityGif gif) => gif.previewPath == null || gif.previewPath!.isEmpty ? signedUrl(gif) : _db.storage.from('social-media').createSignedUrl(gif.previewPath!, 3600);

  Future<void> recordUse(String id) => _db.rpc('nali_increment_social_gif_usage', params: {'p_gif_id': id});

  Future<void> toggleFavorite(String id, bool favorite) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw StateError('Inicia sesión para guardar GIFs.');
    final favoriteId = 'community:$id';
    if (favorite) {
      final gif = await _db.from('social_gifs').select('title,storage_path,preview_path,width,height').eq('id', id).eq('status', 'approved').single();
      await _db.from('nali_gif_favorites').upsert({
        'user_id': uid, 'gif_id': favoriteId, 'title': gif['title'],
        'preview_url': gif['preview_path'] ?? gif['storage_path'],
        'gif_url': gif['storage_path'], 'width': gif['width'], 'height': gif['height'],
      }, onConflict: 'user_id,gif_id');
    } else {
      await _db.from('nali_gif_favorites').delete().eq('user_id', uid).eq('gif_id', favoriteId);
    }
  }

  Future<List<String>> favoriteIds() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return const [];
    final rows = await _db.from('nali_gif_favorites').select('gif_id').eq('user_id', uid).like('gif_id', 'community:%');
    return rows.map((r) => r['gif_id'].toString().replaceFirst('community:', '')).toList();
  }

  /// Animated GIFs are kept animated. Oversized submissions are rejected rather than
  /// silently converting them to a static image; client-side GIF re-encoding is not
  /// reliable for all frame disposal/timing combinations.
  Future<void> submit({required String title, required Uint8List bytes, required int width, required int height, Uint8List? previewBytes}) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw StateError('Inicia sesión para publicar GIFs.');
    if (bytes.length > 8 * 1024 * 1024) throw StateError('El GIF supera el límite de 8 MB. Optimízalo antes de subirlo.');
    if (bytes.length < 16 || !(bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46)) throw StateError('El archivo seleccionado no es un GIF válido.');
    if (width < 1 || height < 1 || width > 1600 || height > 1600) throw StateError('Las dimensiones del GIF no son compatibles.');
    final id = DateTime.now().microsecondsSinceEpoch;
    final path = 'community-gifs/$uid/$id.gif';
    final previewPath = previewBytes == null ? null : 'community-gifs/$uid/$id-preview.jpg';
    try {
      await _db.storage.from('social-media').uploadBinary(path, bytes, fileOptions: const FileOptions(contentType: 'image/gif', upsert: false));
      if (previewBytes != null && previewPath != null) {
        await _db.storage.from('social-media').uploadBinary(previewPath, previewBytes, fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false));
      }
      await _db.from('social_gifs').insert({'creator_id': uid, 'title': title.trim().isEmpty ? 'GIF de la comunidad' : title.trim(), 'storage_path': path, 'preview_path': previewPath, 'width': width, 'height': height, 'file_size_bytes': bytes.length, 'status': 'pending'});
    } catch (_) {
      await _db.storage.from('social-media').remove([path, if (previewPath != null) previewPath]);
      rethrow;
    }
  }
}
