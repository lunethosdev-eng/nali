import 'dart:convert';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/supabase_service.dart';

/// AI helper facade. Provider credentials remain server-side in Supabase
/// Edge Function secrets; every operation uses the shared multi-provider router.
class AiService {
  static final AiService instance = AiService._();
  AiService._();

  bool get enabled => SettingsService.instance.flag('beta_ai', def: true);

  Future<String?> _chat(
    List<Map<String, String>> messages, {
    String operation = 'chat',
    String profile = 'balanced',
    double temperature = 0.35,
    int maxTokens = 1200,
  }) async {
    if (!enabled || !SupabaseService.isLoggedIn ||
        SupabaseService.kokoro.auth.currentSession == null) return null;
    try {
      final response = await SupabaseService.kokoro.functions.invoke(
        'nali-ai-router',
        body: {
          'messages': messages,
          'operation': operation,
          'profile': profile,
          'temperature': temperature,
          'max_tokens': maxTokens,
        },
      ).timeout(const Duration(seconds: 45));
      if (response.data is! Map) return null;
      final payload = Map<String, dynamic>.from(response.data as Map);
      final choices = payload['choices'];
      if (choices is! List || choices.isEmpty) return null;
      final first = choices.first;
      final message = first is Map ? first['message'] : null;
      final content = message is Map ? message['content']?.toString().trim() : null;
      return content == null || content.isEmpty ? null : content;
    } catch (_) {
      return null;
    }
  }

  /// Translate lyrics through whichever configured AI provider is available.
  Future<String?> translateLyrics(String lyrics, {String targetLang = 'es'}) async {
    if (!enabled || lyrics.trim().isEmpty) return null;
    return _chat([
      {
        'role': 'system',
        'content': 'Translate lyrics to $targetLang. For each line: original, then a line starting with "· " for translation. Keep [mm:ss.xx] timestamps on originals. No commentary.',
      },
      {'role': 'user', 'content': lyrics},
    ], operation: 'lyrics_translation', profile: 'balanced', temperature: 0.2, maxTokens: 4096);
  }

  /// Estimate a karaoke fill multiplier from tempo and lyric density.
  Future<double?> karaokeSpeedHint({
    required String title,
    required String artist,
    String? sampleLyrics,
    int? durationSeconds,
  }) async {
    if (!enabled) return null;
    final prompt = '''
Song: "$title" by $artist.
${durationSeconds != null ? 'Duration ~${durationSeconds}s.' : ''}
${sampleLyrics != null && sampleLyrics.isNotEmpty ? 'Sample lyrics:\n${sampleLyrics.substring(0, sampleLyrics.length.clamp(0, 400))}' : ''}
Return ONLY a JSON object: {"bpm_guess": number, "karaoke_fill_multiplier": number between 0.75 and 1.55}.
Higher multiplier = faster letter fill; lower = slower.
''';
    final content = await _chat([
      {'role': 'system', 'content': 'You estimate song tempo for karaoke UI. Reply with pure JSON only.'},
      {'role': 'user', 'content': prompt},
    ], operation: 'karaoke_speed_hint', profile: 'economic', temperature: 0.1, maxTokens: 160);
    if (content == null) return null;
    try {
      final cleaned = content.replaceAll(RegExp(r'```json|```'), '').trim();
      final data = jsonDecode(cleaned) as Map<String, dynamic>;
      final value = (data['karaoke_fill_multiplier'] as num?)?.toDouble();
      return value?.clamp(0.75, 1.55).toDouble();
    } catch (_) {
      return null;
    }
  }

  /// Compatibility entry point retained for existing callers. Provider choice
  /// is now controlled centrally by Supabase rather than bypassing the router.
  Future<String?> openRouterChat(String system, String user,
      {String model = 'openai/gpt-4o-mini'}) async {
    return _chat([
      {'role': 'system', 'content': system},
      {'role': 'user', 'content': user},
    ], operation: 'creative_chat', profile: 'advanced', temperature: 0.4, maxTokens: 2048);
  }
}
