import 'package:flutter/foundation.dart';
import 'package:nali/services/supabase_service.dart';

/// Public catalog providers. Apple/iTunes and Deezer return official short
/// previews, not full-track streams; the UI labels them as previews.
class MusicDiscoveryService {
  MusicDiscoveryService._();
  static final instance = MusicDiscoveryService._();

  Future<List<Map<String, dynamic>>> search(String provider, String query, {int limit = 25}) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    try {
      final response = await SupabaseService.kokoro.functions.invoke(
        'music-discovery',
        body: {'provider': provider, 'query': q, 'limit': limit.clamp(1, 30)},
      ).timeout(const Duration(seconds: 18));
      final data = response.data;
      final rows = data is Map ? data['results'] : null;
      if (rows is! List) return const [];
      return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row))
          .where((row) => (row['audio_url'] ?? '').toString().startsWith('https://'))
          .toList();
    } catch (error, stack) {
      debugPrint('$provider discovery error: $error\n$stack');
      return const [];
    }
  }

  /// Deezer artist catalog is queried independently of the user's playback-provider toggles.
  Future<List<Map<String, dynamic>>> searchArtists(String query, {int limit = 12}) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    try {
      final response = await SupabaseService.kokoro.functions.invoke('music-discovery',
        body: {'provider': 'deezer_artists', 'query': q, 'limit': limit.clamp(1, 20)})
        .timeout(const Duration(seconds: 14));
      final rows = response.data is Map ? response.data['results'] : null;
      if (rows is! List) return const [];
      return rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (error) { debugPrint('Deezer artist search: $error'); return const []; }
  }

  Future<List<Map<String, dynamic>>> artistTracks(String artistId, {int limit = 50}) async {
    if (!RegExp(r'^\d{1,20}$').hasMatch(artistId)) return const [];
    try {
      final response = await SupabaseService.kokoro.functions.invoke('music-discovery',
        body: {'provider': 'deezer_artist_tracks', 'query': artistId, 'limit': limit.clamp(1, 50)})
        .timeout(const Duration(seconds: 16));
      final rows = response.data is Map ? response.data['results'] : null;
      if (rows is! List) return const [];
      return rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (error) { debugPrint('Deezer artist tracks: $error'); return const []; }
  }



  Future<List<Map<String, dynamic>>> artistAlbums(String artistId, {int limit = 30}) async {
    if (!RegExp(r'^\\d{1,20}$').hasMatch(artistId)) return const [];
    try {
      final response = await SupabaseService.kokoro.functions.invoke(
        'music-discovery',
        body: {'provider': 'deezer_artist_albums', 'query': artistId, 'limit': limit.clamp(1, 30)},
      ).timeout(const Duration(seconds: 16));
      final rows = response.data is Map ? response.data['results'] : null;
      if (rows is! List) return const [];
      return rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (error) {
      debugPrint('Deezer artist albums: $error');
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> relatedArtists(String artistId, {int limit = 12}) async {
    if (!RegExp(r'^\d{1,20}$').hasMatch(artistId)) return const [];
    try {
      final response = await SupabaseService.kokoro.functions.invoke('music-discovery', body: {'provider': 'deezer_related_artists', 'query': artistId, 'limit': limit.clamp(1, 20)}).timeout(const Duration(seconds: 14));
      final rows = response.data is Map ? response.data['results'] : null;
      if (rows is! List) return const [];
      return rows.whereType<Map>().map((e) => Map<String,dynamic>.from(e)).toList();
    } catch (error) { debugPrint('Deezer related artists: $error'); return const []; }
  }

}
