import 'package:supabase_flutter/supabase_flutter.dart';

/// User-scoped persistence for Nali AI Studio conversations and explicit memories.
/// The database enforces ownership with RLS; this class never stores provider keys.
class AiStudioRepository {
  AiStudioRepository._();
  static final AiStudioRepository instance = AiStudioRepository._();

  SupabaseClient get _db => Supabase.instance.client;
  String? get _userId => _db.auth.currentUser?.id;

  Future<List<Map<String, dynamic>>> conversations({int limit = 40}) async {
    if (_userId == null) return [];
    final rows = await _db.from('ai_studio_conversations')
        .select('id,title,provider,model,created_at,updated_at')
        .order('updated_at', ascending: false).limit(limit);
    return (rows as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<String> createConversation({required String title, String provider = 'auto'}) async {
    final uid = _userId;
    if (uid == null) throw StateError('Inicia sesión para guardar tu historial.');
    final row = await _db.from('ai_studio_conversations').insert({
      'user_id': uid,
      'title': title.trim().isEmpty ? 'Nueva conversación' : title.trim().substring(0, title.trim().length.clamp(1, 90).toInt()),
      'provider': provider,
    }).select('id').single();
    return row['id'].toString();
  }

  Future<List<Map<String, dynamic>>> messages(String conversationId) async {
    final rows = await _db.from('ai_studio_messages').select('id,role,content,metadata,created_at')
        .eq('conversation_id', conversationId).order('created_at');
    return (rows as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> addMessage({required String conversationId, required String role,
    required String content, Map<String, dynamic>? metadata}) async {
    final uid = _userId;
    if (uid == null) throw StateError('Inicia sesión para guardar tu historial.');
    await _db.from('ai_studio_messages').insert({
      'conversation_id': conversationId, 'user_id': uid, 'role': role,
      'content': content, 'metadata': metadata ?? <String, dynamic>{},
    });
    await _db.from('ai_studio_conversations').update({'updated_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', conversationId);
  }

  Future<List<String>> memories({int limit = 30}) async {
    if (_userId == null) return [];
    final rows = await _db.from('ai_studio_memory').select('content')
        .order('updated_at', ascending: false).limit(limit);
    return (rows as List).map((e) => e['content'].toString()).toList();
  }

  Future<void> saveMemory(String content) async {
    final uid = _userId;
    final value = content.trim();
    if (uid == null) throw StateError('Inicia sesión para guardar memoria.');
    if (value.isEmpty || value.length > 1200) throw ArgumentError('La memoria debe tener entre 1 y 1200 caracteres.');
    await _db.from('ai_studio_memory').insert({'user_id': uid, 'content': value, 'memory_type': 'user_note'});
  }

  Future<void> deleteMemory(String id) async {
    await _db.from('ai_studio_memory').delete().eq('id', id);
  }
}
