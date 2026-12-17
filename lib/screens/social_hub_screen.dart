import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';

import '../services/social_gif_service.dart';
import '../services/ai_service.dart';
import '../services/social_e2ee_service.dart';
import 'private_friends_map_screen.dart';

/// Flutter entry point for Nali's existing friends, messaging and stories tables.
/// All reads/writes are user-scoped and rely on the project's RLS policies.
class SocialHubScreen extends StatefulWidget {
  const SocialHubScreen({super.key});
  @override
  State<SocialHubScreen> createState() => _SocialHubScreenState();
}

class _SocialHubScreenState extends State<SocialHubScreen> {
  final _db = Supabase.instance.client;
  final _search = TextEditingController();
  final _inboxSearch = TextEditingController();
  String _inboxQuery = '';
  bool _busy = false;
  bool _aiCanReadMessages = false;
  List<Map<String, dynamic>> _friends = [];
  List<Map<String, dynamic>> _requests = [];
  List<Map<String, dynamic>> _stories = [];
  Map<String, Map<String, dynamic>> _storyProfiles = {};
  List<Map<String, dynamic>> _chats = [];
  Map<String, int> _activityStats = {'messages': 0, 'stories': 0, 'reactions': 0, 'friends': 0};
  String? _error;
  RealtimeChannel? _socialChannel;
  String? get _uid => _db.auth.currentUser?.id;
  late Future<Map<String, dynamic>?> _currentProfileFuture;

  @override
  void initState() {
    super.initState();
    _currentProfileFuture = _uid == null
        ? Future.value(null)
        : _db.from('profiles').select('username,display_name').eq('id', _uid!).maybeSingle();
    _loadAiPrivacyPreference();
    _loadAll();
    _subscribeSocial();
  }

  String get _aiPrivacyKey => 'nali_social_ai_read_messages_${_uid ?? 'guest'}';

  Future<void> _loadAiPrivacyPreference() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) setState(() => _aiCanReadMessages = prefs.getBool(_aiPrivacyKey) ?? false);
  }

  Future<void> _setAiMessageAccess(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_aiPrivacyKey, enabled);
    if (mounted) setState(() => _aiCanReadMessages = enabled);
  }

  void _subscribeSocial() {
    final uid = _uid;
    if (uid == null) return;
    _socialChannel = _db.channel('nali-social-$uid')
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'friendships', callback: (_) { if (mounted) _loadAll(); })
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'stories', callback: (_) { if (mounted) _loadAll(); })
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'messages', callback: (_) { if (mounted) _loadAll(); })
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'story_reactions', callback: (_) { if (mounted) _loadAll(); })
      .subscribe();
  }

  @override
  void dispose() {
    if (_socialChannel != null) _db.removeChannel(_socialChannel!);
    _search.dispose();
    _inboxSearch.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    if (_uid == null) { setState(() => _error = 'Inicia sesión para usar las funciones sociales.'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      final uid = _uid!;
      await SocialE2eeService.instance.registerCurrentDevice();
      final links = await _db.from('friendships').select().or('requester_id.eq.$uid,addressee_id.eq.$uid').order('updated_at', ascending: false);
      final accepted = <Map<String, dynamic>>[];
      final incoming = <Map<String, dynamic>>[];
      final ids = <String>{};
      for (final raw in links) {
        final row = Map<String, dynamic>.from(raw);
        final other = row['requester_id'] == uid ? row['addressee_id'] : row['requester_id'];
        if (other is String) ids.add(other);
        if (row['status'] == 'accepted') accepted.add(row);
        if (row['status'] == 'pending' && row['addressee_id'] == uid) incoming.add(row);
      }
      final profiles = ids.isEmpty ? <dynamic>[] : await _db.from('profiles').select('id,username,display_name,avatar_url,status_text,show_listening').inFilter('id', ids.toList());
      final byId = {for (final p in profiles) p['id'].toString(): Map<String, dynamic>.from(p)};
      for (final row in [...accepted, ...incoming]) {
        final other = row['requester_id'] == uid ? row['addressee_id'] : row['requester_id'];
        row['profile'] = byId[other.toString()] ?? {'id': other, 'username': 'usuario'};
      }
      final memberships = await _db.from('conversation_members').select('conversation_id,last_read_at,joined_at').eq('user_id', uid).order('joined_at', ascending: false);
      final conversationIds = memberships.map((m) => m['conversation_id'].toString()).toList();
      final chatRows = <Map<String, dynamic>>[];
      final localPrefs = await SharedPreferences.getInstance();
      if (conversationIds.isNotEmpty) {
        final convs = await _db.from('conversations').select('id,title,is_group,created_at').inFilter('id', conversationIds);
        for (final conv in convs) {
          final last = await _db.from('messages').select('body,created_at,sender_id').eq('conversation_id', conv['id']).order('created_at', ascending: false).limit(1);
          var title = (conv['title'] ?? '').toString();
          String? avatarUrl;
          if (conv['is_group'] != true && title.isEmpty) {
            final members = await _db.from('conversation_members').select('user_id')
              .eq('conversation_id', conv['id']).neq('user_id', uid).limit(1);
            if (members.isNotEmpty) {
              final profile = await _db.from('profiles').select('display_name,username,avatar_url')
                .eq('id', members.first['user_id']).maybeSingle();
              title = (profile?['display_name'] ?? profile?['username'] ?? 'Chat').toString();
              avatarUrl = profile?['avatar_url']?.toString();
            }
          }
          final nickname = localPrefs.getString('nali_chat_nickname_${uid}_${conv['id']}');
          if (nickname != null && nickname.trim().isNotEmpty && conv['is_group'] != true) title = nickname.trim();
          chatRows.add({...Map<String, dynamic>.from(conv), 'title': title.isEmpty ? (conv['is_group'] == true ? 'Grupo' : 'Chat') : title,
            'avatar_url': avatarUrl, 'last_message': last.isEmpty ? null : last.first});
        }
        chatRows.sort((a, b) {
          final left = DateTime.tryParse(a['last_message']?['created_at']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
          final right = DateTime.tryParse(b['last_message']?['created_at']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
          return right.compareTo(left);
        });
      }
      final stories = await _db.from('stories').select('id,user_id,media_url,media_type,caption,background,expires_at,created_at,audience').gt('expires_at', DateTime.now().toUtc().toIso8601String()).order('created_at', ascending: false).limit(80);
      final storyUserIds = stories.map((row) => row['user_id'].toString()).toSet().toList();
      final storyProfiles = <String, Map<String, dynamic>>{};
      if (storyUserIds.isNotEmpty) {
        final profiles = await _db.from('profiles').select('id,username,display_name,avatar_url').inFilter('id', storyUserIds);
        for (final profile in profiles) {
          storyProfiles[profile['id'].toString()] = Map<String, dynamic>.from(profile);
        }
      }
      List<List<dynamic>> activity;
      try {
        activity = await Future.wait([
          _db.from('messages').select('id').eq('sender_id', uid).isFilter('deleted_at', null),
          _db.from('stories').select('id').eq('user_id', uid),
          _db.from('story_reactions').select('id').eq('user_id', uid),
          _db.from('friendships').select('id').eq('status', 'accepted').or('requester_id.eq.$uid,addressee_id.eq.$uid'),
        ]);
      } catch (_) {
        activity = [<dynamic>[], <dynamic>[], <dynamic>[], <dynamic>[]];
      }
      if (!mounted) return;
      setState(() {
        _friends = accepted.map((e) => {...e, 'profile': e['profile']}).toList();
        _requests = incoming.map((e) => {...e, 'profile': e['profile']}).toList();
        _stories = stories.map((e) => Map<String, dynamic>.from(e)).toList();
        _storyProfiles = storyProfiles;
        _chats = chatRows;
        _activityStats = {'messages': activity[0].length, 'stories': activity[1].length, 'reactions': activity[2].length, 'friends': activity[3].length};
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudieron cargar las funciones sociales: $e');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _findAndRequest() async {
    final username = _search.text.trim().replaceFirst(RegExp(r'^@'), '');
    if (username.length < 3 || _uid == null) return;
    setState(() => _busy = true);
    try {
      final result = await _db.from('profiles').select('id,username,display_name,avatar_url').ilike('username', username).neq('id', _uid!).limit(1);
      if (result.isEmpty) throw Exception('No se encontró ese usuario.');
      final target = result.first;
      await _db.from('friendships').insert({'requester_id': _uid, 'addressee_id': target['id'], 'status': 'pending'});
      _search.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Solicitud enviada a @${target['username']}.')));
      await _loadAll();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar: $e')));
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _respond(Map<String, dynamic> request, bool accept) async {
    try {
      await _db.from('friendships').update({'status': accept ? 'accepted' : 'blocked', 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', request['id']);
      await _loadAll();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo actualizar la solicitud: $e'))); }
  }

  Future<void> _openChat(Map<String, dynamic> friend) async {
    final otherId = friend['profile']['id'].toString();
    try {
      String? conversationId;
      final mine = await _db.from('conversation_members').select('conversation_id').eq('user_id', _uid!);
      for (final membership in mine) {
        final id = membership['conversation_id'].toString();
        final members = await _db.from('conversation_members').select('user_id').eq('conversation_id', id);
        final ids = members.map((m) => m['user_id'].toString()).toSet();
        if (ids.length == 2 && ids.contains(otherId) && ids.contains(_uid)) {
          conversationId = id;
          break;
        }
      }
      if (conversationId == null) {
        final created = await _db.from('conversations').insert({'created_by': _uid, 'is_group': false}).select('id').single();
        conversationId = created['id'].toString();
        await _db.from('conversation_members').insert([
          {'conversation_id': conversationId, 'user_id': _uid},
          {'conversation_id': conversationId, 'user_id': otherId},
        ]);
      }
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => _SocialChatScreen(conversationId: conversationId!, title: (friend['profile']['display_name'] ?? friend['profile']['username'] ?? 'Chat').toString())));
      await _loadAll();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo abrir el chat: $e'))); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff0b0c10),
    body: SafeArea(
      child: RefreshIndicator(
        onRefresh: _loadAll,
        color: const Color(0xffc9c5ff),
        backgroundColor: const Color(0xff202129),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 18, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: FutureBuilder<Map<String, dynamic>?>(
                        future: _currentProfileFuture,
                        builder: (context, snapshot) {
                          final profile = snapshot.data ?? const <String, dynamic>{};
                          final title = (profile['username'] ?? profile['display_name'] ?? 'Nali').toString();
                          return Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w800, letterSpacing: -.5));
                        },
                      ),
                    ),
                    IconButton(
                      tooltip: 'Agregar amistad',
                      onPressed: _showAddFriendDialog,
                      icon: const Icon(Icons.person_add_alt_1_rounded, color: Colors.white70, size: 22),
                    ),
                    IconButton(
                      tooltip: 'Nuevo chat',
                      onPressed: _friends.isEmpty ? null : () => _showFriendsForChat(),
                      icon: const Icon(Icons.edit_outlined, color: Colors.white, size: 25),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
                child: TextField(
                  controller: _inboxSearch,
                  onChanged: (value) => setState(() => _inboxQuery = value.trim().toLowerCase()),
                  onSubmitted: (_) { if (_inboxQuery.isEmpty) _openLyraAssistant(); },
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Busca o pregunta a Lyra AI',
                    hintStyle: const TextStyle(color: Colors.white54),
                    prefixIcon: const Icon(Icons.search_rounded, color: Colors.white70),
                    suffixIcon: IconButton(onPressed: _openLyraAssistant, tooltip: 'Lyra AI',
                      icon: const Icon(Icons.auto_awesome_rounded, color: Color(0xffc9baff))),
                    filled: true,
                    fillColor: const Color(0xff22242c),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(vertical: 15),
                  ),
                ),
              ),
            ),
            if (_inboxQuery.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Amistades', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)),
                    ..._friends.where((friend) {
                      final profile = Map<String, dynamic>.from(friend['profile']);
                      final value = '${profile['username'] ?? ''} ${profile['display_name'] ?? ''}'.toLowerCase();
                      return value.contains(_inboxQuery);
                    }).map((friend) {
                      final profile = Map<String, dynamic>.from(friend['profile']);
                      return _profileTile(profile, trailing: const Icon(Icons.chat_bubble_outline, color: Colors.white70),
                        onTap: () { _inboxSearch.clear(); setState(() => _inboxQuery = ''); _openChat(friend); });
                    }),
                  ]),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                child: Row(
                  children: [
                    const Expanded(child: Text('Historias y pensamientos', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700))),
                    TextButton(onPressed: _createStory, child: const Text('Crear +')),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 112,
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  scrollDirection: Axis.horizontal,
                  children: [
                    _storyBubble(label: 'Tu historia', isMine: true, onTap: _createStory),
                    ..._stories.map((story) {
                      final profile = _storyProfiles[story['user_id']?.toString()] ?? const <String, dynamic>{};
                      final label = (profile['display_name'] ?? profile['username'] ?? 'Historia').toString();
                      return _storyBubble(
                        label: label,
                        imageUrl: profile['avatar_url']?.toString(),
                        onTap: () => _showStory(story),
                        isThought: story['media_type'] == 'text',
                        expiresAt: story['expires_at']?.toString(),
                      );
                    }),
                    if (_stories.isEmpty)
                      _storyBubble(label: 'Comparte algo', isMine: false, onTap: _createStory, isThought: true),
                    _storyBubble(
                      label: 'Mapa',
                      isMap: true,
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PrivateFriendsMapScreen())),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
                child: Row(children: [
                  const Expanded(child: Text('Mensajes', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800))),
                  TextButton(onPressed: _showFriendRequests, child: const Text('Solicitudes')),
                ]),
              ),
            ),
            if (_requests.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: const Color(0xff20222a), borderRadius: BorderRadius.circular(16)),
                    child: Row(children: [
                      const Icon(Icons.person_add_alt_1, color: Color(0xffb9b3ff)),
                      const SizedBox(width: 10),
                      Expanded(child: Text('${_requests.length} solicitudes pendientes', style: const TextStyle(color: Colors.white))),
                      TextButton(onPressed: _showFriendRequests, child: const Text('Revisar')),
                    ]),
                  ),
                ),
              ),
            if (_busy && _chats.isEmpty)
              const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))),
            if (_chats.isEmpty && !_busy)
              const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.fromLTRB(24, 28, 24, 48), child: Center(child: Text('Tus conversaciones aparecerán aquí.', style: TextStyle(color: Colors.white54))))),
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final c = _chats[index];
                  final last = c['last_message'] as Map?;
                  final subtitle = (last?['body'] ?? 'Empieza una conversación').toString();
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
                    leading: CircleAvatar(
                      radius: 27,
                      backgroundColor: const Color(0xff292b35),
                      backgroundImage: (c['avatar_url'] is String && (c['avatar_url'] as String).isNotEmpty) ? NetworkImage(c['avatar_url']) : null,
                      child: c['avatar_url'] == null ? Icon(c['is_group'] == true ? Icons.groups_2_outlined : Icons.person_outline_rounded, color: Colors.white70) : null,
                    ),
                    title: Text((c['title'] ?? (c['is_group'] == true ? 'Grupo' : 'Conversación')).toString(),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54)),
                    trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white30),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _SocialChatScreen(
                      conversationId: c['id'].toString(),
                      title: (c['title'] ?? (c['is_group'] == true ? 'Grupo' : 'Chat')).toString(),
                    ))).then((_) => _loadAll()),
                  );
                },
                childCount: _chats.length,
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 36),
                child: OutlinedButton.icon(
                  onPressed: _friends.isEmpty ? null : _createGroupChat,
                  icon: const Icon(Icons.group_add_outlined),
                  label: const Text('Crear conversación grupal'),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _storyBubble({required String label, required VoidCallback onTap, bool isMine = false, bool isThought = false, bool isMap = false, String? imageUrl, String? expiresAt}) {
    final expiry = expiresAt == null ? null : DateTime.tryParse(expiresAt)?.toLocal();
    final remaining = expiry?.difference(DateTime.now());
    final ringColors = remaining != null && remaining.inHours < 2
        ? const [Color(0xffe58a72), Color(0xffe2b16d)]
        : remaining != null && remaining.inHours < 6
          ? const [Color(0xffd8b76e), Color(0xffd58b8b)]
          : isThought ? const [Color(0xff75b8ff), Color(0xff9d83ff), Color(0xffd6a3e7)]
          : const [Color(0xff6f86ff), Color(0xffd28bd5), Color(0xffffc18b)];
    return SizedBox(
      width: 82,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Column(children: [
          Container(
            width: 68, height: 68,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: isMine ? [Colors.white30, Colors.white12] : ringColors,
              ),
            ),
            child: Container(
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xff20222a)),
              child: imageUrl != null && imageUrl.isNotEmpty
                ? ClipOval(child: Image.network(imageUrl, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.person_outline_rounded, color: Colors.white70)))
                : Icon(isMine ? Icons.add_rounded : isMap ? Icons.map_outlined : isThought ? Icons.format_quote_rounded : Icons.person_outline_rounded, color: Colors.white70, size: 28),
            ),
          ),
          const SizedBox(height: 7),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ]),
      ),
    );
  }

  Future<void> _openLyraAssistant() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xff191b22),
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 28),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(Icons.auto_awesome, color: Color(0xffc9baff)), SizedBox(width: 10), Text('Lyra AI', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800))]),
            SizedBox(height: 12),
            Text('Lyra puede ayudarte a resumir una conversación cuando tú lo solicites. No leerá tus chats automáticamente.', style: TextStyle(color: Colors.white70, height: 1.4)),
            SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _aiCanReadMessages,
              activeColor: Color(0xffc9baff),
              title: Text('Permitir resúmenes de conversaciones', style: TextStyle(color: Colors.white, fontSize: 14)),
              subtitle: Text('Desactivado por defecto. Solo se enviará el chat que elijas resumir.', style: TextStyle(color: Colors.white54, fontSize: 12)),
              onChanged: _setAiMessageAccess,
            ),
            SizedBox(height: 8),
            Text('Lyra utiliza el enrutador de IA existente de Nali en Supabase. Las credenciales de Gemini, Grok u OpenRouter deben permanecer en el servidor.', style: TextStyle(color: Colors.white38, fontSize: 12)),
          ]),
        ),
      ),
    );
  }

  Future<void> _showAddFriendDialog() async {
    _search.clear();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xff20222a),
        title: const Text('Agregar amistad', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: _search,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Nombre de usuario exacto',
            prefixIcon: Icon(Icons.search_rounded),
          ),
          onSubmitted: (_) { Navigator.pop(ctx); _findAndRequest(); },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () { Navigator.pop(ctx); _findAndRequest(); }, child: const Text('Enviar solicitud')),
        ],
      ),
    );
  }

  Future<void> _showFriendRequests() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xff191b22),
      showDragHandle: true,
      builder: (ctx) => SafeArea(child: SizedBox(
        height: MediaQuery.of(ctx).size.height * .55,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('Solicitudes recibidas', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
          if (_requests.isEmpty) const Padding(padding: EdgeInsets.all(18), child: Text('No tienes solicitudes pendientes.', style: TextStyle(color: Colors.white54))),
          ..._requests.map((r) => _profileTile(r['profile'], trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(onPressed: () { Navigator.pop(ctx); _respond(r, true); }, icon: const Icon(Icons.check_circle, color: Colors.greenAccent)),
            IconButton(onPressed: () { Navigator.pop(ctx); _respond(r, false); }, icon: const Icon(Icons.close, color: Colors.white54)),
          ]))),
        ]),
      )),
    );
  }

  Future<void> _showFriendsForChat() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xff191b22),
      showDragHandle: true,
      builder: (ctx) => SafeArea(child: ListView(padding: const EdgeInsets.all(14), shrinkWrap: true, children: [
        const Text('Nuevo mensaje', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
        ..._friends.map((f) {
          final p = Map<String, dynamic>.from(f['profile']);
          return _profileTile(p, trailing: const Icon(Icons.chat_bubble_outline, color: Colors.white70),
            onTap: () { Navigator.pop(ctx); _openChat(f); });
        }),
      ])),
    );
  }

  Widget _friendsTab() => ListView(padding: const EdgeInsets.all(16), children: [
    Row(children: [
      Expanded(child: TextField(controller: _search, style: const TextStyle(color: Colors.white), decoration: InputDecoration(hintText: 'Buscar por nombre de usuario', hintStyle: const TextStyle(color: Colors.white38), prefixIcon: const Icon(Icons.search, color: Colors.white54), filled: true, fillColor: Colors.white10, border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none)))),
      const SizedBox(width: 8),
      IconButton.filled(onPressed: _busy ? null : _findAndRequest, icon: const Icon(Icons.person_add_alt_1)),
    ]),
    if (_requests.isNotEmpty) ...[
      const SizedBox(height: 22),
      const Text('Solicitudes recibidas', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
      for (final r in _requests) _profileTile(r['profile'], trailing: Row(mainAxisSize: MainAxisSize.min, children: [IconButton(onPressed: () => _respond(r, true), icon: const Icon(Icons.check_circle, color: Colors.greenAccent)), IconButton(onPressed: () => _respond(r, false), icon: const Icon(Icons.close, color: Colors.white54))])),
    ],
    const SizedBox(height: 22),
    Text('Amigos · ${_friends.length}', style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
    if (_friends.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Todavía no tienes amigos agregados.', style: TextStyle(color: Colors.white54))),
    for (final f in _friends) _profileTile(f['profile'], trailing: IconButton(onPressed: () => _openChat(f), icon: const Icon(Icons.chat_bubble_outline, color: Colors.white70))),
  ]);

  Widget _chatsTab() => ListView(padding: const EdgeInsets.all(16), children: [
    Align(alignment: Alignment.centerRight, child: FilledButton.icon(onPressed: _friends.isEmpty ? null : _createGroupChat, icon: const Icon(Icons.group_add_outlined), label: const Text('Nuevo grupo'))),
    if (_chats.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Tus conversaciones aparecerán aquí.', style: TextStyle(color: Colors.white54))),
    for (final c in _chats) ListTile(
      leading: CircleAvatar(backgroundColor: Colors.white12, child: Icon(c['is_group'] == true ? Icons.groups : Icons.person, color: Colors.white70)),
      title: Text((c['title'] ?? (c['is_group'] == true ? 'Grupo' : 'Conversación')).toString(), style: const TextStyle(color: Colors.white)),
      subtitle: Text((c['last_message']?['body'] ?? 'Sin mensajes').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54)),
      trailing: const Icon(Icons.chevron_right, color: Colors.white38),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _SocialChatScreen(conversationId: c['id'].toString(), title: (c['title'] ?? 'Chat').toString()))).then((_) => _loadAll()),
    ),
  ]);

  Future<void> _createGroupChat() async {
    if (_uid == null || _friends.isEmpty) return;
    final name = TextEditingController();
    final search = TextEditingController();
    final selected = <String>{};
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xff15151b),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (sheetContext) => StatefulBuilder(builder: (context, refresh) {
        final filtered = _friends.where((f) {
          final p = Map<String, dynamic>.from(f['profile']);
          final q = search.text.trim().toLowerCase();
          return q.isEmpty || '${p['username']} ${p['display_name']}'.toLowerCase().contains(q);
        }).toList();
        return SafeArea(child: Padding(
          padding: EdgeInsets.fromLTRB(18, 12, 18, MediaQuery.of(context).viewInsets.bottom + 18),
          child: SizedBox(height: MediaQuery.of(context).size.height * .78, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)))),
            const SizedBox(height: 18),
            const Text('Nuevo grupo', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700)),
            const SizedBox(height: 5),
            Text('${selected.length} integrantes seleccionados', style: const TextStyle(color: Colors.white54, fontSize: 12)),
            const SizedBox(height: 12),
            TextField(controller: name, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Nombre del grupo', hintText: 'Ej. Noches de música', prefixIcon: Icon(Icons.group_outlined))),
            const SizedBox(height: 10),
            TextField(controller: search, style: const TextStyle(color: Colors.white), onChanged: (_) => refresh(() {}), decoration: const InputDecoration(hintText: 'Buscar amigos', prefixIcon: Icon(Icons.search))),
            if (selected.isNotEmpty) SizedBox(height: 58, child: ListView(scrollDirection: Axis.horizontal, children: _friends.where((f) => selected.contains(f['profile']['id'].toString())).map((f) {
              final profile = Map<String, dynamic>.from(f['profile']);
              final avatar = (profile['avatar_url'] ?? '').toString();
              return Padding(padding: const EdgeInsets.only(right: 10, top: 8), child: InputChip(
                avatar: CircleAvatar(backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null, child: avatar.isEmpty ? const Icon(Icons.person, size: 15) : null),
                label: Text('@${profile['username'] ?? 'usuario'}'), onDeleted: () => refresh(() => selected.remove(profile['id'].toString())),
                backgroundColor: Colors.white12, labelStyle: const TextStyle(color: Colors.white), deleteIconColor: Colors.white70,
              ));
            }).toList())),
            const SizedBox(height: 6),
            Expanded(child: ListView.builder(itemCount: filtered.length, itemBuilder: (_, i) {
              final profile = Map<String, dynamic>.from(filtered[i]['profile']);
              final id = profile['id'].toString();
              final avatar = (profile['avatar_url'] ?? '').toString();
              final checked = selected.contains(id);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null, child: avatar.isEmpty ? const Icon(Icons.person_outline) : null),
                title: Text((profile['display_name'] ?? profile['username'] ?? 'Usuario').toString(), style: const TextStyle(color: Colors.white)),
                subtitle: Text('@${profile['username'] ?? 'usuario'}', style: const TextStyle(color: Colors.white54)),
                trailing: Checkbox(value: checked, onChanged: (v) => refresh(() { if (v == true) selected.add(id); else selected.remove(id); })),
                onTap: () => refresh(() { if (checked) selected.remove(id); else selected.add(id); }),
              );
            })),
            SizedBox(width: double.infinity, child: FilledButton(
              onPressed: selected.isEmpty ? null : () => Navigator.pop(sheetContext, {'title': name.text.trim(), 'members': selected.toList()}),
              child: Text('Crear grupo · ${selected.length}'),
            )),
          ])),
        ));
      }),
    );
    name.dispose(); search.dispose();
    if (result == null) return;
    try {
      final title = (result['title'] as String).trim().isEmpty ? 'Nuevo grupo' : (result['title'] as String).trim();
      final created = await _db.from('conversations').insert({'created_by': _uid, 'is_group': true, 'title': title}).select('id').single();
      final id = created['id'].toString();
      final memberIds = <String>{_uid!, ...((result['members'] as List).cast<String>())};
      await _db.from('conversation_members').insert(memberIds.map((userId) => {'conversation_id': id, 'user_id': userId}).toList());
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => _SocialChatScreen(conversationId: id, title: title)));
      await _loadAll();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo crear el grupo: $e'))); }
  }

  Widget _storiesTab() => ListView(padding: const EdgeInsets.all(16), children: [
    Row(children: [
      const Expanded(child: Text('Historias recientes', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700))),
      IconButton(
        tooltip: 'Crear historia',
        onPressed: _createStory,
        icon: const Icon(Icons.add_circle_outline, color: Colors.white),
      ),
    ]),
    const SizedBox(height: 8),
    if (_stories.isEmpty) const Text('No hay historias disponibles ahora.', style: TextStyle(color: Colors.white54)),
    for (final s in _stories) Card(
      color: Colors.white10,
      child: ListTile(
        leading: CircleAvatar(backgroundColor: Colors.white12, child: Icon(s['media_type'] == 'video' ? Icons.play_arrow : s['media_type'] == 'image' ? Icons.photo : Icons.text_fields, color: Colors.white70)),
        title: Text((s['caption'] ?? 'Historia').toString(), style: const TextStyle(color: Colors.white)),
        subtitle: Text('Audiencia: ${s['audience']} · ${s['media_type']}', style: const TextStyle(color: Colors.white54)),
        onTap: () => _showStory(s),
      ),
    ),
  ]);

  Widget _activityTab() => RefreshIndicator(
    onRefresh: _loadAll,
    child: ListView(padding: const EdgeInsets.all(18), children: [
      const Text('Tu actividad en Nali', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      const Text('Totales de tu cuenta según los registros sociales disponibles.', style: TextStyle(color: Colors.white54)),
      const SizedBox(height: 18),
      _activityMetric(Icons.chat_bubble_outline, 'Mensajes enviados', _activityStats['messages'] ?? 0),
      _activityMetric(Icons.auto_awesome_outlined, 'Historias publicadas', _activityStats['stories'] ?? 0),
      _activityMetric(Icons.favorite_border, 'Reacciones enviadas', _activityStats['reactions'] ?? 0),
      _activityMetric(Icons.people_alt_outlined, 'Amistades aceptadas', _activityStats['friends'] ?? 0),
      const SizedBox(height: 12),
      const Text('Desliza hacia abajo para actualizar las estadísticas.', style: TextStyle(color: Colors.white38, fontSize: 12)),
    ]),
  );

  Widget _activityMetric(IconData icon, String label, int value) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: Colors.white.withOpacity(.07), borderRadius: BorderRadius.circular(18), border: Border.all(color: Colors.white.withOpacity(.06))),
    child: Row(children: [
      Icon(icon, color: const Color(0xffe8a0c0)),
      const SizedBox(width: 14),
      Expanded(child: Text(label, style: const TextStyle(color: Colors.white70))),
      Text(value.toString(), style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
    ]),
  );

  Future<void> _uploadMedia(XFile file, String path) async {
    final bytes = await file.readAsBytes();
    final extension = path.split('.').last.toLowerCase();
    final contentType = switch (extension) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'mp4' => 'video/mp4',
      'mov' => 'video/quicktime',
      'm4v' => 'video/x-m4v',
      _ => 'image/jpeg',
    };
    await _db.storage.from('social-media').uploadBinary(
      path,
      bytes,
      fileOptions: FileOptions(contentType: contentType),
    );
  }

  Future<void> _createStory() async {
    if (_uid == null) return;
    final caption = TextEditingController();
    XFile? media;
    String mediaType = 'text';
    String audience = 'friends';
    final choice = await showModalBottomSheet<Map<String, dynamic>>(
      context: context, isScrollControlled: true, backgroundColor: const Color(0xff17171d),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (sheetContext) => StatefulBuilder(builder: (context, refresh) => SafeArea(child: Padding(
        padding: EdgeInsets.fromLTRB(18, 16, 18, MediaQuery.of(context).viewInsets.bottom + 18),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Crear historia', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white.withOpacity(.05), borderRadius: BorderRadius.circular(18)), child: Column(children: [
            if (media != null) Row(children: [const Icon(Icons.attach_file, color: Colors.white70), const SizedBox(width: 8), Expanded(child: Text(media!.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70))), IconButton(onPressed: () => refresh(() { media = null; mediaType = 'text'; }), icon: const Icon(Icons.close, color: Colors.white54))]),
            TextField(controller: caption, maxLength: 500, minLines: 3, maxLines: 6, style: const TextStyle(color: Colors.white), onChanged: (_) => refresh(() {}), decoration: const InputDecoration(border: InputBorder.none, hintText: 'Comparte una foto, un video o un pensamiento…', hintStyle: TextStyle(color: Colors.white38))),
            Row(children: [
              TextButton.icon(onPressed: () async { final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 90); if (f != null) refresh(() { media = f; mediaType = 'image'; }); }, icon: const Icon(Icons.image_outlined), label: const Text('Foto')),
              TextButton.icon(onPressed: () async { final f = await ImagePicker().pickVideo(source: ImageSource.gallery, maxDuration: const Duration(seconds: 60)); if (f != null) refresh(() { media = f; mediaType = 'video'; }); }, icon: const Icon(Icons.videocam_outlined), label: const Text('Video')),
            ]),
          ])),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(value: audience, dropdownColor: const Color(0xff25252d), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Quién puede verla', labelStyle: TextStyle(color: Colors.white60)), items: const [DropdownMenuItem(value: 'friends', child: Text('Solo amigos')), DropdownMenuItem(value: 'public', child: Text('Todos'))], onChanged: (v) => refresh(() => audience = v ?? 'friends')),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: caption.text.trim().isEmpty && media == null ? null : () => Navigator.pop(sheetContext, {'caption': caption.text.trim(), 'audience': audience, 'media': media, 'type': mediaType}), child: const Text('Publicar · 24 horas'))),
        ]),
      ))),
    );
    caption.dispose();
    if (choice == null || _uid == null) return;
    String path = '';
    final file = choice['media'] as XFile?;
    try {
      if (file != null) {
        final ext = file.name.contains('.') ? file.name.split('.').last.toLowerCase() : (choice['type'] == 'video' ? 'mp4' : 'jpg');
        path = 'story/$_uid/${DateTime.now().microsecondsSinceEpoch}.$ext';
        await _uploadMedia(file, path);
        // Preserve a private on-device copy after the 24-hour remote expiry.
        final docs = await getApplicationDocumentsDirectory();
        final archive = Directory('${docs.path}/Nali/Stories');
        await archive.create(recursive: true);
        await File(file.path).copy('${archive.path}/${DateTime.now().microsecondsSinceEpoch}.$ext');
      }
      final text = (choice['caption'] ?? '').toString();
      await _db.from('stories').insert({'user_id': _uid, 'media_url': path, 'media_type': choice['type'], 'caption': text, 'background': text, 'audience': choice['audience'], 'expires_at': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String()});
      await _loadAll();
    } catch (e) {
      if (path.isNotEmpty) { try { await _db.storage.from('social-media').remove([path]); } catch (_) {} }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo publicar la historia: $e')));
    }
  }

  Widget _profileTile(dynamic profile, {Widget? trailing, VoidCallback? onTap}) => ListTile(
    leading: CircleAvatar(backgroundColor: Colors.white12, backgroundImage: (profile['avatar_url'] is String && (profile['avatar_url'] as String).isNotEmpty) ? NetworkImage(profile['avatar_url']) : null, child: profile['avatar_url'] == null ? const Icon(Icons.person, color: Colors.white70) : null),
    title: Text((profile['display_name'] ?? profile['username'] ?? 'Usuario').toString(), style: const TextStyle(color: Colors.white)),
    subtitle: Text('@${profile['username'] ?? 'usuario'}', style: const TextStyle(color: Colors.white54)),
    trailing: trailing,
    onTap: onTap,
  );

  Future<void> _showStory(Map<String, dynamic> story) async {
    String? mediaUrl;
    final path = (story['media_url'] ?? '').toString();
    if (path.isNotEmpty && story['media_type'] != 'text') {
      try { mediaUrl = await _db.storage.from('social-media').createSignedUrl(path, 3600); }
      catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo abrir el contenido privado: $e'))); return; }
    }
    if (!mounted) return;
    showDialog(context: context, builder: (dialogContext) => Dialog(
      backgroundColor: const Color(0xff17171d),
      child: Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text((story['caption'] ?? 'Historia').toString(), style: const TextStyle(color: Colors.white, fontSize: 18)),
        const SizedBox(height: 12),
        if (story['media_type'] == 'text')
          Text((story['background'] ?? '').toString(), style: const TextStyle(color: Colors.white70))
        else if (mediaUrl != null && story['media_type'] == 'image')
          ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.network(mediaUrl!, fit: BoxFit.contain, height: 420, errorBuilder: (_, __, ___) => const Text('No se pudo cargar la foto', style: TextStyle(color: Colors.white70))))
        else if (mediaUrl != null)
          _SocialVideoPreview(url: mediaUrl!),
        const SizedBox(height: 14),
        Wrap(spacing: 8, children: ['❤️', '😂', '🔥', '👏'].map((emoji) => ActionChip(
          label: Text(emoji),
          onPressed: () async {
            try {
              await _db.from('story_reactions').insert({'story_id': story['id'], 'user_id': _uid, 'emoji': emoji});
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reacción enviada.')));
            } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo reaccionar: $e'))); }
            if (dialogContext.mounted) Navigator.pop(dialogContext);
          },
        )).toList()),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cerrar'))),
      ])),
    ));
  }
}

class _SocialChatScreen extends StatefulWidget {
  final String conversationId;
  final String title;
  const _SocialChatScreen({required this.conversationId, required this.title});
  @override
  State<_SocialChatScreen> createState() => _SocialChatScreenState();
}

class _SocialChatScreenState extends State<_SocialChatScreen> {
  final _db = Supabase.instance.client;
  final _text = TextEditingController();
  final _picker = ImagePicker();
  final _recorder = AudioRecorder();
  final _voicePlayer = AudioPlayer();
  final _messageScroll = ScrollController();
  final Stopwatch _recordStopwatch = Stopwatch();
  Timer? _recordTicker;
  Duration _recordElapsed = Duration.zero;
  List<Map<String, dynamic>> _messages = [];
  bool _sending = false;
  bool _recording = false;
  bool _isGroup = false;
  final List<File> _decryptedTempFiles = []; 
  String? _error;
  String? _recordPath;
  String _displayTitle = '';
  RealtimeChannel? _channel;

  @override
  void initState() {
    super.initState();
    _displayTitle = widget.title.replaceFirst(RegExp(r'^@'), '');
    _loadNickname();
    _load();
    _channel = _db.channel('nali-chat-${widget.conversationId}')
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'messages', callback: (payload) {
        final row = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
        if (row['conversation_id'] == widget.conversationId && mounted) _load();
      }).subscribe();
  }

  @override
  void dispose() {
    if (_channel != null) _db.removeChannel(_channel!);
    _text.dispose();
    _messageScroll.dispose();
    _recordTicker?.cancel();
    _recorder.dispose();
    _voicePlayer.dispose();
    for (final file in _decryptedTempFiles) { unawaited(file.delete().then<void>((_) {}).catchError((_) {})); }
    super.dispose();
  }

  String get _nicknameKey =>
      'nali_chat_nickname_${_db.auth.currentUser?.id ?? 'guest'}_${widget.conversationId}';

  Future<void> _loadNickname() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_nicknameKey);
    if (mounted && saved != null && saved.trim().isNotEmpty) {
      setState(() => _displayTitle = saved.trim());
    }
  }

  Future<void> _changeNickname() async {
    final controller = TextEditingController(text: _displayTitle);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xff20222a),
        title: const Text('Cambiar apodo', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(hintText: 'Escribe un apodo'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Guardar')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_nicknameKey, value.trim());
    if (mounted) setState(() => _displayTitle = value.trim());
  }

  Future<void> _load() async {
    try {
      await SocialE2eeService.instance.initializeConversation(widget.conversationId);
      final conversation = await _db.from('conversations').select('is_group').eq('id', widget.conversationId).single();
      _isGroup = conversation['is_group'] == true;
      final rows = await _db.from('messages').select('id,sender_id,body,created_at,message_type,media_url,attachment_url,reply_to_id,encryption_version,encryption_key_version,encrypted_payload,sender_device_id,encryption_signature').eq('conversation_id', widget.conversationId).isFilter('deleted_at', null).order('created_at');
      final mapped = <Map<String, dynamic>>[];
      for (final raw in rows) {
        var row = Map<String, dynamic>.from(raw);
        if (row['encryption_version'] != null) {
          try { row = await SocialE2eeService.instance.decryptPayload(widget.conversationId, row); }
          catch (_) { row['body'] = '🔒 No se pudo descifrar en este dispositivo'; row['is_encrypted'] = true; }
        }
        final type = row['message_type']?.toString();
        final path = (row['media_url'] ?? row['attachment_url'] ?? '').toString();
        if (row['encryption_version'] != null && path.isNotEmpty && !path.startsWith('http') && (type == 'image' || type == 'video' || type == 'voice' || type == 'file')) {
          try {
            final encryptedBytes = await _db.storage.from('social-media').download(path);
            final clearBytes = await SocialE2eeService.instance.decryptFile(widget.conversationId, ((row['file_epoch'] ?? row['encryption_key_version']) as num).toInt(), encryptedBytes);
            final temp = await getTemporaryDirectory();
            final extension = (row['file_ext'] ?? (type == 'video' ? 'mp4' : type == 'voice' ? 'm4a' : type == 'file' ? 'bin' : 'jpg')).toString();
            final localPath = '${temp.path}/nali_e2ee_${row['id']}.$extension';
            final localFile = File(localPath);
            await localFile.writeAsBytes(clearBytes, flush: true);
            _decryptedTempFiles.add(localFile);
            row['local_media_path'] = localPath;
            if (type == 'voice') row['resolved_media_url'] = localPath;
          } catch (_) { row['media_error'] = true; }
        } else if (path.isNotEmpty && !path.startsWith('http') && (type == 'image' || type == 'video' || type == 'voice' || type == 'file')) {
          try {
            final signed = await _db.storage.from('social-media').createSignedUrl(path, 3600);
            row['signed_media_url'] = signed;
            if (type == 'voice') row['resolved_media_url'] = signed;
          } catch (_) {}
        } else if (path.startsWith('http')) {
          row['signed_media_url'] = path;
          if (type == 'voice') row['resolved_media_url'] = path;
        }
        mapped.add(row);
      }
      mapped.sort((a, b) {
        final left = DateTime.tryParse(a['created_at']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
        final right = DateTime.tryParse(b['created_at']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
        return left.compareTo(right);
      });
      if (mounted) {
        setState(() { _messages = mapped; _error = null; });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_messageScroll.hasClients) {
            _messageScroll.animateTo(_messageScroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
          }
        });
      }
    } catch (e) { if (mounted) setState(() => _error = '$e'); }
  }

  Future<void> _summarizeConversationWithLyra() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    final prefs = await SharedPreferences.getInstance();
    final allowed = prefs.getBool('nali_social_ai_read_messages_$uid') ?? false;
    if (!allowed) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Activa primero el permiso de resúmenes en Lyra AI y Privacidad.')),
      );
      return;
    }
    final content = _messages
        .where((message) => message['sender_id'] != null)
        .toList()
        .reversed
        .take(40)
        .toList()
        .reversed
        .map((message) => '${message['sender_id'] == uid ? 'Yo' : 'Otra persona'}: ${(message['body'] ?? '').toString()}')
        .join('\n');
    if (content.trim().isEmpty) return;
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Lyra está preparando el resumen…')),
    );
    final summary = await AiService.instance.openRouterChat(
      'Resume de forma neutral esta conversación. Identifica temas, acuerdos y preguntas pendientes. No inventes información. No reproduzcas datos sensibles innecesarios.',
      content,
    );
    if (!mounted) return;
    if (summary == null || summary.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lyra no pudo generar el resumen. Comprueba la configuración del proveedor de IA.')),
      );
      return;
    }
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xff20222a),
        title: const Text('Resumen de Lyra', style: TextStyle(color: Colors.white)),
        content: SingleChildScrollView(child: Text(summary, style: const TextStyle(color: Colors.white70, height: 1.4))),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cerrar'))],
      ),
    );
  }

  Future<void> _syncEncryptionKeys() async {
    try {
      await SocialE2eeService.instance.rotateConversationKey(widget.conversationId);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Claves renovadas y distribuidas a los dispositivos registrados.')));
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudieron sincronizar las claves: $e'))); }
  }

  Future<void> _manageGroupMembers() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final conversation = await _db
          .from('conversations')
          .select('created_by,is_group')
          .eq('id', widget.conversationId)
          .single();
      if (conversation['is_group'] != true || conversation['created_by']?.toString() != uid) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Solo el administrador puede editar los integrantes del grupo.')),
        );
        return;
      }

      final membershipRows = await _db
          .from('conversation_members')
          .select('user_id')
          .eq('conversation_id', widget.conversationId);
      final current = membershipRows.map((row) => row['user_id'].toString()).toSet();
      final friendshipRows = await _db
          .from('friendships')
          .select('requester_id,addressee_id')
          .eq('status', 'accepted')
          .or('requester_id.eq.$uid,addressee_id.eq.$uid');
      final friendIds = <String>{};
      for (final friendship in friendshipRows) {
        friendIds.add((friendship['requester_id'] == uid
            ? friendship['addressee_id']
            : friendship['requester_id']).toString());
      }
      friendIds.addAll(current);
      friendIds.remove(uid);
      final profileRows = friendIds.isEmpty
          ? <dynamic>[]
          : await _db
              .from('profiles')
              .select('id,username,display_name,avatar_url')
              .inFilter('id', friendIds.toList());
      final available = profileRows
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      final selected = Set<String>.from(current)..remove(uid);
      final search = TextEditingController();

      final result = await showModalBottomSheet<Set<String>>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xff17171d),
        builder: (sheetContext) => StatefulBuilder(
          builder: (ctx, refresh) {
            final query = search.text.trim().toLowerCase();
            final filtered = available.where((profile) {
              final searchable = '${profile['username']} ${profile['display_name']}'.toLowerCase();
              return query.isEmpty || searchable.contains(query);
            }).toList();

            return SafeArea(
              child: SizedBox(
                height: MediaQuery.of(ctx).size.height * .75,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    18, 18, 18, MediaQuery.of(ctx).viewInsets.bottom + 16,
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Integrantes del grupo',
                        style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: search,
                        onChanged: (_) => refresh(() {}),
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          hintText: 'Buscar amigos',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ListView.builder(
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final profile = filtered[index];
                            final id = profile['id'].toString();
                            final isMember = current.contains(id);
                            final checked = selected.contains(id);
                            final avatar = (profile['avatar_url'] ?? '').toString();
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundImage: avatar.isEmpty ? null : NetworkImage(avatar),
                                child: avatar.isEmpty ? const Icon(Icons.person_outline) : null,
                              ),
                              title: Text(
                                (profile['display_name'] ?? profile['username'] ?? 'Usuario').toString(),
                                style: const TextStyle(color: Colors.white),
                              ),
                              subtitle: Text(
                                '@${profile['username'] ?? 'usuario'}${isMember ? ' · Integrante' : ''}',
                                style: const TextStyle(color: Colors.white54),
                              ),
                              trailing: Checkbox(
                                value: checked,
                                onChanged: (value) => refresh(() {
                                  if (value == true) {
                                    selected.add(id);
                                  } else {
                                    selected.remove(id);
                                  }
                                }),
                              ),
                              onTap: () => refresh(() {
                                if (checked) {
                                  selected.remove(id);
                                } else {
                                  selected.add(id);
                                }
                              }),
                            );
                          },
                        ),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () => Navigator.pop(sheetContext, selected),
                          child: Text('Guardar · ${selected.length + 1} integrantes'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
      search.dispose();
      if (result == null) return;

      final toAdd = result.difference(current);
      final toRemove = current.difference(result)..remove(uid);
      if (toAdd.isNotEmpty) {
        await _db.from('conversation_members').insert(
          toAdd.map((id) => {'conversation_id': widget.conversationId, 'user_id': id}).toList(),
        );
      }
      if (toRemove.isNotEmpty) {
        await _db
            .from('conversation_members')
            .delete()
            .eq('conversation_id', widget.conversationId)
            .inFilter('user_id', toRemove.toList());
      }
      await SocialE2eeService.instance.rotateConversationKey(widget.conversationId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Integrantes actualizados y clave del grupo renovada.')),
        );
      }
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo actualizar el grupo: $error')),
        );
      }
    }
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    final uid = _db.auth.currentUser?.id;
    if (body.isEmpty || uid == null || _sending) return;
    setState(() => _sending = true);
    try {
      final encrypted = await SocialE2eeService.instance.encryptPayload(widget.conversationId, {'body': body, 'message_type': 'text'});
      await _db.from('messages').insert({'conversation_id': widget.conversationId, 'sender_id': uid, 'body': '🔒 Mensaje cifrado', 'message_type': 'text', ...encrypted});
      _text.clear();
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar: $e'))); }
    finally { if (mounted) setState(() => _sending = false); }
  }

  Future<void> _sendMedia(bool video) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null || _sending) return;
    final file = video ? await _picker.pickVideo(source: ImageSource.gallery, maxDuration: const Duration(minutes: 3)) : await _picker.pickImage(source: ImageSource.gallery, imageQuality: 90);
    if (file == null) return;
    setState(() => _sending = true);
    try {
      if (await file.length() > 32 * 1024 * 1024) throw Exception('El archivo supera el límite cifrado de 32 MB.');
      final ext = file.name.contains('.') ? file.name.split('.').last : (video ? 'mp4' : 'jpg');
      final path = 'chat/${widget.conversationId}/$uid/${DateTime.now().microsecondsSinceEpoch}.nali';
      final epoch = await SocialE2eeService.instance.currentEpoch(widget.conversationId);
      final encryptedBytes = await SocialE2eeService.instance.encryptFile(widget.conversationId, await file.readAsBytes());
      await _db.storage.from('social-media').uploadBinary(path, encryptedBytes, fileOptions: const FileOptions(contentType: 'application/octet-stream'));
      final encrypted = await SocialE2eeService.instance.encryptPayload(widget.conversationId, {'body': video ? 'Video' : 'Foto', 'message_type': video ? 'video' : 'image', 'media_url': path, 'file_epoch': epoch, 'file_ext': ext});
      await _db.from('messages').insert({'conversation_id': widget.conversationId, 'sender_id': uid, 'body': '🔒 Archivo cifrado', 'message_type': 'encrypted', ...encrypted});
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar el archivo: $e'))); }
    finally { if (mounted) setState(() => _sending = false); }
  }

  Future<void> _sendGif(SocialGif gif) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null || _sending) return;
    setState(() => _sending = true);
    try {
      final encrypted = await SocialE2eeService.instance.encryptPayload(widget.conversationId, {'body': gif.title.isEmpty ? 'GIF' : gif.title, 'message_type': 'gif', 'media_url': gif.gifUrl});
      await _db.from('messages').insert({'conversation_id': widget.conversationId, 'sender_id': uid, 'body': '🔒 GIF cifrado', 'message_type': 'gif', ...encrypted});
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar el GIF: $e'))); }
    finally { if (mounted) setState(() => _sending = false); }
  }

  Future<void> _openGifPicker() async {
    final query = TextEditingController();
    List<SocialGif> results = [];
    bool loading = false;
    bool showingFavorites = false;
    String? error;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xff17171d),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, refresh) {
          Future<void> search() async {
            if (query.text.trim().isEmpty) return;
            showingFavorites = false;
            refresh(() { loading = true; error = null; });
            try {
              final found = await SocialGifService.instance.search(query.text);
              refresh(() => results = found);
            } catch (e) {
              refresh(() => error = e.toString().replaceFirst('Exception: ', ''));
            } finally {
              refresh(() => loading = false);
            }
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 16),
              child: SizedBox(
                height: MediaQuery.of(context).size.height * .66,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: query,
                            autofocus: true,
                            style: const TextStyle(color: Colors.white),
                            onSubmitted: (_) => search(),
                            decoration: const InputDecoration(
                              hintText: 'Buscar GIF en GIPHY',
                              hintStyle: TextStyle(color: Colors.white54),
                              prefixIcon: Icon(Icons.search, color: Colors.white54),
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: loading ? null : search,
                          icon: const Icon(Icons.arrow_forward, color: Colors.white),
                        ),
                        IconButton(
                          tooltip: 'GIF favoritos',
                          onPressed: () async {
                            refresh(() { loading = true; showingFavorites = true; error = null; });
                            try {
                              final saved = await SocialGifService.instance.favorites();
                              refresh(() => results = saved);
                            } catch (e) {
                              refresh(() => error = e.toString());
                            } finally {
                              refresh(() => loading = false);
                            }
                          },
                          icon: Icon(showingFavorites ? Icons.favorite : Icons.favorite_border, color: const Color(0xffff8eae)),
                        ),
                      ],
                    ),
                    if (loading) const LinearProgressIndicator(minHeight: 2),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(error!, style: const TextStyle(color: Colors.orangeAccent)),
                      ),
                    Expanded(
                      child: results.isEmpty
                          ? Center(
                              child: Text(showingFavorites ? 'Todavía no guardaste GIFs favoritos.' : 'Busca una reacción o expresión.', style: const TextStyle(color: Colors.white54)),
                            )
                          : GridView.builder(
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                crossAxisSpacing: 8,
                                mainAxisSpacing: 8,
                                childAspectRatio: 1.25,
                              ),
                              itemCount: results.length,
                              itemBuilder: (_, i) {
                                final gif = results[i];
                                return Stack(children: [
                                  Positioned.fill(
                                    child: InkWell(
                                      onTap: () {
                                        Navigator.pop(sheetContext);
                                        _sendGif(gif);
                                      },
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: Image.network(
                                          gif.previewUrl,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => const ColoredBox(
                                            color: Colors.white10,
                                            child: Icon(Icons.broken_image, color: Colors.white54),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    right: 5, top: 5,
                                    child: Material(
                                      color: Colors.black54,
                                      shape: const CircleBorder(),
                                      child: IconButton(
                                        visualDensity: VisualDensity.compact,
                                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                        onPressed: () async {
                                          await SocialGifService.instance.toggleFavorite(gif);
                                          if (showingFavorites) {
                                            final saved = await SocialGifService.instance.favorites();
                                            refresh(() => results = saved);
                                          }
                                        },
                                        icon: const Icon(Icons.favorite_border, color: Colors.white, size: 17),
                                      ),
                                    ),
                                  ),
                                ]);
                              },
                            ),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text('Powered by GIPHY', style: TextStyle(color: Colors.white38, fontSize: 11)),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    query.dispose();
  }

  Future<void> _showAttachmentMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xff1b1d24),
      showDragHandle: true,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.insert_drive_file_outlined, color: Colors.white70), title: const Text('Adjuntar archivo', style: TextStyle(color: Colors.white)), onTap: () => Navigator.pop(ctx, 'file')),
        ListTile(leading: const Icon(Icons.photo_outlined, color: Colors.white70), title: const Text('Adjuntar imagen', style: TextStyle(color: Colors.white)), onTap: () => Navigator.pop(ctx, 'image')),
        ListTile(leading: const Icon(Icons.videocam_outlined, color: Colors.white70), title: const Text('Adjuntar video', style: TextStyle(color: Colors.white)), onTap: () => Navigator.pop(ctx, 'video')),
        ListTile(leading: const Icon(Icons.gif_box_outlined, color: Colors.white70), title: const Text('Buscar GIF', style: TextStyle(color: Colors.white)), onTap: () => Navigator.pop(ctx, 'gif')),
      ])),
    );
    if (!mounted || choice == null) return;
    if (choice == 'image') return _sendMedia(false);
    if (choice == 'video') return _sendMedia(true);
    if (choice == 'gif') return _openGifPicker();
    if (choice == 'file') {
      final result = await FilePicker.platform.pickFiles(withData: true);
      if (result == null || result.files.single.bytes == null) return;
      final picked = result.files.single;
      if (picked.size > 32 * 1024 * 1024) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('El archivo supera el límite cifrado de 32 MB.')),
        );
        return;
      }
      final uid = _db.auth.currentUser?.id;
      if (uid == null) return;
      setState(() => _sending = true);
      try {
        final ext = picked.extension ?? 'bin';
        final path = 'chat/${widget.conversationId}/$uid/${DateTime.now().microsecondsSinceEpoch}.$ext.nali';
        final epoch = await SocialE2eeService.instance.currentEpoch(widget.conversationId);
        final encryptedBytes = await SocialE2eeService.instance.encryptFile(widget.conversationId, picked.bytes!);
        await _db.storage.from('social-media').uploadBinary(path, encryptedBytes,
          fileOptions: const FileOptions(contentType: 'application/octet-stream'));
        final payload = await SocialE2eeService.instance.encryptPayload(widget.conversationId, {
          'body': picked.name, 'message_type': 'file', 'media_url': path,
          'file_epoch': epoch, 'file_ext': ext, 'file_name': picked.name,
        });
        await _db.from('messages').insert({
          'conversation_id': widget.conversationId, 'sender_id': uid,
          'body': '🔒 Archivo cifrado', 'message_type': 'encrypted', ...payload,
        });
        await _load();
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo adjuntar el archivo: $e')),
        );
      } finally {
        if (mounted) setState(() => _sending = false);
      }
    }
  }

  Future<void> _toggleVoiceRecording() async {
    if (_sending) return;
    if (!_recording) {
      try {
        if (!await _recorder.hasPermission()) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nali necesita permiso de micrófono para grabar una nota de voz.')));
          return;
        }
        final directory = await getTemporaryDirectory();
        _recordPath = '${directory.path}/nali_voice_${DateTime.now().microsecondsSinceEpoch}.m4a';
        await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 96000, sampleRate: 44100), path: _recordPath!);
        _recordStopwatch
          ..reset()
          ..start();
        _recordTicker?.cancel();
        _recordTicker = Timer.periodic(const Duration(milliseconds: 250), (timer) {
          if (!mounted || !_recording) { timer.cancel(); return; }
          setState(() => _recordElapsed = _recordStopwatch.elapsed);
          if (_recordStopwatch.elapsed >= const Duration(seconds: 110)) {
            timer.cancel();
            _toggleVoiceRecording();
          }
        });
        if (mounted) setState(() { _recording = true; _recordElapsed = Duration.zero; });
      } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo iniciar la grabación: $e'))); }
      return;
    }
    _recordTicker?.cancel();
    _recordStopwatch.stop();
    setState(() { _recording = false; _sending = true; });
    try {
      final path = await _recorder.stop();
      final uid = _db.auth.currentUser?.id;
      if (path == null || uid == null) return;
      final file = File(path);
      if (!await file.exists() || await file.length() < 512) throw Exception('La grabación está vacía.');
      if (await file.length() > 12 * 1024 * 1024) throw Exception('La nota de voz supera el límite de 12 MB.');
      final objectPath = 'chat/${widget.conversationId}/$uid/voice_${DateTime.now().microsecondsSinceEpoch}.nali';
      final epoch = await SocialE2eeService.instance.currentEpoch(widget.conversationId);
      final encryptedBytes = await SocialE2eeService.instance.encryptFile(widget.conversationId, await file.readAsBytes());
      await _db.storage.from('social-media').uploadBinary(objectPath, encryptedBytes, fileOptions: const FileOptions(contentType: 'application/octet-stream', upsert: false));
      final encrypted = await SocialE2eeService.instance.encryptPayload(widget.conversationId, {'body': 'Nota de voz', 'message_type': 'voice', 'media_url': objectPath, 'file_epoch': epoch, 'file_ext': 'm4a'});
      await _db.from('messages').insert({'conversation_id': widget.conversationId, 'sender_id': uid, 'body': '🔒 Nota de voz cifrada', 'message_type': 'encrypted', ...encrypted});
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar la nota de voz: $e'))); }
    finally { if (mounted) setState(() => _sending = false); }
  }

  Future<void> _openVideoViewer(String url) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: EdgeInsets.zero,
        child: SafeArea(
          child: Stack(children: [
            Center(child: _SocialVideoPreview(url: url, expanded: true)),
            Positioned(
              top: 4, right: 4,
              child: IconButton(
                onPressed: () => Navigator.pop(dialogContext),
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _openImageViewer(Map<String, dynamic> message, String media) async {
    final localPath = message['local_media_path']?.toString();
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.zero,
        child: Stack(children: [
          Positioned.fill(
            child: InteractiveViewer(
              minScale: 0.7,
              maxScale: 4,
              child: Center(
                child: localPath != null
                  ? Image.file(File(localPath), fit: BoxFit.contain)
                  : Image.network(media, fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Text('No se pudo cargar la imagen', style: TextStyle(color: Colors.white))),
              ),
            ),
          ),
          Positioned(
            top: 12, right: 12,
            child: SafeArea(child: IconButton(
              onPressed: () => Navigator.pop(dialogContext),
              icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
            )),
          ),
        ]),
      ),
    );
  }

  String _formatAudioTime(Duration value) {
    final minutes = value.inMinutes.toString().padLeft(2, '0');
    final seconds = (value.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Widget _messageContent(Map<String, dynamic> message) {
    final type = message['message_type']?.toString() ?? 'text';
    final media = (message['signed_media_url'] ?? message['media_url'] ?? '').toString();

    if (type == 'gif' && media.isNotEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              media,
              width: 220,
              height: 180,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox(
                width: 220,
                height: 100,
                child: Center(child: Text('GIF no disponible', style: TextStyle(color: Colors.white70))),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text((message['body'] ?? 'GIF').toString(), style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ],
      );
    }


    if (type == 'voice') {
      final url = message['resolved_media_url']?.toString();
      return SizedBox(
        width: 238,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              onPressed: url == null ? null : () => url.startsWith('/') ? _voicePlayer.play(DeviceFileSource(url)) : _voicePlayer.play(UrlSource(url)),
              icon: const Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 30),
            ),
            const SizedBox(width: 7),
            const Expanded(child: Text('Nota de voz', style: TextStyle(color: Colors.white))),
          ]),
          StreamBuilder<Duration>(
            stream: _voicePlayer.onDurationChanged,
            initialData: Duration.zero,
            builder: (context, durationSnapshot) {
              final duration = durationSnapshot.data ?? Duration.zero;
              return StreamBuilder<Duration>(
                stream: _voicePlayer.onPositionChanged,
                initialData: Duration.zero,
                builder: (context, positionSnapshot) {
                  final position = positionSnapshot.data ?? Duration.zero;
                  final max = duration.inMilliseconds.toDouble().clamp(1.0, double.infinity).toDouble();
                  return Column(children: [
                    Slider(
                      value: position.inMilliseconds.toDouble().clamp(0.0, max).toDouble(),
                      max: max,
                      onChanged: duration == Duration.zero ? null : (value) => _voicePlayer.seek(Duration(milliseconds: value.round())),
                      activeColor: Colors.white,
                      inactiveColor: Colors.white24,
                    ),
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      Text(_formatAudioTime(position), style: const TextStyle(color: Colors.white54, fontSize: 10)),
                      Text(_formatAudioTime(duration), style: const TextStyle(color: Colors.white54, fontSize: 10)),
                    ]),
                  ]);
                },
              );
            },
          ),
        ]),
      );
    }

    if (type == 'image' && (message['local_media_path'] != null || media.isNotEmpty)) {
      return GestureDetector(
        onTap: () => _openImageViewer(message, media),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: message['local_media_path'] != null
            ? Image.file(File(message['local_media_path'].toString()), width: 240, fit: BoxFit.cover)
            : Image.network(
            media,
            width: 240,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const Text('No se pudo cargar la imagen', style: TextStyle(color: Colors.white70)),
          ),
        ),
      );
    }

    if (type == 'video' && (message['local_media_path'] != null || media.isNotEmpty)) {
      final videoUrl = message['local_media_path']?.toString() ?? media;
      return GestureDetector(
        onTap: () => _openVideoViewer(videoUrl),
        child: _SocialVideoPreview(url: videoUrl),
      );
    }

    if (type == 'file') {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.insert_drive_file_outlined, color: Colors.white70),
        const SizedBox(width: 9),
        Flexible(child: Text((message['file_name'] ?? message['body'] ?? 'Archivo').toString(),
          maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white))),
      ]);
    }

    return Text((message['body'] ?? '').toString(), style: const TextStyle(color: Colors.white));
  }

  @override
  Widget build(BuildContext context) {
    final uid = _db.auth.currentUser?.id;
    return Scaffold(
      backgroundColor: const Color(0xff0b0b0e),
      appBar: AppBar(
        backgroundColor: const Color(0xff101116),
        foregroundColor: Colors.white,
        elevation: 0,
        titleSpacing: 0,
        title: Row(children: [
          CircleAvatar(radius: 17, backgroundColor: Colors.white12, child: Icon(_isGroup ? Icons.groups_2_outlined : Icons.person_outline, color: Colors.white70, size: 19)),
          const SizedBox(width: 10),
          Expanded(child: Text(_displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
        ]),
        actions: [
          if (_isGroup) IconButton(onPressed: _manageGroupMembers, tooltip: 'Integrantes', icon: const Icon(Icons.group_outlined)),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz_rounded),
            color: const Color(0xff242630),
            onSelected: (value) {
              if (value == 'keys') _syncEncryptionKeys();
              if (value == 'refresh') _load();
              if (value == 'summary') _summarizeConversationWithLyra();
              if (value == 'nickname') _changeNickname();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'nickname', child: Text('Cambiar apodo')),
              PopupMenuItem(value: 'summary', child: Text('Resumir con Lyra AI')),
              PopupMenuItem(value: 'keys', child: Text('Sincronizar cifrado')),
              PopupMenuItem(value: 'refresh', child: Text('Actualizar conversación')),
            ],
          ),
        ],
      ),
      body: Column(children: [
        if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!, style: const TextStyle(color: Colors.redAccent))),
        Expanded(
          child: ListView.builder(
            controller: _messageScroll,
            reverse: false,
            padding: const EdgeInsets.all(12),
            itemCount: _messages.length,
            itemBuilder: (_, i) {
              final m = _messages[i];
              final mine = m['sender_id'] == uid;
              return Align(
                alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.all(10),
                  constraints: const BoxConstraints(maxWidth: 300),
                  decoration: BoxDecoration(
                    color: mine ? const Color(0xff704f68) : Colors.white12,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    if (m['encryption_version'] == null) const Text('Mensaje antiguo · sin cifrado E2EE', style: TextStyle(color: Colors.orangeAccent, fontSize: 9)),
                    _messageContent(m),
                  ]),
                ),
              );
            },
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 8, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_recording)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                  child: Row(children: [
                    const Icon(Icons.graphic_eq_rounded, color: Colors.redAccent),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Grabando audio · ${_recordElapsed.inMinutes.toString().padLeft(2, '0')}:${(_recordElapsed.inSeconds % 60).toString().padLeft(2, '0')} / 01:50',
                      style: const TextStyle(color: Colors.white70, fontSize: 12))),
                    const Text('●', style: TextStyle(color: Colors.redAccent)),
                  ]),
                ),
              Row(children: [
              IconButton(
                onPressed: _sending || _recording ? null : _showAttachmentMenu,
                tooltip: 'Adjuntar',
                icon: const Icon(Icons.add_circle_outline_rounded, color: Colors.white70, size: 27),
              ),
              IconButton(
                onPressed: _sending ? null : _toggleVoiceRecording,
                tooltip: _recording ? 'Detener y enviar' : 'Grabar nota de voz',
                icon: Icon(_recording ? Icons.stop_circle : Icons.mic_none_rounded, color: _recording ? Colors.redAccent : Colors.white70),
              ),
              Expanded(
                child: TextField(
                  controller: _text,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: _recording ? 'Grabando nota de voz…' : 'Escribe un mensaje…',
                    hintStyle: const TextStyle(color: Colors.white38),
                    filled: true,
                    fillColor: Colors.white10,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(onPressed: _sending || _recording ? null : _send, icon: const Icon(Icons.send_rounded)),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _SocialVideoPreview extends StatefulWidget {
  final String url;
  final bool expanded;
  const _SocialVideoPreview({required this.url, this.expanded = false});
  @override
  State<_SocialVideoPreview> createState() => _SocialVideoPreviewState();
}

class _SocialVideoPreviewState extends State<_SocialVideoPreview> {
  VideoPlayerController? _controller;
  String? _error;
  @override
  void initState() { super.initState(); _init(); }
  Future<void> _init() async {
    final controller = widget.url.startsWith('/')
        ? VideoPlayerController.file(File(widget.url))
        : VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _controller = controller;
    try { await controller.initialize(); if (mounted) setState(() {}); }
    catch (e) { if (mounted) setState(() => _error = '$e'); }
  }
  @override
  void dispose() { _controller?.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_error != null) return const Text('No se pudo reproducir el video.', style: TextStyle(color: Colors.white70));
    if (controller == null || !controller.value.isInitialized) return const SizedBox(width: 240, height: 150, child: Center(child: CircularProgressIndicator()));
    return SizedBox(width: widget.expanded ? double.infinity : 240, child: Column(mainAxisSize: MainAxisSize.min, children: [
      AspectRatio(aspectRatio: controller.value.aspectRatio, child: VideoPlayer(controller)),
      IconButton(
        onPressed: () { setState(() { controller.value.isPlaying ? controller.pause() : controller.play(); }); },
        icon: Icon(controller.value.isPlaying ? Icons.pause_circle : Icons.play_circle, color: Colors.white, size: 36),
      ),
    ]));
  }
}
