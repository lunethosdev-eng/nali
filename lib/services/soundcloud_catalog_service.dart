import 'package:flutter/foundation.dart';
import 'package:nali/services/provider_service.dart';
import 'package:nali/services/supabase_service.dart';

/// SoundCloud catalog via Edge Function `soundcloud-catalog`.
/// Supports full-track streams (no 30s previews) for:
/// - Permalink URLs (always)
/// - Text queries when the Edge Function has a Client ID
class SoundCloudCatalogService {
  SoundCloudCatalogService._();
  static final SoundCloudCatalogService instance = SoundCloudCatalogService._();

  Future<List<Map<String, dynamic>>> search(String query, {int limit = 24}) async {
    if (!ProviderService.instance.soundCloudEnabled) return const [];

    final q = query.trim();
    if (q.length < 2) return const [];

    final uri = Uri.tryParse(q);
    final isTrackUrl = uri != null &&
        uri.hasScheme &&
        uri.scheme == 'https' &&
        (uri.host == 'soundcloud.com' || uri.host.endsWith('.soundcloud.com'));

    try {
      final body = isTrackUrl
          ? {'url': uri.toString(), 'prefer_full': true}
          : {'query': q, 'limit': limit.clamp(1, 40), 'prefer_full': true};

      final response = await SupabaseService.kokoro.functions
          .invoke('soundcloud-catalog', body: body)
          .timeout(const Duration(seconds: 30));

      final data = response.data;
      if (data is Map && data['error'] != null) {
        debugPrint('SoundCloud: ${data['error']} ${data['detail']}');
        // Fallback: if search failed and looks like URL was wrong, empty
        return const [];
      }

      // Single track resolve
      if (data is Map && (data['stream_url'] != null || data['title'] != null) && data['results'] == null) {
        final item = _mapItem(Map<String, dynamic>.from(data), fallbackUrl: isTrackUrl ? uri.toString() : null);
        return item == null ? const [] : [item];
      }

      // Search list
      List rows = const [];
      if (data is Map) {
        final r = data['results'] ?? data['tracks'] ?? data['collection'];
        if (r is List) rows = r;
      } else if (data is List) {
        rows = data;
      }

      final out = <Map<String, dynamic>>[];
      for (final row in rows) {
        if (row is! Map) continue;
        final item = _mapItem(Map<String, dynamic>.from(row));
        if (item != null) out.add(item);
        if (out.length >= limit) break;
      }
      return out;
    } catch (error, stack) {
      debugPrint('SoundCloud catalog error: $error\n$stack');
      return const [];
    }
  }

  Map<String, dynamic>? _mapItem(Map<String, dynamic> item, {String? fallbackUrl}) {
    // Prefer full progressive / HLS, never advertise 30s preview as primary
    final stream = (item['stream_url'] ??
            item['full_stream_url'] ??
            item['media_url'] ??
            item['audio_url'] ??
            '')
        .toString()
        .trim();
    final preview = (item['preview_url'] ?? item['preview'] ?? '').toString().trim();
    final download = (item['download_url'] ?? '').toString().trim();
    final audio = stream.isNotEmpty
        ? stream
        : (preview.isNotEmpty ? preview : '');

    if (audio.isEmpty && fallbackUrl == null) {
      // still show metadata-only so user can open external
      if ((item['title'] ?? '').toString().isEmpty) return null;
    }

    final permalink = (item['permalink_url'] ?? item['url'] ?? fallbackUrl ?? '').toString();
    final id = (item['id'] ?? permalink).toString();
    final isPreviewOnly = stream.isEmpty && preview.isNotEmpty;

    return {
      'id': id.startsWith('soundcloud:') ? id : 'soundcloud:$id',
      'provider': 'soundcloud',
      'source': 'soundcloud',
      'title': item['title'] ?? 'SoundCloud track',
      'artist': item['artist'] ?? item['user']?['username'] ?? 'SoundCloud',
      'duration': item['duration'] ?? item['duration_seconds'],
      'duration_seconds': item['duration_seconds'] ??
          ((item['duration'] is num && (item['duration'] as num) > 1000)
              ? ((item['duration'] as num) / 1000).round()
              : item['duration']),
      'cover_url': item['thumbnail_url'] ?? item['artwork_url'] ?? item['cover_url'],
      'audio_url': audio.isNotEmpty ? audio : null,
      'stream_url': audio.isNotEmpty ? audio : null,
      'download_url': download.isNotEmpty ? download : null,
      'permalink_url': permalink,
      'downloadable': item['downloadable'] ?? false,
      'is_hls': item['is_hls'] ?? false,
      'playback': isPreviewOnly ? 'preview' : (item['playback'] ?? 'direct_stream'),
      'is_preview': isPreviewOnly,
    };
  }
}
