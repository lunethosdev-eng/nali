import 'package:supabase_flutter/supabase_flutter.dart';

class SocialGif {
  final String id;
  final String title;
  final String previewUrl;
  final String gifUrl;
  final int width;
  final int height;

  const SocialGif({required this.id, required this.title, required this.previewUrl, required this.gifUrl, required this.width, required this.height});

  Map<String, dynamic> toJson() => {
    'id': id, 'title': title, 'preview_url': previewUrl, 'gif_url': gifUrl,
    'width': width, 'height': height,
  };

  factory SocialGif.fromJson(Map<String, dynamic> json) => SocialGif(
    id: json['id'].toString(), title: (json['title'] ?? 'GIF').toString(),
    previewUrl: json['preview_url'].toString(), gifUrl: json['gif_url'].toString(),
    width: (json['width'] as num?)?.toInt() ?? 0, height: (json['height'] as num?)?.toInt() ?? 0,
  );
}

class SocialGifService {
  SocialGifService._();
  static final instance = SocialGifService._();
  final _client = Supabase.instance.client;

  Future<List<SocialGif>> favorites() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return const [];
    final rows = await _client.from('nali_gif_favorites').select('gif_id,title,preview_url,gif_url,width,height')
      .eq('user_id', uid).not('gif_id', 'like', 'community:%').order('created_at', ascending: false);
    return rows.map((row) => SocialGif.fromJson({
      'id': row['gif_id'], 'title': row['title'], 'preview_url': row['preview_url'],
      'gif_url': row['gif_url'], 'width': row['width'], 'height': row['height'],
    })).toList();
  }

  Future<bool> isFavorite(String gifId) async => (await favorites()).any((gif) => gif.id == gifId);

  Future<void> toggleFavorite(SocialGif gif) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw StateError('Inicia sesión para guardar GIFs.');
    final exists = await _client.from('nali_gif_favorites').select('gif_id').eq('user_id', uid).eq('gif_id', gif.id).maybeSingle();
    if (exists == null) {
      await _client.from('nali_gif_favorites').upsert({
        'user_id': uid, 'gif_id': gif.id, 'title': gif.title,
        'preview_url': gif.previewUrl, 'gif_url': gif.gifUrl,
        'width': gif.width, 'height': gif.height,
      }, onConflict: 'user_id,gif_id');
    } else {
      await _client.from('nali_gif_favorites').delete().eq('user_id', uid).eq('gif_id', gif.id);
    }
  }

  Future<List<SocialGif>> search(String query, {int limit = 18, bool stickers = false}) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];
    final response = await _client.functions.invoke('nali-giphy-search', body: {'query': clean, 'limit': limit.clamp(1, 24), 'rating': 'pg-13', if (stickers) 'type': 'stickers'}).timeout(const Duration(seconds: 12));
    if (response.status < 200 || response.status >= 300) {
      final data = response.data;
      final hint = data is Map ? (data['hint'] ?? data['error']) : null;
      throw Exception(hint ?? 'No se pudo buscar GIFs (${response.status}).');
    }
    final data = response.data;
    final rows = data is Map && data['results'] is List ? data['results'] as List : const [];
    return rows.whereType<Map>().map((row) => SocialGif.fromJson(Map<String, dynamic>.from(row))).toList();
  }
}
