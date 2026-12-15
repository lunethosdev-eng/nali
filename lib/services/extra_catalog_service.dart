import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Extra free/open music catalogs:
/// - Audius (full streams, no key)
/// - Jamendo (CC music; optional client id, falls back to public search)
/// - Bandcamp (resolve public track/album page URLs to stream when possible)
class ExtraCatalogService {
  ExtraCatalogService._();
  static final instance = ExtraCatalogService._();

  static const _ua = 'Nali/1.1 (https://github.com/lunethosdev-eng/nali)';

  Future<List<Map<String, dynamic>>> searchAudius(String query,
      {int limit = 20}) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    try {
      final uri = Uri.https(
        'discoveryprovider.audius.co',
        '/v1/tracks/search',
        {'query': q, 'limit': '$limit', 'app_name': 'Nali'},
      );
      final res = await http
          .get(uri, headers: {'User-Agent': _ua, 'Accept': 'application/json'})
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return const [];
      final body = jsonDecode(res.body);
      final rows = body is Map ? body['data'] : null;
      if (rows is! List) return const [];
      final out = <Map<String, dynamic>>[];
      for (final row in rows.whereType<Map>()) {
        final id = row['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final user = row['user'] is Map
            ? Map<String, dynamic>.from(row['user'] as Map)
            : <String, dynamic>{};
        final stream =
            'https://discoveryprovider.audius.co/v1/tracks/$id/stream?app_name=Nali';
        final art = (row['artwork'] is Map)
            ? (row['artwork']['480x480'] ??
                    row['artwork']['150x150'] ??
                    row['artwork']['1000x1000'])
                ?.toString()
            : null;
        out.add({
          'id': 'audius:$id',
          'title': (row['title'] ?? 'Unknown').toString(),
          'artist': (user['name'] ?? user['handle'] ?? 'Audius').toString(),
          'cover_url': art,
          'audio_url': stream,
          'stream_url': stream,
          'provider': 'audius',
          'source': 'audius',
          'duration_seconds': (row['duration'] as num?)?.toInt(),
          'playback': 'direct_stream',
        });
      }
      return out;
    } catch (e, st) {
      debugPrint('audius search: $e\n$st');
      return const [];
    }
  }

  /// Jamendo needs a free client_id. Without one we still try the public
  /// RSS/search mirror; results may be empty until the user sets a key.
  Future<List<Map<String, dynamic>>> searchJamendo(
    String query, {
    int limit = 20,
    String? clientId,
  }) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    final cid = (clientId ?? '').trim();
    if (cid.isEmpty) return const [];
    try {
      final uri = Uri.https('api.jamendo.com', '/v3.0/tracks/', {
        'client_id': cid,
        'format': 'json',
        'limit': '$limit',
        'search': q,
        'audioformat': 'mp32',
        'include': 'musicinfo',
      });
      final res = await http
          .get(uri, headers: {'User-Agent': _ua, 'Accept': 'application/json'})
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return const [];
      final body = jsonDecode(res.body);
      final rows = body is Map ? body['results'] : null;
      if (rows is! List) return const [];
      return rows.whereType<Map>().map((row) {
        final id = row['id']?.toString() ?? '';
        final audio = (row['audio'] ?? row['audiodownload'])?.toString() ?? '';
        return {
          'id': 'jamendo:$id',
          'title': (row['name'] ?? 'Unknown').toString(),
          'artist': (row['artist_name'] ?? 'Jamendo').toString(),
          'cover_url': row['album_image']?.toString() ?? row['image']?.toString(),
          'audio_url': audio,
          'stream_url': audio,
          'provider': 'jamendo',
          'source': 'jamendo',
          'duration_seconds': (row['duration'] as num?)?.toInt(),
          'playback': 'direct_stream',
        };
      }).where((m) => (m['audio_url'] as String).startsWith('http')).toList();
    } catch (e) {
      debugPrint('jamendo search: $e');
      return const [];
    }
  }

  /// Resolve a public Bandcamp track URL when possible.
  Future<Map<String, dynamic>?> resolveBandcampUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.host.contains('bandcamp.com')) return null;
    try {
      final res = await http
          .get(uri, headers: {'User-Agent': _ua, 'Accept': 'text/html'})
          .timeout(const Duration(seconds: 14));
      if (res.statusCode != 200) return null;
      final html = res.body;
      // data-tralbum JSON embed
      final m = RegExp(r'data-tralbum="([^"]+)"').firstMatch(html);
      if (m == null) return null;
      final decoded = _htmlUnescape(m.group(1)!);
      final json = jsonDecode(decoded);
      if (json is! Map) return null;
      final trackinfo = json['trackinfo'];
      if (trackinfo is! List || trackinfo.isEmpty) return null;
      final first = trackinfo.first;
      if (first is! Map) return null;
      final file = first['file'];
      String? stream;
      if (file is Map) {
        stream = (file['mp3-128'] ?? file.values.first)?.toString();
      }
      if (stream == null || !stream.startsWith('http')) return null;
      final title = (first['title'] ?? json['current']?['title'] ?? 'Bandcamp')
          .toString();
      final artist = (json['artist'] ?? uri.host.split('.').first).toString();
      return {
        'id': 'bandcamp:${uri}',
        'title': title,
        'artist': artist,
        'cover_url': null,
        'audio_url': stream,
        'stream_url': stream,
        'provider': 'bandcamp',
        'source': 'bandcamp',
        'playback': 'direct_stream',
        'external_url': uri.toString(),
      };
    } catch (e) {
      debugPrint('bandcamp resolve: $e');
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> searchBandcamp(String query,
      {int limit = 10}) async {
    // Bandcamp has no public search API; if the query is a URL, resolve it.
    final q = query.trim();
    if (q.contains('bandcamp.com')) {
      final one = await resolveBandcampUrl(q);
      return one == null ? const [] : [one];
    }
    return const [];
  }

  static String _htmlUnescape(String s) => s
      .replaceAll('&quot;', '"')
      .replaceAll('&amp;', '&')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
}
