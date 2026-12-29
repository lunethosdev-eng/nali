import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/music_api_service.dart';
import 'package:nali/services/youtube_catalog_service.dart';
import 'package:nali/services/unified_search_service.dart';
import 'package:nali/services/supabase_service.dart';

/// Import Spotify playlists **without** the official Spotify Web API.
/// Flow: user logs in inside an in-app WebView → we extract playlist/track
/// metadata from the open.spotify.com page (DOM / embed / pasted URL) →
/// resolve each track against Pokke catalog (MusicApiService) → save playlist.
class SpotifyWebImportService extends ChangeNotifier {
  static final SpotifyWebImportService instance = SpotifyWebImportService._();
  SpotifyWebImportService._();

  static const _prefsKey = 'pokke_imported_spotify_playlists_v1';

  bool importing = false;
  String status = '';
  double progress = 0;
  String? lastError;

  /// Playlists already imported into Pokke (local cache + optional supabase).
  List<Map<String, dynamic>> imported = [];

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_prefsKey);
      if (raw != null) {
        final list = jsonDecode(raw) as List;
        imported =
            list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveImported() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_prefsKey, jsonEncode(imported));
    notifyListeners();
  }

  /// Guarda cambios (nombre, portada, orden) de una playlist local.
  Future<bool> updateImported(String id, Map<String, dynamic> patch) async {
    await load();
    final i = imported.indexWhere(
        (p) => '${p['id']}' == id || '${p['supabase_id']}' == id);
    if (i < 0) return false;
    imported[i] = {...imported[i], ...patch};
    await _saveImported();
    return true;
  }

  Future<void> removeImported(String id) async {
    await load();
    imported.removeWhere(
        (p) => '${p['id']}' == id || '${p['supabase_id']}' == id);
    await _saveImported();
  }

  /// oEmbed: title + thumbnail for a public playlist URL (no track list).
  Future<Map<String, String>?> oEmbed(String playlistUrl) async {
    try {
      final uri = Uri.parse('https://open.spotify.com/oembed')
          .replace(queryParameters: {'url': playlistUrl});
      final res = await http.get(uri, headers: {
        'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36',
      });
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      return {
        'title': (j['title'] ?? 'Playlist').toString(),
        'thumbnail': (j['thumbnail_url'] ?? '').toString(),
        'provider': (j['provider_name'] ?? 'Spotify').toString(),
      };
    } catch (e) {
      debugPrint('oEmbed: $e');
      return null;
    }
  }

  /// Parse track list from JS extraction payload.
  /// Expected shape from WebView JS:
  /// { name, cover, tracks: [{ title, artist }] }
  Map<String, dynamic>? parseExtracted(dynamic raw) {
    try {
      final map = raw is String
          ? jsonDecode(raw) as Map<String, dynamic>
          : Map<String, dynamic>.from(raw as Map);
      final tracks = <Map<String, String>>[];
      final list = map['tracks'] as List? ?? [];
      for (final t in list) {
        if (t is Map) {
          final title = (t['title'] ?? t['name'] ?? '').toString().trim();
          final artist =
              (t['artist'] ?? t['artists'] ?? t['subtitle'] ?? '').toString().trim();
          if (title.isEmpty) continue;
          tracks.add({'title': title, 'artist': artist});
        } else if (t is String && t.contains(' — ')) {
          final parts = t.split(' — ');
          tracks.add({
            'title': parts.first.trim(),
            'artist': parts.skip(1).join(' — ').trim(),
          });
        }
      }
      if (tracks.isEmpty && (map['name'] == null || map['name'].toString().isEmpty)) {
        return null;
      }
      return {
        'name': (map['name'] ?? map['title'] ?? 'Spotify playlist').toString(),
        'cover': (map['cover'] ?? map['image'] ?? map['thumbnail'] ?? '').toString(),
        'tracks': tracks,
        'source_url': (map['url'] ?? '').toString(),
      };
    } catch (e) {
      debugPrint('parseExtracted: $e');
      return null;
    }
  }

  /// Resolve against YouTube Music first (title+artist+duration), then
  /// unified catalog, then 30s previews from other providers.
  Future<Map<String, dynamic>?> resolveTrack({
    required String title,
    required String artist,
    int? durationSeconds,
  }) async {
    final q = artist.isEmpty ? title : '$title $artist';
    try {
      // 1) YouTube Music catalog (preferred full stream)
      try {
        final yt = await YoutubeCatalogService.instance.search(q, limit: 10);
        final best = _bestMatch(yt, title, artist, durationSeconds);
        if (best != null) {
          best['provider'] = best['provider'] ?? 'youtube_music';
          return best;
        }
        if (yt.isNotEmpty) {
          final c = Map<String, dynamic>.from(yt.first);
          c['provider'] = c['provider'] ?? 'youtube_music';
          return c;
        }
      } catch (e) {
        debugPrint('resolveTrack YT: $e');
      }

      // 2) Unified search (all enabled providers)
      try {
        final unified =
            await UnifiedSearchService.instance.search(q, limitPerProvider: 6);
        final best = _bestMatch(
          [...unified.youtube, ...unified.supabase, ...unified.remote],
          title,
          artist,
          durationSeconds,
        );
        if (best != null) return best;
      } catch (e) {
        debugPrint('resolveTrack unified: $e');
      }

      // 3) Local Supabase + Music API
      final local = await SupabaseService.searchSongs(q, limit: 8);
      var best = _bestMatch(local, title, artist, durationSeconds);
      if (best != null) return best;

      final remote = await MusicApiService.search(q);
      best = _bestMatch(remote, title, artist, durationSeconds);
      if (best != null) return best;
      if (remote.isNotEmpty) return remote.first; // preview fallback
    } catch (e) {
      debugPrint('resolveTrack $title: $e');
    }
    return null;
  }

  /// Score by title, artist, and optional duration (±8s tolerance).
  Map<String, dynamic>? _bestMatch(
    List<Map<String, dynamic>> list,
    String title,
    String artist, [
    int? durationSeconds,
  ]) {
    if (list.isEmpty) return null;
    final tl = title.toLowerCase().trim();
    final al = artist.toLowerCase().trim();
    Map<String, dynamic>? best;
    var bestScore = -1;
    for (final s in list) {
      final st = (s['title'] ?? '').toString().toLowerCase().trim();
      final sa = (s['artist'] ?? '').toString().toLowerCase().trim();
      var score = 0;
      if (st == tl) {
        score += 50;
      } else if (st.contains(tl) || tl.contains(st)) {
        score += 25;
      } else {
        continue;
      }
      if (al.isNotEmpty) {
        if (sa == al) {
          score += 30;
        } else if (sa.contains(al) || al.contains(sa)) {
          score += 18;
        }
      }
      if (durationSeconds != null && durationSeconds > 0) {
        final d = ((s['duration_seconds'] ?? s['duration'] ?? s['durationSeconds']) as num?)
                ?.toInt() ??
            0;
        if (d > 0) {
          final diff = (d - durationSeconds).abs();
          if (diff <= 3) {
            score += 25;
          } else if (diff <= 8) {
            score += 12;
          } else if (diff > 25) {
            score -= 15;
          }
        }
      }
      // Prefer full streams over previews
      final url = (s['audio_url'] ?? s['stream_url'] ?? '').toString();
      if (url.isNotEmpty && !url.contains('preview')) score += 8;
      if (score > bestScore) {
        bestScore = score;
        best = s;
      }
    }
    return bestScore >= 25 ? best : null;
  }

  /// iTunes / Deezer cover lookup for import list UI.
  Future<String?> fetchCover({required String title, required String artist}) async {
    final q = Uri.encodeComponent(artist.isEmpty ? title : '$title $artist');
    try {
      final itunes = Uri.parse(
          'https://itunes.apple.com/search?term=$q&entity=song&limit=1');
      final res = await http.get(itunes);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final results = data['results'] as List? ?? [];
        if (results.isNotEmpty) {
          final art = (results.first as Map)['artworkUrl100']?.toString();
          if (art != null && art.isNotEmpty) {
            return art.replaceAll('100x100bb', '300x300bb');
          }
        }
      }
    } catch (_) {}
    try {
      final deezer = Uri.parse('https://api.deezer.com/search?q=$q&limit=1');
      final res = await http.get(deezer);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final results = data['data'] as List? ?? [];
        if (results.isNotEmpty) {
          final album = (results.first as Map)['album'] as Map?;
          final cover = album?['cover_medium']?.toString() ??
              album?['cover']?.toString();
          if (cover != null && cover.isNotEmpty) return cover;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Convenience for the custom import UI (selected tracks + oEmbed meta).
  Future<Map<String, dynamic>?> importTracks({
    required String playlistName,
    String? coverUrl,
    required List<Map<String, dynamic>> tracks,
    String? sourceUrl,
    void Function(String msg, double prog)? onProgress,
  }) {
    return importPlaylist({
      'name': playlistName,
      'cover': coverUrl ?? '',
      'source_url': sourceUrl,
      'tracks': tracks
          .map((e) => {
                'title': e['title']?.toString() ?? '',
                'artist': e['artist']?.toString() ?? '',
                'duration': (e['duration'] ?? e['duration_seconds'] ?? '').toString(),
                'cover_url': (e['cover_url'] ?? '').toString(),
              })
          .toList(),
    }, onProgress: onProgress);
  }

  /// Import a fully extracted playlist into Pokke.
  Future<Map<String, dynamic>?> importPlaylist(
    Map<String, dynamic> extracted, {
    void Function(String msg, double prog)? onProgress,
  }) async {
    importing = true;
    lastError = null;
    status = 'Resolviendo canciones…';
    progress = 0;
    notifyListeners();

    final name = (extracted['name'] ?? 'Spotify').toString();
    final cover = (extracted['cover'] ?? '').toString();
    final tracks = (extracted['tracks'] as List?)
            ?.map((e) => Map<String, String>.from(
                (e as Map).map((k, v) => MapEntry(k.toString(), v.toString()))))
            .toList() ??
        <Map<String, String>>[];

    final resolved = <Map<String, dynamic>>[];
    final seenKeys = <String>{};
    for (var i = 0; i < tracks.length; i++) {
      final tr = tracks[i];
      final title = (tr['title'] ?? '').trim();
      final artist = (tr['artist'] ?? '').trim();
      if (title.isEmpty) continue;
      final key = '${title.toLowerCase()}|${artist.toLowerCase()}';
      if (seenKeys.contains(key)) continue;
      seenKeys.add(key);

      status = 'Buscando: $title';
      progress = tracks.isEmpty ? 1.0 : (i + 1) / tracks.length;
      onProgress?.call(status, progress);
      notifyListeners();

      final dur = int.tryParse((tr['duration'] ?? tr['duration_seconds'] ?? '').toString());
      final song = await resolveTrack(title: title, artist: artist, durationSeconds: dur);
      if (song != null) {
        final m = Map<String, dynamic>.from(song);
        m['title'] ??= title;
        m['artist'] ??= artist;
        if ((m['cover_url'] ?? '').toString().isEmpty &&
            (tr['cover_url'] ?? '').toString().isNotEmpty) {
          m['cover_url'] = tr['cover_url'];
        }
        m.remove('missing');
        resolved.add(m);
      } else {
        resolved.add({
          'title': title,
          'artist': artist,
          'cover_url': tr['cover_url'],
          'missing': true,
        });
      }
    }

    final found = resolved.where((e) => e['missing'] != true).toList();
    final playlist = {
      'id': 'sp_imp_${DateTime.now().millisecondsSinceEpoch}',
      'name': name,
      'cover_url': cover.isNotEmpty ? cover : null,
      'source': 'spotify_web',
      'source_url': extracted['source_url'],
      // Keep ALL resolved rows (found + missing) for UI; detail filters missing.
      'tracks': found.isNotEmpty ? found : resolved,
      'track_count': found.length,
      'found_count': found.length,
      'created_at': DateTime.now().toIso8601String(),
    };

    // Persist locally
    imported.insert(0, playlist);
    await _saveImported();

    // Best-effort: also mirror into Supabase playlists if user is logged in
    try {
      final uid = SupabaseService.currentUser?.id;
      if (uid != null) {
        final trackPayload = resolved
            .where((e) => e['missing'] != true)
            .map((s) => {
                  'title': s['title'],
                  'artist': s['artist'],
                  'cover_url': s['cover_url'],
                  'stream_url': s['audio_url'] ?? s['stream_url'],
                  'id': s['id'],
                })
            .toList();
        final row = await SupabaseService.kokoro.from('playlists').insert({
          'user_id': uid,
          'name': name,
          'cover_url': cover.isNotEmpty ? cover : null,
          'source': 'spotify_web',
          'track_count': trackPayload.length,
          // Snapshot so reinstall still has songs even if playlist_songs fails.
          'tracks_json': trackPayload,
        }).select().maybeSingle();
        final pid = row?['id'];
        if (pid != null) {
          var pos = 0;
          for (var i = 0; i < resolved.length; i++) {
            final s = resolved[i];
            if (s['missing'] == true) continue;
            final row = <String, dynamic>{
              'playlist_id': pid,
              'title': s['title']?.toString() ?? '',
              'artist': s['artist']?.toString() ?? '',
              'cover_url': s['cover_url'],
              'stream_url': s['audio_url'] ?? s['stream_url'],
              'duration': (s['duration_seconds'] ?? s['duration']) is num
                  ? ((s['duration_seconds'] ?? s['duration']) as num).round()
                  : int.tryParse((s['duration_seconds'] ?? s['duration'] ?? '').toString()),
              'position': pos,
            };
            final sid = s['id']?.toString();
            if (sid != null && sid.isNotEmpty && !sid.startsWith('sp_')) {
              row['song_id'] = sid;
            }
            try {
              await SupabaseService.kokoro.from('playlist_songs').insert(row);
              pos++;
            } catch (e) {
              debugPrint('playlist_songs insert fail #$i: $e');
              // Retry without song_id (FK issues)
              try {
                row.remove('song_id');
                await SupabaseService.kokoro.from('playlist_songs').insert(row);
                pos++;
              } catch (e2) {
                debugPrint('playlist_songs retry fail #$i: $e2');
              }
            }
          }
          playlist['supabase_id'] = pid;
          await _saveImported();
        }
      }
    } catch (e) {
      debugPrint('supabase playlist mirror: $e');
    }

    importing = false;
    status = 'Listo · ${playlist['found_count']}/${playlist['track_count']} canciones';
    progress = 1;
    notifyListeners();
    return playlist;
  }
}
