import 'package:flutter/foundation.dart';
import 'package:nali/services/provider_service.dart';
import 'package:nali/services/supabase_service.dart';

/// SoundCloud sin API key ni servidor propio.
///
/// La Edge Function `soundcloud-catalog` extrae un Client ID público desde la
/// web de SoundCloud, resuelve la pista y devuelve la URL de stream completo
/// (MP3 progresivo o HLS).
class SoundCloudCatalogService {
  SoundCloudCatalogService._();
  static final SoundCloudCatalogService instance = SoundCloudCatalogService._();

  Future<List<Map<String, dynamic>>> search(String query, {int limit = 24}) async {
    if (!ProviderService.instance.soundCloudEnabled) return const [];

    final uri = Uri.tryParse(query.trim());
    final isTrackUrl = uri != null &&
        uri.scheme == 'https' &&
        (uri.host == 'soundcloud.com' || uri.host.endsWith('.soundcloud.com'));

    if (!isTrackUrl) {
      debugPrint(
        'SoundCloud global search requires a Client ID; '
        'only permalinks are resolved in no-key mode.',
      );
      return const [];
    }

    try {
      final response = await SupabaseService.kokoro.functions.invoke(
        'soundcloud-catalog',
        body: {'url': uri.toString()},
      ).timeout(const Duration(seconds: 30));

      final row = response.data;
      if (row is! Map) return const [];
      final item = Map<String, dynamic>.from(row);

      if (item['error'] != null) {
        debugPrint('SoundCloud resolver error: ${item['error']} ${item['detail']}');
        return const [];
      }

      final streamUrl = (item['stream_url'] as String?)?.trim();
      final downloadUrl = (item['download_url'] as String?)?.trim();

      return [
        {
          'id': 'soundcloud:${uri.toString()}',
          'provider': 'soundcloud',
          'source': 'soundcloud',
          'title': item['title'] ?? 'SoundCloud track',
          'artist': item['artist'] ?? 'SoundCloud',
          'duration': item['duration'],
          'cover_url': item['thumbnail_url'],
          'audio_url': (streamUrl?.isNotEmpty ?? false) ? streamUrl : null,
          'stream_url': (streamUrl?.isNotEmpty ?? false) ? streamUrl : null,
          'download_url':
              (downloadUrl?.isNotEmpty ?? false) ? downloadUrl : null,
          'permalink_url': item['url'] ?? uri.toString(),
          'downloadable': item['downloadable'] ?? false,
          'is_hls': item['is_hls'] ?? false,
          'playback': item['playback'] ?? 'direct_stream',
        },
      ];
    } catch (error, stack) {
      debugPrint('SoundCloud catalog error: $error\n$stack');
      return const [];
    }
  }
}
