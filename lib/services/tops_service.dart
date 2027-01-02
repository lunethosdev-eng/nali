import 'package:flutter/foundation.dart';
import 'package:nali/services/supabase_service.dart';

/// Global / catalog tops from song_plays when available, else play-count fields.
class TopsService {
  TopsService._();
  static final instance = TopsService._();

  List<Map<String, dynamic>> _cache = [];
  List<Map<String, dynamic>> artists = [];
  DateTime? _fetchedAt;

  /// Ranking real: reproducciones de la última semana completa (lun-dom, UTC).
  /// Si aún no hay datos, usa la semana en curso. Nunca datos estáticos.
  Future<List<Map<String, dynamic>>> topSongs({int limit = 20}) async {
    if (_fetchedAt != null &&
        DateTime.now().difference(_fetchedAt!) < const Duration(minutes: 15)) {
      return _cache.take(limit).toList();
    }
    // Función agregada (nali_weekly_tops.sql): cuenta a todos los usuarios.
    try {
      final data = await SupabaseService.kokoro.rpc('weekly_tops');
      final all = List<Map<String, dynamic>>.from(data as List);
      if (all.isNotEmpty) {
        _cache = all.where((r) => r['kind'] == 'song').toList();
        artists = all.where((r) => r['kind'] == 'artist').toList();
        await _addCatalog(_cache);
        _fetchedAt = DateTime.now();
        return _cache.take(limit).toList();
      }
    } catch (e) {
      debugPrint('TopsService rpc: $e');
    }
    try {
      final now = DateTime.now().toUtc();
      // La semana cierra cada viernes (00:00 UTC).
      final monday = DateTime.utc(now.year, now.month, now.day - ((now.weekday - DateTime.friday) % 7));
      var rows = await _plays(monday.subtract(const Duration(days: 7)), monday);
      if (rows.isEmpty) rows = await _plays(monday, now);

      final songs = _rank(rows, (r) => '${r['title']}|${r['artist']}');
      artists = _rank(rows, (r) => '${r['artist'] ?? ''}')
          .where((a) => '${a['artist']}'.isNotEmpty)
          .take(20)
          .toList();

      await _addCatalog(songs);
      _cache = songs.take(50).toList();
      _fetchedAt = DateTime.now();
    } catch (e) {
      debugPrint('TopsService: $e');
    }
    return _cache.take(limit).toList();
  }

  Future<void> _addCatalog(List<Map<String, dynamic>> songs) async {
    try {
      final catalog = await SupabaseService.getSongs(limit: 500);
      final byId = {for (final c in catalog) '${c['id']}': c};
      for (final song in songs) {
        song['id'] = '${song['id'] ?? song['song_id'] ?? ''}';
        final match = byId[song['id']];
        if (match != null) {
          for (final e in match.entries) {
            song.putIfAbsent(e.key, () => e.value);
          }
        }
      }
    } catch (e) {
      debugPrint('TopsService catalog: $e');
    }
  }

  Future<List<Map<String, dynamic>>> _plays(DateTime from, DateTime to) async {
    final all = <Map<String, dynamic>>[];
    for (var page = 0; page < 20; page++) {
      final data = await SupabaseService.kokoro
          .from('song_plays')
          .select('song_id, title, artist, user_id')
          .gte('created_at', from.toIso8601String())
          .lt('created_at', to.toIso8601String())
          .order('created_at')
          .range(page * 1000, page * 1000 + 999);
      final chunk = List<Map<String, dynamic>>.from(data as List);
      all.addAll(chunk);
      if (chunk.length < 1000) break;
    }
    return all;
  }

  List<Map<String, dynamic>> _rank(List<Map<String, dynamic>> rows,
      String Function(Map<String, dynamic>) keyOf) {
    final out = <String, Map<String, dynamic>>{};
    final listeners = <String, Set<String>>{};
    for (final row in rows) {
      final key = keyOf(row).toLowerCase();
      final e = out.putIfAbsent(
          key,
          () => {
                'id': '${row['song_id'] ?? ''}',
                'title': row['title'] ?? 'Track',
                'artist': row['artist'] ?? '',
                'play_count': 0,
              });
      e['play_count'] = (e['play_count'] as int) + 1;
      final users = listeners.putIfAbsent(key, () => <String>{});
      if (row['user_id'] != null) users.add('${row['user_id']}');
      e['listeners'] = users.length;
    }
    return out.values.toList()
      ..sort((a, b) =>
          (b['play_count'] as int).compareTo(a['play_count'] as int));
  }
}
