import 'package:flutter/foundation.dart';
import 'package:nali/services/listening_history.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/supabase_service.dart';

/// "Audio twins" — usuarios con canciones/artistas en común (estilo Spotify).
///
/// Requiere perfiles públicos con `wrapped_share_affinity` y top artists
/// publicados en Supabase (`profiles` + opcional `listening_stats`).
class AudioTwin {
  AudioTwin({
    required this.userId,
    required this.username,
    required this.nickname,
    this.avatarUrl,
    this.region,
    required this.sharedArtists,
    required this.sharedTracks,
    required this.score,
  });

  final String userId;
  final String username;
  final String nickname;
  final String? avatarUrl;
  final String? region;
  final List<String> sharedArtists;
  final List<String> sharedTracks;
  final double score; // 0–1

  String get displayName =>
      nickname.isNotEmpty ? nickname : (username.isNotEmpty ? username : 'Usuario');
}

class AudioTwinsService {
  AudioTwinsService._();
  static final instance = AudioTwinsService._();

  /// Publica (o actualiza) tus tops locales para matching.
  Future<void> publishMyTaste() async {
    if (!SettingsService.instance.wrappedShareAffinity) return;
    final user = SupabaseService.currentUser;
    if (user == null) return;

    final artists = await ListeningHistory.instance.topArtistNames(limit: 15);
    final recent = await ListeningHistory.instance.recent(limit: 80);
    final tracks = <String>[];
    for (final s in recent) {
      final t = (s['title'] ?? '').toString().trim();
      final a = (s['artist'] ?? '').toString().trim();
      if (t.isEmpty) continue;
      final key = '$t · $a'.toLowerCase();
      if (!tracks.contains(key)) tracks.add(key);
      if (tracks.length >= 40) break;
    }

    try {
      await SupabaseService.kokoro.from('profiles').update({
        'top_artists': artists,
        'top_tracks': tracks,
        'wrapped_share_affinity': true,
        if (SettingsService.instance.wrappedShareLocation)
          'wrapped_region': await _approxRegion(),
        'taste_updated_at': DateTime.now().toIso8601String(),
      }).eq('id', user.id);
    } catch (e) {
      debugPrint('AudioTwins publishMyTaste: $e');
    }
  }

  Future<String?> _approxRegion() async {
    // Solo etiqueta gruesa; nunca GPS exacto desde aquí.
    try {
      final profile = await SupabaseService.getProfile();
      final r = profile?['region'] ?? profile?['country'] ?? profile?['wrapped_region'];
      return r?.toString();
    } catch (_) {
      return null;
    }
  }

  /// Busca gemelos de audio entre perfiles que compartieron afinidad.
  Future<List<AudioTwin>> findTwins({int limit = 12}) async {
    final me = SupabaseService.currentUser;
    if (me == null) return [];

    final myArtists = (await ListeningHistory.instance.topArtistNames(limit: 20))
        .map((e) => e.toLowerCase())
        .toSet();
    final recent = await ListeningHistory.instance.recent(limit: 100);
    final myTracks = <String>{};
    for (final s in recent) {
      final t = (s['title'] ?? '').toString().trim().toLowerCase();
      final a = (s['artist'] ?? '').toString().trim().toLowerCase();
      if (t.isNotEmpty) myTracks.add('$t · $a');
    }
    if (myArtists.isEmpty && myTracks.isEmpty) return [];

    List<dynamic> rows = [];
    try {
      rows = await SupabaseService.kokoro
          .from('profiles')
          .select(
              'id, username, nickname, avatar_url, top_artists, top_tracks, wrapped_region, wrapped_share_affinity, is_public')
          .eq('wrapped_share_affinity', true)
          .neq('id', me.id)
          .limit(80);
    } catch (e) {
      debugPrint('AudioTwins query: $e');
      // Fallback: perfiles públicos sin la columna affinity
      try {
        rows = await SupabaseService.kokoro
            .from('profiles')
            .select(
                'id, username, nickname, avatar_url, top_artists, top_tracks, wrapped_region, is_public')
            .eq('is_public', true)
            .neq('id', me.id)
            .limit(80);
      } catch (e2) {
        debugPrint('AudioTwins fallback: $e2');
        return [];
      }
    }

    final twins = <AudioTwin>[];
    for (final raw in rows) {
      final m = Map<String, dynamic>.from(raw as Map);
      final theirArtists = _asStringList(m['top_artists'])
          .map((e) => e.toLowerCase())
          .toSet();
      final theirTracks = _asStringList(m['top_tracks'])
          .map((e) => e.toLowerCase())
          .toSet();

      final sharedA = myArtists.intersection(theirArtists).toList()..sort();
      final sharedT = myTracks.intersection(theirTracks).toList()..sort();
      if (sharedA.isEmpty && sharedT.isEmpty) continue;

      final score = (sharedA.length * 2 + sharedT.length) /
          (myArtists.length * 2 + myTracks.length).clamp(1, 9999);

      twins.add(AudioTwin(
        userId: m['id'].toString(),
        username: (m['username'] ?? '').toString(),
        nickname: (m['nickname'] ?? '').toString(),
        avatarUrl: m['avatar_url']?.toString(),
        region: m['wrapped_region']?.toString(),
        sharedArtists: sharedA.take(8).toList(),
        sharedTracks: sharedT.take(8).toList(),
        score: score.clamp(0.0, 1.0),
      ));
    }

    twins.sort((a, b) => b.score.compareTo(a.score));
    return twins.take(limit).toList();
  }

  List<String> _asStringList(dynamic v) {
    if (v is List) return v.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    if (v is String && v.isNotEmpty) {
      try {
        // maybe JSON array string
        if (v.startsWith('[')) {
          // avoid full json dep issues – simple split
        }
      } catch (_) {}
    }
    return const [];
  }
}
