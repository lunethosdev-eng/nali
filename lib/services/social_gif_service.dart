import 'package:supabase_flutter/supabase_flutter.dart';

class SocialGif {
  final String id;
  final String title;
  final String previewUrl;
  final String gifUrl;
  final int width;
  final int height;

  const SocialGif({required this.id, required this.title, required this.previewUrl, required this.gifUrl, required this.width, required this.height});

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

  Future<List<SocialGif>> search(String query, {int limit = 18}) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];
    final response = await _client.functions.invoke('nali-giphy-search', body: {'query': clean, 'limit': limit.clamp(1, 24), 'rating': 'pg-13'}).timeout(const Duration(seconds: 12));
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
