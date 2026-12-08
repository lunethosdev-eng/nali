import 'package:flutter/foundation.dart';
import 'package:nali/services/supabase_service.dart';

class YoutubeResolvedStream {
  const YoutubeResolvedStream({
    required this.url,
    this.durationSeconds,
    this.mimeType,
    this.bitrate,
  });

  final String url;
  final int? durationSeconds;
  final String? mimeType;
  final int? bitrate;
}

/// Cross-platform InnerTube stream adapter.
///
/// Android is routed to the native Kotlin/Media3 resolver by PlayerController.
/// Web, iOS and desktop use this authenticated Supabase Edge Function adapter;
/// the browser never calls YouTube's InnerTube endpoints directly.
class YoutubeStreamService {
  YoutubeStreamService._();
  static final YoutubeStreamService instance = YoutubeStreamService._();

  bool _isSupportedStreamUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https' || !uri.hasAuthority) return false;
    final host = uri.host.toLowerCase();
    return host == 'googlevideo.com' || host.endsWith('.googlevideo.com');
  }

  Future<String> resolve(String videoId, {bool force = false}) async =>
      (await resolveDetailed(videoId, force: force)).url;

  Future<YoutubeResolvedStream> resolveDetailed(
    String videoId, {
    bool force = false,
  }) async {
    final id = videoId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)) {
      throw ArgumentError('Invalid YouTube video ID');
    }

    // A forced refresh is one request, not two identical forced requests.
    final attempts = force ? const [true] : const [false, true];
    Object? lastError;
    for (final attemptForce in attempts) {
      try {
        final response = await SupabaseService.kokoro.functions
            .invoke(
              'youtube-music-stream',
              body: {'videoId': id, 'force': attemptForce},
            )
            .timeout(const Duration(seconds: 50));
        final payload = response.data;
        final rawUrl =
            payload is Map ? (payload['audio_url'] ?? '').toString().trim() : '';
        if (!_isSupportedStreamUrl(rawUrl)) {
          final detail =
              payload is Map ? payload['detail']?.toString() : null;
          lastError = StateError(
            detail?.isNotEmpty == true
                ? 'InnerTube stream unavailable: $detail'
                : 'InnerTube did not return a valid Google video stream',
          );
          if (!attemptForce) continue;
          throw lastError;
        }

        final rawDuration =
            payload is Map ? payload['duration_seconds'] : null;
        final duration = rawDuration is num
            ? rawDuration.round()
            : int.tryParse(rawDuration?.toString() ?? '');
        final rawBitrate = payload is Map ? payload['bitrate'] : null;
        final bitrate = rawBitrate is num
            ? rawBitrate.round()
            : int.tryParse(rawBitrate?.toString() ?? '');
        final mime =
            payload is Map ? payload['mime_type']?.toString() : null;

        debugPrint(
          'YouTube Music InnerTube stream resolved for $id '
          '(force=$attemptForce, web=$kIsWeb)',
        );
        return YoutubeResolvedStream(
          url: rawUrl,
          durationSeconds: duration != null && duration > 0 ? duration : null,
          mimeType: mime?.isNotEmpty == true ? mime : null,
          bitrate: bitrate,
        );
      } catch (error) {
        lastError = error;
        if (!attemptForce) continue;
        rethrow;
      }
    }
    throw lastError ?? StateError('InnerTube stream unavailable');
  }
}
