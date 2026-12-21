import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';
import 'package:image/image.dart' as img;

import '../services/social_gif_service.dart';
import '../services/ai_service.dart';
import '../services/social_e2ee_service.dart';
import '../services/private_call_service.dart';
import '../services/call_tone_service.dart';
import 'private_call_screen.dart';
import '../services/social_download_service.dart';
import '../services/social_gif_community_service.dart';
import '../widgets/social_story_editor.dart';
import 'private_friends_map_screen.dart';
import 'social_friend_profile_screen.dart';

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
  RealtimeChannel? _incomingCallsChannel;
  String? get _uid => _db.auth.currentUser?.id;
  late Future<Map<String, dynamic>?> _currentProfileFuture;

  @override
  void initState() {
    super.initState();
    _currentProfileFuture = _uid == null
        ? Future.value(null)
        : _db.from('profiles').select('username,display_name,avatar_url').eq('id', _uid!).maybeSingle();
    _loadAiPrivacyPreference();
    _loadAll();
    _subscribeSocial();
    _subscribeIncomingPrivateCalls();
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

  void _subscribeIncomingPrivateCalls() {
    final uid = _uid;
    if (uid == null) return;
    _incomingCallsChannel = _db.channel('nali-global-incoming-calls-$uid')
      .onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public', table: 'private_calls',
        filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'callee_id', value: uid),
        callback: (payload) {
          final row = payload.newRecord;
          if (row['status'] == 'ringing' && mounted) unawaited(_handleIncomingPrivateCall(row));
        },
      ).subscribe();
  }

  Future<void> _handleIncomingPrivateCall(Map<String, dynamic> call) async {
    if (!mounted || PrivateCallService.instance.callId != null) return;
    final callerId = call['caller_id']?.toString();
    if (callerId == null) return;
    Map<String, dynamic>? profile;
    try { profile = await _db.from('profiles').select('username,display_name,avatar_url').eq('id', callerId).maybeSingle(); } catch (_) {}
    if (!mounted) return;
    final name = (profile?['display_name'] ?? profile?['username'] ?? 'Usuario').toString();
    final accepted = await showDialog<bool>(context: context, barrierDismissible: false, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xff20222a),
      title: Text(call['media_type'] == 'video' ? 'Videollamada entrante' : 'Llamada entrante', style: const TextStyle(color: Colors.white)),
      content: Text('$name está llamando.', style: const TextStyle(color: Colors.white70)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Rechazar', style: TextStyle(color: Colors.redAccent))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Aceptar')),
      ],
    ));
    if (!mounted) return;
    if (accepted == true) {
      try {
        await PrivateCallService.instance.answerIncoming(callId: call['id'].toString());
        if (!mounted) return;
        await Navigator.push(context, MaterialPageRoute(builder: (_) => PrivateCallScreen(
          peerName: name, peerAvatar: profile?['avatar_url']?.toString(), video: call['media_type'] == 'video',
        )));
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo responder: $e')));
      }
    } else {
      try { await _db.from('private_calls').update({'status': 'rejected', 'ended_at': DateTime.now().toUtc().toIso8601String()}).eq('id', call['id'].toString()); } catch (_) {}
    }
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
    if (_incomingCallsChannel != null) _db.removeChannel(_incomingCallsChannel!);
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
          if (conv['is_group'] != true) {
            final members = await _db.from('conversation_members').select('user_id').eq('conversation_id', conv['id']).neq('user_id', uid).limit(1);
            if (members.isNotEmpty) {
              try {
                final alias = await _db.from('nali_chat_nicknames').select('nickname').eq('owner_id', uid).eq('peer_id', members.first['user_id']).maybeSingle();
                final nickname = alias?['nickname']?.toString();
                if (nickname != null && nickname.trim().isNotEmpty) title = nickname.trim();
              } catch (_) { /* Keep the real name if nickname storage is unavailable. */ }
            }
          }
          final nicknameFallback = localPrefs.getString('nali_chat_nickname_${uid}_${conv['id']}');
          if (title.isNotEmpty == false && nicknameFallback != null && nicknameFallback.trim().isNotEmpty) title = nicknameFallback.trim();
          chatRows.add({...Map<String, dynamic>.from(conv), 'title': title.isEmpty ? (conv['is_group'] == true ? 'Grupo' : 'Chat') : title,
            'avatar_url': avatarUrl, 'last_message': last.isEmpty ? null : last.first});
        }
        chatRows.sort((a, b) {
          final left = DateTime.tryParse(a['last_message']?['created_at']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
          final right = DateTime.tryParse(b['last_message']?['created_at']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
          return right.compareTo(left);
        });
      }
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final stories = await _db.from('stories').select('id,user_id,media_url,media_type,caption,background,expires_at,created_at,audience').gt('expires_at', nowIso).order('created_at', ascending: false).limit(80);
      final thoughts = await _db.from('social_thoughts').select('id,user_id,text,song_title,song_artist,song_cover_url,song_provider,song_track_id,lyrics_lrc,song_position_ms,editor_data,expires_at,created_at').gt('expires_at', nowIso).order('created_at', ascending: false).limit(80);
      final thoughtRows = thoughts.map((raw) {
        final row = Map<String, dynamic>.from(raw);
        final editor = row['editor_data'] is Map ? Map<String, dynamic>.from(row['editor_data'] as Map) : <String, dynamic>{};
        editor['thought_background'] = editor['thought_background'] ?? editor['background_color'];
        editor['song'] = row['song_title'];
        editor['artist'] = row['song_artist'];
        editor['cover'] = row['song_cover_url'];
        editor['provider'] = row['song_provider'];
        editor['track_id'] = row['song_track_id'];
        editor['lyrics_lrc'] = row['lyrics_lrc'];
        editor['song_position_ms'] = row['song_position_ms'];
        return <String, dynamic>{
          'id': row['id'], 'user_id': row['user_id'], 'media_url': '', 'media_type': 'text',
          'content_kind': 'thought', 'caption': row['text'], 'background': jsonEncode(editor),
          'expires_at': row['expires_at'], 'created_at': row['created_at'], 'audience': 'friends',
        };
      }).toList();
      final socialItems = <Map<String, dynamic>>[
        ...stories.map((row) => Map<String, dynamic>.from(row)..['content_kind'] = 'story'),
        ...thoughtRows,
      ]..sort((a, b) {
        final left = DateTime.tryParse(a['created_at']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
        final right = DateTime.tryParse(b['created_at']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
        return right.compareTo(left);
      });
      final storyUserIds = socialItems.map((row) => row['user_id'].toString()).toSet().toList();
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
          _db.from('social_thoughts').select('id').eq('user_id', uid),
          _db.from('story_reactions').select('id').eq('user_id', uid),
          _db.from('social_thought_reactions').select('id').eq('user_id', uid),
          _db.from('friendships').select('id').eq('status', 'accepted').or('requester_id.eq.$uid,addressee_id.eq.$uid'),
        ]);
      } catch (_) {
        activity = [<dynamic>[], <dynamic>[], <dynamic>[], <dynamic>[], <dynamic>[], <dynamic>[]];
      }
      if (!mounted) return;
      setState(() {
        _friends = accepted.map((e) => {...e, 'profile': e['profile']}).toList();
        _requests = incoming.map((e) => {...e, 'profile': e['profile']}).toList();
        _stories = socialItems;
        _storyProfiles = storyProfiles;
        _chats = chatRows;
        _activityStats = {'messages': activity[0].length, 'stories': activity[1].length + activity[2].length, 'reactions': activity[3].length + activity[4].length, 'friends': activity[5].length};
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

  Future<void> _openFriendProfile(Map<String, dynamic> friend) async {
    final profile = Map<String, dynamic>.from(friend['profile'] as Map);
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => SocialFriendProfileScreen(profile: profile),
    ));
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
    backgroundColor: const Color(0xff101417),
    body: SafeArea(
      child: RefreshIndicator(
        onRefresh: _loadAll,
        color: const Color(0xffc9c5ff),
        backgroundColor: const Color(0xff101417),
        child: CustomScrollView(
          key: const PageStorageKey<String>('nali_social_hub_main_scroll'),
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
                  onSubmitted: (_) => _lyraFromSearch(),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Busca o pregunta a Lyra AI',
                    hintStyle: const TextStyle(color: Colors.white54),
                    prefixIcon: const Icon(Icons.search_rounded, color: Colors.white70),
                    suffixIcon: IconButton(onPressed: _lyraFromSearch, tooltip: 'Lyra AI',
                      icon: const Icon(Icons.auto_awesome_rounded, color: Color(0xffc9baff))),
                    filled: true,
                    fillColor: const Color(0xff1b1d24),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide.none),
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
                        onTap: () { _inboxSearch.clear(); setState(() => _inboxQuery = ''); _openFriendProfile(friend); });
                    }),
                  ]),
                ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 112,
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  scrollDirection: Axis.horizontal,
                  children: [
                    FutureBuilder<Map<String, dynamic>?>(
                      future: _currentProfileFuture,
                      builder: (context, snapshot) {
                        final own = _stories.where((e) => e['user_id'] == _uid).toList();
                        return _storyBubble(
                          label: 'Tu nota',
                          isMine: true,
                          imageUrl: snapshot.data?['avatar_url']?.toString(),
                          expiresAt: own.isEmpty ? null : own.first['expires_at']?.toString(),
                          onTap: own.isEmpty ? _createStory : () => _showStory(own.first),
                        );
                      },
                    ),
                    ..._stories.where((story) => story['user_id'] != _uid).map((story) {
                      final profile = _storyProfiles[story['user_id']?.toString()] ?? const <String, dynamic>{};
                      final label = (profile['username'] ?? profile['display_name'] ?? 'Historia').toString();
                      return _storyBubble(
                        label: label,
                        imageUrl: profile['avatar_url']?.toString(),
                        onTap: () => _showStory(story),
                        isThought: story['content_kind'] == 'thought',
                        expiresAt: story['expires_at']?.toString(),
                      );
                    }),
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
        ? const [Color(0xffef4444), Color(0xffff7043)]
        : remaining != null && remaining.inHours < 6
          ? const [Color(0xffffb52e), Color(0xffff783b)]
          : isThought ? const [Color(0xff75b8ff), Color(0xff9d83ff), Color(0xffd6a3e7)]
          : const [Color(0xff8b35d9), Color(0xffe83d83), Color(0xffffa33b), Color(0xffffcf56)];
    return SizedBox(
      width: 82,
      child: InkWell(
        onTap: onTap,
        onLongPress: isMine ? _createStory : null,
        borderRadius: BorderRadius.circular(18),
        child: Column(children: [
          Container(
            width: 68, height: 68,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: isMine && remaining == null ? [Colors.white30, Colors.white12] : ringColors,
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

  Future<void> _lyraFromSearch() async {
    final query = _inboxSearch.text.trim().toLowerCase();
    if (query.isEmpty) { await _openLyraAssistant(); return; }
    if (!RegExp(r'resum|summary|summariz').hasMatch(query)) return;
    final matches = _chats.where((c) {
      final title = (c['title'] ?? '').toString().trim().toLowerCase();
      return title.isNotEmpty && query.contains(title);
    }).toList();
    if (matches.length != 1) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Indica el nombre o apodo exacto de una sola conversación.')));
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    if (!(prefs.getBool(_aiPrivacyKey) ?? false)) { await _openLyraAssistant(); return; }
    final chat = matches.single;
    FocusScope.of(context).unfocus();
    await Navigator.push(context, MaterialPageRoute(builder: (_) => _SocialChatScreen(
      conversationId: chat['id'].toString(), title: chat['title'].toString(), summarizeOnOpen: true)));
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
    for (final f in _friends) _profileTile(f['profile'], trailing: IconButton(onPressed: () => _openChat(f), icon: const Icon(Icons.chat_bubble_outline, color: Colors.white70)), onTap: () => _openFriendProfile(f)),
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
    final draft = await showSocialStoryEditor(context);
    if (draft == null || _uid == null) return;
    String path = '';
    try {
      if (draft.media != null) {
        final file = draft.media!;
        final ext = file.name.contains('.') ? file.name.split('.').last.toLowerCase() : (draft.mediaType == 'video' ? 'mp4' : 'jpg');
        path = 'story/$_uid/${DateTime.now().microsecondsSinceEpoch}.$ext';
        await _uploadMedia(file, path);
      }
      if (draft.kind == 'thought') {
        final meta = Map<String, dynamic>.from(jsonDecode(draft.background) as Map);
        await _db.from('social_thoughts').insert({
          'user_id': _uid, 'text': draft.caption,
          'song_title': meta['song'], 'song_artist': meta['artist'],
          'song_cover_url': meta['cover'], 'song_provider': meta['provider'], 'song_track_id': meta['track_id'],
          'lyrics_lrc': meta['lyrics_lrc'], 'song_position_ms': meta['song_position_ms'] ?? 0,
          'editor_data': meta,
          'expires_at': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
        });
      } else {
        await _db.from('stories').insert({
          'user_id': _uid, 'media_url': path, 'media_type': draft.mediaType,
          'caption': draft.caption, 'background': draft.background,
          'audience': draft.audience,
          'expires_at': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
        });
      }
      await _loadAll();
    } catch (e) {
      if (path.isNotEmpty) { try { await _db.storage.from('social-media').remove([path]); } catch (_) {} }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo publicar: $e')));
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
        if (story['content_kind'] == 'thought')
          _SocialThoughtViewer(story: story)
        else ...[
          Text((story['caption'] ?? 'Historia').toString(), style: const TextStyle(color: Colors.white, fontSize: 18)),
          const SizedBox(height: 12),
          if (story['media_type'] == 'text')
            Text((story['caption'] ?? '').toString(), style: const TextStyle(color: Colors.white70, fontSize: 17))
          else if (mediaUrl != null && story['media_type'] == 'image')
            ClipRRect(borderRadius: BorderRadius.circular(14), child: SizedBox(height: 420, child: Stack(fit: StackFit.expand, children: [
              Image.network(mediaUrl!, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Center(child: Text('No se pudo cargar la foto', style: TextStyle(color: Colors.white70)))),
              _SocialStoryDecorations(background: story['background']?.toString() ?? ''),
              Positioned(left: 10, right: 10, top: 10, child: _SocialStorySongPill(background: story['background']?.toString() ?? '')),
            ])))
          else if (mediaUrl != null)
            SizedBox(height: 420, child: Stack(fit: StackFit.expand, children: [
              _SocialVideoPreview(url: mediaUrl!),
              _SocialStoryDecorations(background: story['background']?.toString() ?? ''),
              Positioned(left: 10, right: 10, top: 10, child: _SocialStorySongPill(background: story['background']?.toString() ?? '')),
            ])),
        ],
        const SizedBox(height: 14),
        Wrap(spacing: 8, children: ['❤️', '😂', '🔥', '👏'].map((emoji) => ActionChip(
          label: Text(emoji),
          onPressed: () async {
            try {
              if (story['content_kind'] == 'thought') {
                await _db.from('social_thought_reactions').insert({'thought_id': story['id'], 'user_id': _uid, 'emoji': emoji});
              } else {
                await _db.from('story_reactions').insert({'story_id': story['id'], 'user_id': _uid, 'emoji': emoji});
              }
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
  const _SocialChatScreen({required this.conversationId, required this.title, this.summarizeOnOpen = false});
  final bool summarizeOnOpen;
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
  StreamSubscription<Amplitude>? _amplitudeSubscription;
  final List<double> _waveSamples = [];
  bool _oneTimeMode = false;
  List<Map<String, dynamic>> _messages = [];
  bool _sending = false;
  bool _recording = false;
  bool _isGroup = false;
  final List<File> _decryptedTempFiles = []; 
  String? _error;
  String? _recordPath;
  String _displayTitle = '';
  String? _peerAvatar;
  String? _peerId;
  Map<String, dynamic>? _reply;
  int _chatColor = 0xff101417;
  int _bubbleColor = 0xff365a91;
  double _chatFontSize = 16;
  String _typingStyle = '•••';
  String _bubbleStyle = 'rounded';
  String _incomingTone = 'nokia-ringtone';
  String _chatFontFamily = 'default';
  bool _peerTyping = false;
  String? _peerTypingAssetUrl;
  Timer? _typingDebounce;
  String? _wallpaperUrl;
  bool _searching = false;
  String _messageQuery = '';
  final _messageSearch = TextEditingController();
  RealtimeChannel? _channel;
  Timer? _syncTimer;
  int _ttl = 0;
  bool _syncing = false;
  Map<String, Map<String, String>> _reactions = {};

  @override
  void initState() {
    super.initState();
    _displayTitle = widget.title.replaceFirst(RegExp(r'^@'), '');
    _loadNickname();
    _loadPeer();
    _loadChatStyle();
    _load().then((_) { if (mounted && widget.summarizeOnOpen) _summarizeConversationWithLyra(); });
    _syncTimer = Timer.periodic(const Duration(seconds: 5), (_) => _syncSocialExtras());
    _channel = _db.channel('nali-chat-${widget.conversationId}')
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'messages', callback: (payload) {
        final row = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
        if (row['conversation_id'] == widget.conversationId && mounted) _load();
      })
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'nali_chat_nicknames', callback: (_) { if (mounted) _loadNickname(); })
      .subscribe();
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _typingDebounce?.cancel();
    final currentUid = _db.auth.currentUser?.id;
    if (currentUid != null) unawaited(_db.from('nali_chat_typing').upsert({'conversation_id': widget.conversationId, 'user_id': currentUid, 'is_typing': false, 'updated_at': DateTime.now().toUtc().toIso8601String()}, onConflict: 'conversation_id,user_id').catchError((_) {}));
    if (_channel != null) _db.removeChannel(_channel!);
    _text.dispose();
    _messageSearch.dispose();
    _messageScroll.dispose();
    _recordTicker?.cancel();
    _amplitudeSubscription?.cancel();
    _recorder.dispose();
    _voicePlayer.dispose();
    for (final file in _decryptedTempFiles) { unawaited(file.delete().then<void>((_) {}).catchError((_) {})); }
    super.dispose();
  }

  Future<void> _loadPeer() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final conv = await _db.from('conversations').select('is_group').eq('id', widget.conversationId).single();
      if (conv['is_group'] == true) return;
      final members = await _db.from('conversation_members').select('user_id').eq('conversation_id', widget.conversationId).neq('user_id', uid).limit(1);
      if (members.isEmpty) return;
      final id = members.first['user_id'].toString();
      final profile = await _db.from('profiles').select('avatar_url').eq('id', id).maybeSingle();
      if (mounted) setState(() { _peerId = id; _peerAvatar = profile?['avatar_url']?.toString(); });
    } catch (_) {}
  }

  Widget _chatAvatar({double radius = 18}) => CircleAvatar(
    radius: radius, backgroundColor: Colors.white12,
    backgroundImage: _peerAvatar != null && _peerAvatar!.isNotEmpty ? NetworkImage(_peerAvatar!) : null,
    child: _peerAvatar == null || _peerAvatar!.isEmpty
      ? Icon(_isGroup ? Icons.groups_2_outlined : Icons.person_outline, color: Colors.white70, size: radius) : null,
  );

  void _onChatTextChanged(String value) {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    _typingDebounce?.cancel();
    unawaited(_db.from('nali_chat_typing').upsert({'conversation_id': widget.conversationId, 'user_id': uid, 'is_typing': value.trim().isNotEmpty, 'updated_at': DateTime.now().toUtc().toIso8601String()}, onConflict: 'conversation_id,user_id').then((_) {}).catchError((_) {}));
    _typingDebounce = Timer(const Duration(seconds: 3), () {
      _db.from('nali_chat_typing').upsert({'conversation_id': widget.conversationId, 'user_id': uid, 'is_typing': false, 'updated_at': DateTime.now().toUtc().toIso8601String()}, onConflict: 'conversation_id,user_id').then((_) {}).catchError((_) {});
    });
  }

  Future<void> _loadChatStyle() async { await _syncSocialExtras(); }

  Future<void> _syncSocialExtras() async {
    if (_syncing || !mounted) return;
    _syncing = true;
    try {
      final settings = await _db.from('nali_chat_settings').select().eq('conversation_id', widget.conversationId).maybeSingle();
      final globalSettings = await _db.from('nali_user_chat_preferences').select().eq('user_id', _db.auth.currentUser!.id).maybeSingle();
      final conversation = await _db.from('conversations').select('wallpaper_url').eq('id', widget.conversationId).maybeSingle();
      final wallpaperPath = conversation?['wallpaper_url']?.toString();
      String? wallpaper = wallpaperPath;
      if (wallpaperPath != null && wallpaperPath.isNotEmpty && !wallpaperPath.startsWith('http')) {
        try { wallpaper = await _db.storage.from('social-media').createSignedUrl(wallpaperPath, 60 * 60 * 24 * 14); } catch (_) {}
      }
      final rows = await _db.from('nali_message_reactions').select('message_id,user_id,emoji').eq('conversation_id', widget.conversationId);
      final uid = _db.auth.currentUser?.id;
      final typingRows = uid == null ? [] : await _db.from('nali_chat_typing').select('user_id,is_typing,updated_at').eq('conversation_id', widget.conversationId).neq('user_id', uid);
      final recentTyping = typingRows.where((r) => r['is_typing'] == true && (DateTime.tryParse(r['updated_at']?.toString() ?? '')?.isAfter(DateTime.now().toUtc().subtract(const Duration(seconds: 7))) ?? false)).isNotEmpty;
      String? typingAssetUrl = settings?['typing_asset_url']?.toString();
      if (typingAssetUrl != null && typingAssetUrl.isNotEmpty && !typingAssetUrl.startsWith('http')) { try { typingAssetUrl = await _db.storage.from('social-media').createSignedUrl(typingAssetUrl, 3600); } catch (_) {} }
      final reactions = <String, Map<String, String>>{};
      for (final row in rows) {
        (reactions[row['message_id'].toString()] ??= {})[row['user_id'].toString()] = row['emoji'].toString();
      }
      if (!mounted) return;
      final now = DateTime.now().toUtc();
      final expired = _messages.any((m) => (DateTime.tryParse(m['nali_expires_at']?.toString() ?? '')?.isBefore(now) ?? false));
      setState(() {
        _reactions = reactions;
        _wallpaperUrl = wallpaper;
        _peerTyping = recentTyping;
        _peerTypingAssetUrl = typingAssetUrl;
        _bubbleStyle = (settings?['bubble_style'] ?? globalSettings?['bubble_style'] ?? 'rounded').toString();
        _incomingTone = (settings?['incoming_tone'] ?? globalSettings?['incoming_tone'] ?? 'nokia-ringtone').toString();
        _chatFontFamily = (settings?['font_family'] ?? globalSettings?['font_family'] ?? 'default').toString();
        if (settings != null) {
          _chatColor = (settings['background'] as num).toInt();
          _bubbleColor = (settings['bubble'] as num).toInt();
          _chatFontSize = (settings['font_size'] as num).toDouble();
          _typingStyle = settings['typing'].toString();
          _bubbleStyle = (settings['bubble_style'] ?? globalSettings?['bubble_style'] ?? 'rounded').toString();
          _incomingTone = (settings['incoming_tone'] ?? globalSettings?['incoming_tone'] ?? 'nokia-ringtone').toString();
          _ttl = (settings['ttl_seconds'] as num).toInt();
        }
        if (expired) _messages.removeWhere((m) => DateTime.tryParse(m['nali_expires_at']?.toString() ?? '')?.isBefore(now) ?? false);
      });
    } catch (_) { /* Migration may not have been installed yet. */ }
    finally { _syncing = false; }
  }

  Future<void> _react(Map<String, dynamic> message, String emoji) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    final id = message['id'].toString();
    try {
      if (_reactions[id]?[uid] == emoji) {
        await _db.from('nali_message_reactions').delete().eq('message_id', id).eq('user_id', uid);
      } else {
        await _db.from('nali_message_reactions').upsert({'conversation_id': widget.conversationId, 'message_id': id, 'user_id': uid, 'emoji': emoji}, onConflict: 'message_id,user_id');
      }
      await _syncSocialExtras();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo guardar la reacción: $e'))); }
  }


  Future<void> _saveChatWallpaper(Uint8List bytes, String fileName) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    final path = 'chat/${widget.conversationId}/style_${DateTime.now().microsecondsSinceEpoch}.jpg';
    await _db.storage.from('social-media').uploadBinary(path, bytes,
      fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: true));
    await _db.from('conversations').update({'wallpaper_url': path}).eq('id', widget.conversationId);
    await _syncSocialExtras();
  }

  Future<void> _chooseCustomChatWallpaper() async {
    try {
      final picked = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 88);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (bytes.length > 12 * 1024 * 1024) throw StateError('El fondo supera el límite de 12 MB.');
      await _saveChatWallpaper(bytes, picked.name);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo aplicar el fondo: $e')));
    }
  }

  Future<void> _applyPresetChatWallpaper(String asset, String slug) async {
    try {
      final data = await rootBundle.load(asset);
      await _saveChatWallpaper(data.buffer.asUint8List(), '$slug.jpg');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo aplicar el estilo: $e')));
    }
  }

  Future<void> _customizeChat() async {
    int bg = _chatColor, bubble = _bubbleColor;
    double font = _chatFontSize;
    String typing = _typingStyle;
    int ttl = _ttl;
    String bubbleStyle = 'rounded';
    String incomingTone = 'nokia-ringtone';
    String fontFamily = 'default';
    String scope = 'chat';
    String? typingAsset;
    final uid = _db.auth.currentUser?.id;
    if (uid != null) {
      try {
        final global = await _db.from('nali_user_chat_preferences').select().eq('user_id', uid).maybeSingle();
        bubbleStyle = global?['bubble_style']?.toString() ?? 'rounded';
        incomingTone = global?['incoming_tone']?.toString() ?? 'nokia-ringtone';
      } catch (_) {}
    }
    final result = await showModalBottomSheet<bool>(context: context, isScrollControlled: true,
      backgroundColor: const Color(0xff171b20), barrierColor: Colors.black54,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
        int tab = 0;
        return StatefulBuilder(builder: (ctx, setLocal) => SafeArea(child: SizedBox(height: MediaQuery.of(ctx).size.height * .86,
          child: Column(children: [
            const SizedBox(height: 10), Container(width: 38,height:4,decoration:BoxDecoration(color:Colors.white38,borderRadius:BorderRadius.circular(8))),
            const Padding(padding: EdgeInsets.all(16),child: Text('Personalizar',style:TextStyle(color:Colors.white,fontSize:23,fontWeight:FontWeight.w700))),
            Row(children: [for (final entry in const [(0,'Estilo'),(1,'Fuente'),(2,'Escribiendo')]) Expanded(child: InkWell(onTap:()=>setLocal(()=>tab=entry.$1),child:Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Column(children:[Text(entry.$2,style:TextStyle(color:tab==entry.$1?Colors.white:Colors.white54,fontWeight:FontWeight.w600)),const SizedBox(height:10),Container(height:2,color:tab==entry.$1?const Color(0xff8796ff):Colors.transparent)]))))]),
            const Divider(height:1,color:Colors.white12),
            Expanded(child: SingleChildScrollView(padding:const EdgeInsets.fromLTRB(20,18,20,16),child: tab==0 ? Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              const Text('Estilo del chat',style:TextStyle(color:Colors.white70)),const SizedBox(height:12),
              OutlinedButton.icon(onPressed:()async{final picked=await _picker.pickImage(source:ImageSource.gallery,imageQuality:88);if(picked!=null){final bytes=await picked.readAsBytes();if(bytes.length>12*1024*1024){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('La imagen supera 12 MB.')));}else{await _saveChatWallpaper(bytes,picked.name);}}},icon:const Icon(Icons.add_photo_alternate_outlined),label:const Text('Subir imagen')),
              const SizedBox(height:12),Wrap(spacing:10,runSpacing:12,children:const [('Pradera pixel','assets/chat_styles/pradera_pixel.jpg','pradera_pixel'),('Sakura nocturna','assets/chat_styles/sakura_nocturna.jpg','sakura_nocturna'),('Luz de sakura','assets/chat_styles/luz_de_sakura.jpg','luz_de_sakura'),('Alas celestes','assets/chat_styles/alas_celestes.jpg','alas_celestes'),('Higanbana','assets/chat_styles/higanbana.jpg','higanbana'),('Tinta estelar','assets/chat_styles/tinta_estelar.jpg','tinta_estelar')].map((item)=>SizedBox(width:104,child:Builder(builder:(context)=>InkWell(onTap:()async{await _applyPresetChatWallpaper(item.$2,item.$3);},child:Column(children:[ClipRRect(borderRadius:BorderRadius.circular(14),child:Image.asset(item.$2,width:104,height:132,fit:BoxFit.cover)),const SizedBox(height:5),Text(item.$1,style:const TextStyle(color:Colors.white70,fontSize:11),maxLines:1,overflow:TextOverflow.ellipsis)]))))).toList()),
              const SizedBox(height:20),const Text('Estilo de burbuja',style:TextStyle(color:Colors.white70)),Wrap(spacing:8,children:[('rounded','Redondeada'),('pill','Cápsula'),('soft','Suave'),('outline','Contorno')].map((v)=>ChoiceChip(label:Text(v.$2),selected:bubbleStyle==v.$1,onSelected:(_)=>setLocal(()=>bubbleStyle=v.$1))).toList()),
              const Text('Color de burbuja',style:TextStyle(color:Colors.white70)),Wrap(spacing:8,children:[0xff365a91,0xff704f68,0xff286e63,0xff5849a0,0xff454b55].map((c)=>IconButton(onPressed:()=>setLocal(()=>bubble=c),icon:CircleAvatar(backgroundColor:Color(c),child:bubble==c?const Icon(Icons.check,color:Colors.white):null))).toList()),
              const SizedBox(height:12),const Text('Tono de llamada entrante',style:TextStyle(color:Colors.white70)),DropdownButton<String>(isExpanded:true,value:incomingTone,dropdownColor:const Color(0xff252a31),items:const [('nokia-ringtone','Nokia'),('bells','Bells'),('miss','Miss'),('oshino','Oshino'),('pli','Pli'),('pulsi','Pulsi'),('turip','Turip'),('overtime-timer','Overtime Timer'),('heart-boom','Heart Boom')].map((v)=>DropdownMenuItem(value:v.$1,child:Text(v.$2,style:const TextStyle(color:Colors.white)))).toList(),onChanged:(v)=>setLocal(()=>incomingTone=v??incomingTone)),OutlinedButton.icon(onPressed:()=>CallToneService.instance.previewIncoming(incomingTone),icon:const Icon(Icons.play_arrow),label:const Text('Escuchar tono')),
              const SizedBox(height:8),const Text('Mensajes temporales',style:TextStyle(color:Colors.white70)),Wrap(spacing:6,children:<int>[0,480,3600,86400,259200,604800].map((v)=>ChoiceChip(label:Text({0:'Desactivados',480:'8 min',3600:'1 hora',86400:'1 día',259200:'3 días',604800:'7 días'}[v]!),selected:ttl==v,onSelected:(_)=>setLocal(()=>ttl=v))).toList()),
            ]) : tab==1 ? Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Elige una fuente para esta conversación',style:TextStyle(color:Colors.white70)),const SizedBox(height:16),...['default','Nothing','Clamofte','Rogbold','Alkia'].map((f)=>RadioListTile<String>(value:f,groupValue:fontFamily,title:Text(f=='default'?'Predeterminada':f,style:const TextStyle(color:Colors.white)),onChanged:(v)=>setLocal(()=>fontFamily=v??'default'),activeColor:const Color(0xff8796ff))),const Text('Tamaño',style:TextStyle(color:Colors.white70)),Slider(value:font,min:13,max:22,divisions:9,onChanged:(v)=>setLocal(()=>font=v))]) : Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Elige un indicador de escritura para todos los participantes',style:TextStyle(color:Colors.white70)),const SizedBox(height:16),Wrap(spacing:12,runSpacing:12,children:['•••','♡♡♡','✦✦✦','♪♪♪','🔥🔥🔥','GIF'].map((v)=>ChoiceChip(label:Padding(padding:const EdgeInsets.all(12),child:Text(v,style:const TextStyle(fontSize:20))),selected:typing==v,onSelected:(_)=>setLocal(()=>typing=v))).toList()),OutlinedButton.icon(onPressed:()async{final picked=await _picker.pickImage(source:ImageSource.gallery);if(picked!=null){final bytes=await picked.readAsBytes();final path='chat/${widget.conversationId}/typing_${DateTime.now().microsecondsSinceEpoch}.${picked.name.split('.').last}';await _db.storage.from('social-media').uploadBinary(path,bytes,fileOptions:FileOptions(contentType:picked.mimeType??'image/png',upsert:true));typingAsset=path;setLocal(()=>typing='custom');}},icon:const Icon(Icons.image_outlined),label:const Text('Usar PNG o GIF personalizado')),const SizedBox(height:12),Text('El indicador elegido se compartirá con la otra persona.',style:TextStyle(color:Colors.white54))]))),
            Padding(padding:const EdgeInsets.fromLTRB(16,8,16,16),child:Column(children:[Row(children:[Expanded(child:OutlinedButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar'))),const SizedBox(width:10),Expanded(child:FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Aplicar')))]),const SizedBox(height:6),TextButton(onPressed:()=>setLocal(()=>scope=scope=='chat'?'global':'chat'),child:Text(scope=='chat'?'Aplicar a este chat  ·  Toca para cambiar a todos':'Aplicar a todos los chats  ·  Toca para cambiar a este chat'))]))
          ])));
      }));
    if(result!=true||!mounted)return;
    final userId=_db.auth.currentUser?.id;if(userId==null)return;
    try{
      if(scope=='global'){
        await _db.from('nali_user_chat_preferences').upsert({'user_id':userId,'bubble_style':bubbleStyle,'incoming_tone':incomingTone,'font_family':fontFamily,'updated_at':DateTime.now().toUtc().toIso8601String()});
      }else{
        await _db.from('nali_chat_settings').upsert({'conversation_id':widget.conversationId,'background':bg,'bubble':bubble,'font_size':font,'typing':typing,'bubble_style':bubbleStyle,'incoming_tone':incomingTone,'font_family':fontFamily,'typing_asset_url':typingAsset,'ttl_seconds':ttl,'updated_by':userId,'updated_at':DateTime.now().toUtc().toIso8601String()});
      }
      await _syncSocialExtras();
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('No se pudo guardar la personalización: $e')));}
  }

  Future<void> _showChatActions() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (sheet) => SafeArea(
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
          decoration: BoxDecoration(
            color: const Color(0xee20262d),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: Colors.white.withOpacity(.16)),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(.35), blurRadius: 30, offset: const Offset(0, 12))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 36, height: 4, decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(8))),
            const SizedBox(height: 8),
            _glassActionTile(sheet, 'nickname', Icons.badge_outlined, 'Cambiar apodo'),
            _glassActionTile(sheet, 'summary', Icons.auto_awesome_outlined, 'Resumir con Lyra AI'),
            _glassActionTile(sheet, 'keys', Icons.enhanced_encryption_outlined, 'Sincronizar cifrado'),
            _glassActionTile(sheet, 'refresh', Icons.refresh_rounded, 'Actualizar conversación'),
          ]),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'nickname': _changeNickname(); break;
      case 'summary': _summarizeConversationWithLyra(); break;
      case 'keys': _syncEncryptionKeys(); break;
      case 'refresh': _load(); break;
    }
  }

  Widget _glassActionTile(BuildContext sheet, String value, IconData icon, String label) =>
      ListTile(
        dense: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        leading: Icon(icon, color: Colors.white70),
        title: Text(label, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500)),
        onTap: () => Navigator.pop(sheet, value),
      );

  Future<void> _forwardMessage(Map<String, dynamic> message) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final memberships = await _db.from('conversation_members')
          .select('conversation_id').eq('user_id', uid);
      final destinations = <Map<String, dynamic>>[];
      for (final membership in memberships) {
        final cid = membership['conversation_id'].toString();
        if (cid == widget.conversationId) continue;
        final members = await _db.from('conversation_members')
            .select('user_id').eq('conversation_id', cid).neq('user_id', uid);
        if (members.isEmpty) continue;
        final otherIds = members.map((m) => m['user_id'].toString()).toList();
        final profiles = await _db.from('profiles')
            .select('id,username,display_name,avatar_url').inFilter('id', otherIds);
        final title = profiles.map((p) => (p['display_name'] ?? p['username'] ?? 'Usuario').toString()).join(', ');
        destinations.add({'id': cid, 'title': title.isEmpty ? 'Chat' : title, 'profiles': profiles});
      }
      if (!mounted) return;
      if (destinations.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No hay otros chats disponibles para reenviar.')));
        return;
      }
      final selected = await showModalBottomSheet<String>(
        context: context, backgroundColor: Colors.transparent, isScrollControlled: true,
        builder: (sheet) => Container(
          height: MediaQuery.of(sheet).size.height * .58,
          margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xf022282e), borderRadius: BorderRadius.circular(28),
            border: Border.all(color: Colors.white24),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Reenviar a', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Expanded(child: ListView(children: destinations.map((d) => ListTile(
              leading: CircleAvatar(
                backgroundImage: (d['profiles'] as List).isNotEmpty && (d['profiles'] as List).first['avatar_url'] != null
                    ? NetworkImage((d['profiles'] as List).first['avatar_url'].toString()) : null,
                child: (d['profiles'] as List).isEmpty || (d['profiles'] as List).first['avatar_url'] == null
                    ? const Icon(Icons.person_outline) : null,
              ),
              title: Text(d['title'].toString(), style: const TextStyle(color: Colors.white)),
              onTap: () => Navigator.pop(sheet, d['id'].toString()),
            )).toList())),
          ]),
        ),
      );
      if (selected == null) return;
      await _forwardToConversation(message, selected);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Mensaje reenviado.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo reenviar: $e')));
    }
  }

  Future<void> _forwardToConversation(Map<String, dynamic> message, String destinationId) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    final type = message['message_type']?.toString() ?? 'text';
    final originalBody = (message['body'] ?? 'Mensaje').toString();
    final payload = <String, dynamic>{
      'body': originalBody,
      'message_type': type,
      'forwarded': true,
      'forwarded_label': 'Reenvío',
    };
    final originalPath = (message['media_url'] ?? '').toString();
    final storedPath = (message['media_object_path'] ?? '').toString();
    if (storedPath.isNotEmpty && (type == 'image' || type == 'video' || type == 'voice' || type == 'gif' || type == 'file')) {
      final encryptedBytes = await _db.storage.from('social-media').download(storedPath);
      final epoch = (message['file_epoch'] as num?)?.toInt() ?? (message['encryption_key_version'] as num?)?.toInt();
      if (epoch == null) throw StateError('No se pudo identificar la versión de cifrado del archivo.');
      final clearBytes = await SocialE2eeService.instance.decryptFile(widget.conversationId, epoch, encryptedBytes);
      final nextEpoch = await SocialE2eeService.instance.currentEpoch(destinationId);
      final nextBytes = await SocialE2eeService.instance.encryptFile(destinationId, clearBytes);
      final newPath = 'chat/$destinationId/$uid/forward_${DateTime.now().microsecondsSinceEpoch}.nali';
      await _db.storage.from('social-media').uploadBinary(newPath, nextBytes,
          fileOptions: const FileOptions(contentType: 'application/octet-stream'));
      payload['media_url'] = newPath;
      payload['file_epoch'] = nextEpoch;
      payload['file_ext'] = message['file_ext'] ?? 'bin';
      payload['file_name'] = message['file_name'] ?? originalBody;
    } else if (originalPath.isNotEmpty) {
      payload['media_url'] = originalPath;
    }
    final encrypted = await SocialE2eeService.instance.encryptPayload(destinationId, payload);
    final dbType = type == 'text' ? 'text' : 'encrypted';
    await _db.from('messages').insert({
      'conversation_id': destinationId,
      'sender_id': uid,
      'body': type == 'text' ? '🔒 Mensaje cifrado' : '🔒 Archivo cifrado',
      'message_type': dbType,
      'media_object_path': storedPath.isNotEmpty ? payload['media_url'] : null,
      ...encrypted,
    });
  }

  void _messageMenu(Map<String, dynamic> message) {
    final time = DateTime.tryParse(message['created_at']?.toString() ?? '')?.toLocal();
    final stamp = time == null ? '' : '${time.day}/${time.month}/${time.year} · ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    showModalBottomSheet<void>(context: context, backgroundColor: const Color(0xff20252b),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.all(12), child: Text(stamp, style: const TextStyle(color: Colors.white54))),
        Wrap(alignment: WrapAlignment.center, children: ['❤️','😂','😮','😢','😡','👍'].map((emoji) => IconButton(
          tooltip: emoji, onPressed: () { Navigator.pop(ctx); _react(message, emoji); }, icon: Text(emoji, style: const TextStyle(fontSize: 25)))).toList()),
        if (message['one_time_locked'] != true) ...[
          ListTile(leading: const Icon(Icons.reply, color: Colors.white), title: const Text('Responder', style: TextStyle(color: Colors.white)), onTap: () { Navigator.pop(ctx); setState(() => _reply = message); }),
          if (message['message_type'] == 'text') ListTile(leading: const Icon(Icons.copy, color: Colors.white), title: const Text('Copiar texto', style: TextStyle(color: Colors.white)), onTap: () { Navigator.pop(ctx); Clipboard.setData(ClipboardData(text: (message['body'] ?? '').toString())); }),
        ],
        ListTile(leading: const Icon(Icons.close, color: Colors.white70), title: const Text('Cerrar', style: TextStyle(color: Colors.white70)), onTap: () => Navigator.pop(ctx)),
      ])));
  }

  void _openChatInfo() {
    Navigator.push(context, MaterialPageRoute(builder: (page) => Scaffold(
      backgroundColor: const Color(0xff101417),
      appBar: AppBar(backgroundColor: const Color(0xff101417), foregroundColor: Colors.white),
      body: ListView(children: [
        const SizedBox(height: 20),
        Center(child: _chatAvatar(radius: 46)),
        const SizedBox(height: 12),
        Center(child: Text(_displayTitle, style: const TextStyle(color: Colors.white, fontSize: 23))),
        const SizedBox(height: 20),
        ListTile(leading: const Icon(Icons.search, color: Colors.white), title: const Text('Buscar mensajes', style: TextStyle(color: Colors.white)),
          onTap: () { Navigator.pop(page); if (mounted) setState(() => _searching = true); }),
        ListTile(leading: const Icon(Icons.palette_outlined, color: Colors.white), title: const Text('Personalizar chat', style: TextStyle(color: Colors.white)), onTap: () { Navigator.pop(page); if (mounted) _customizeChat(); }),
        ListTile(leading: const Icon(Icons.badge_outlined, color: Colors.white), title: const Text('Apodo', style: TextStyle(color: Colors.white)),
          onTap: () { Navigator.pop(page); if (mounted) _changeNickname(); }),
        if (_isGroup) ListTile(leading: const Icon(Icons.group_outlined, color: Colors.white), title: const Text('Integrantes', style: TextStyle(color: Colors.white)),
          onTap: () { Navigator.pop(page); if (mounted) _manageGroupMembers(); }),
      ]),
    )));
  }

  Future<void> _startPrivateCall({required bool video}) async {
    if (_isGroup) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Las llamadas grupales todavía no están disponibles.')));
      return;
    }
    try {
      final uid = _db.auth.currentUser?.id;
      if (uid == null) throw StateError('Inicia sesión para llamar.');
      final members = await _db.from('conversation_members').select('user_id').eq('conversation_id', widget.conversationId);
      final peerId = members.map((m) => m['user_id'].toString()).firstWhere((id) => id != uid, orElse: () => '');
      if (peerId.isEmpty) throw StateError('No se encontró al otro participante.');
      final profile = await _db.from('profiles').select('avatar_url').eq('id', peerId).maybeSingle();
      await PrivateCallService.instance.startOutgoing(peerUserId: peerId, withVideo: video);
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => PrivateCallScreen(peerName: _displayTitle, peerAvatar: profile?['avatar_url']?.toString(), video: video)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo iniciar la llamada: $e')));
    }
  }

  String get _nicknameKey =>
      'nali_chat_nickname_${_db.auth.currentUser?.id ?? 'guest'}_${widget.conversationId}';

  Future<void> _loadNickname() async {
    final uid = _db.auth.currentUser?.id;
    if (uid != null) {
      try {
        final members = await _db.from('conversation_members').select('user_id').eq('conversation_id', widget.conversationId);
        final peer = members.map((m) => m['user_id'].toString()).firstWhere((id) => id != uid, orElse: () => '');
        if (peer.isNotEmpty) {
          final row = await _db.from('nali_chat_nicknames').select('nickname').eq('owner_id', uid).eq('peer_id', peer).maybeSingle();
          if (row != null && mounted) { setState(() => _displayTitle = row['nickname'].toString()); return; }
        }
      } catch (_) { /* Keep local fallback until the phase-02 migration is applied. */ }
    }
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_nicknameKey);
    if (mounted && saved != null && saved.trim().isNotEmpty) setState(() => _displayTitle = saved.trim());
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
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    final members = await _db.from('conversation_members').select('user_id').eq('conversation_id', widget.conversationId);
    final peer = members.map((m) => m['user_id'].toString()).firstWhere((id) => id != uid, orElse: () => '');
    if (peer.isEmpty) return;
    try {
      await _db.from('nali_chat_nicknames').upsert({
        'owner_id': uid, 'peer_id': peer, 'nickname': value.trim(), 'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'owner_id,peer_id');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo sincronizar el apodo. Aplica la migración Social Phase 02. $e')));
      return;
    }
    // The notice is deliberately generic: the alias itself remains private to its author.
    try { await _db.from('messages').insert({'conversation_id': widget.conversationId, 'sender_id': uid, 'body': 'Actualizó el apodo que se muestra en su dispositivo.', 'message_type': 'system'}); } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_nicknameKey, value.trim());
    if (mounted) setState(() => _displayTitle = value.trim());
  }

  Future<void> _load() async {
    try {
      await SocialE2eeService.instance.initializeConversation(widget.conversationId);
      final conversation = await _db.from('conversations').select('is_group').eq('id', widget.conversationId).single();
      _isGroup = conversation['is_group'] == true;
      final rows = await _db.from('messages').select('id,sender_id,body,created_at,message_type,media_url,attachment_url,reply_to_id,encryption_version,encryption_key_version,encrypted_payload,sender_device_id,encryption_signature,one_time,opened_at,media_object_path,nali_expires_at').eq('conversation_id', widget.conversationId).isFilter('deleted_at', null).order('created_at');
      final mapped = <Map<String, dynamic>>[];
      for (final raw in rows) {
        var row = Map<String, dynamic>.from(raw);
        if (row['encryption_version'] != null) {
          try { row = await SocialE2eeService.instance.decryptPayload(widget.conversationId, row); }
          catch (_) { row['body'] = '🔒 No se pudo descifrar en este dispositivo'; row['is_encrypted'] = true; }
        }
        final type = row['message_type']?.toString();
        if (row['one_time'] == true && row['sender_id'] != _db.auth.currentUser?.id) {
          if (row['opened_at'] != null) continue;
          row['one_time_locked'] = true;
          mapped.add(row);
          continue;
        }
        final path = (row['media_url'] ?? row['attachment_url'] ?? row['media_object_path'] ?? '').toString();
        if (row['encryption_version'] != null && path.isNotEmpty && !path.startsWith('http') && (type == 'image' || type == 'video' || type == 'voice' || type == 'file' || type == 'gif')) {
          try {
            final encryptedBytes = await _db.storage.from('social-media').download(path);
            final clearBytes = await SocialE2eeService.instance.decryptFile(widget.conversationId, ((row['file_epoch'] ?? row['encryption_key_version']) as num).toInt(), encryptedBytes);
            final temp = await getTemporaryDirectory();
            final extension = (row['file_ext'] ?? (type == 'video' ? 'mp4' : type == 'voice' ? 'm4a' : type == 'file' ? 'bin' : type == 'gif' ? 'gif' : 'jpg')).toString();
            final localPath = '${temp.path}/nali_e2ee_${row['id']}.$extension';
            final localFile = File(localPath);
            await localFile.writeAsBytes(clearBytes, flush: true);
            _decryptedTempFiles.add(localFile);
            row['local_media_path'] = localPath;
            if (type == 'voice') row['resolved_media_url'] = localPath;
          } catch (_) { row['media_error'] = true; }
        } else if (path.isNotEmpty && !path.startsWith('http') && (type == 'image' || type == 'video' || type == 'voice' || type == 'file' || type == 'gif')) {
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

  Future<void> _sendMessagePush(String conversationId) async {
    try { await _db.functions.invoke('nali-message-push', body: {'conversation_id': conversationId}); } catch (e) { debugPrint('Nali message push: $e'); }
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    final uid = _db.auth.currentUser?.id;
    if (body.isEmpty || uid == null || _sending) return;
    setState(() => _sending = true);
    try {
      final encrypted = await SocialE2eeService.instance.encryptPayload(widget.conversationId, {'body': body, 'message_type': 'text'});
      await _db.from('messages').insert({'conversation_id': widget.conversationId, 'sender_id': uid, 'body': '🔒 Mensaje cifrado', 'message_type': 'text', if (_reply != null) 'reply_to_id': _reply!['id'], 'one_time': _oneTimeMode, 'one_time_expires_at': _oneTimeMode ? DateTime.now().toUtc().add(const Duration(days: 7)).toIso8601String() : null, ...encrypted});
      unawaited(_sendMessagePush(widget.conversationId));
      if (mounted) setState(() { _oneTimeMode = false; _reply = null; });
      _text.clear();
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar: $e'))); }
    finally { if (mounted) setState(() => _sending = false); }
  }

  Future<void> _takeChatPhoto() async {
    try {
      final photo = await _picker.pickImage(source: ImageSource.camera);
      if (photo == null || !mounted) return;
      await _sendPickedPhoto(photo);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo tomar la foto: $e')));
    }
  }

  Future<void> _sendMedia(bool video) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null || _sending) return;
    final file = video ? await _picker.pickVideo(source: ImageSource.gallery, maxDuration: const Duration(minutes: 3)) : await _picker.pickImage(source: ImageSource.gallery, imageQuality: 90);
    if (file == null) return;
    await _sendPickedPhoto(file, video: video);
  }

  Future<void> _sendPickedPhoto(XFile file, {bool video = false}) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null || _sending || !mounted) return;
    setState(() => _sending = true);
    try {
      if (await file.length() > 32 * 1024 * 1024) throw Exception('El archivo supera el límite cifrado de 32 MB.');
      final ext = file.name.contains('.') ? file.name.split('.').last : (video ? 'mp4' : 'jpg');
      final path = 'chat/${widget.conversationId}/$uid/${DateTime.now().microsecondsSinceEpoch}.nali';
      final epoch = await SocialE2eeService.instance.currentEpoch(widget.conversationId);
      final encryptedBytes = await SocialE2eeService.instance.encryptFile(widget.conversationId, await file.readAsBytes());
      await _db.storage.from('social-media').uploadBinary(path, encryptedBytes, fileOptions: const FileOptions(contentType: 'application/octet-stream'));
      final encrypted = await SocialE2eeService.instance.encryptPayload(widget.conversationId, {'body': video ? 'Video' : 'Foto', 'message_type': video ? 'video' : 'image', 'media_url': path, 'file_epoch': epoch, 'file_ext': ext});
      await _db.from('messages').insert({'conversation_id': widget.conversationId, 'sender_id': uid, 'body': '🔒 Archivo cifrado', 'message_type': 'encrypted', 'media_object_path': path, 'one_time': _oneTimeMode, 'one_time_expires_at': _oneTimeMode ? DateTime.now().toUtc().add(const Duration(days: 7)).toIso8601String() : null, ...encrypted});
      unawaited(_sendMessagePush(widget.conversationId));
      setState(() => _oneTimeMode = false);
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar el archivo: $e'))); }
    finally { if (mounted) setState(() => _sending = false); }
  }

  Future<void> _sendGif(SocialGif gif) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null || _sending) return;
    setState(() => _sending = true);
    try {
      Map<String, dynamic> payload;
      String? communityObjectPath;
      if (gif.id.startsWith('community:')) {
        final gifId = gif.id.substring('community:'.length);
        final row = await _db.from('social_gifs').select('storage_path').eq('id', gifId).eq('status', 'approved').single();
        final bytes = await _db.storage.from('social-media').download(row['storage_path'].toString());
        final objectPath = 'chat/${widget.conversationId}/$uid/gif_${DateTime.now().microsecondsSinceEpoch}.nali';
        communityObjectPath = objectPath;
        final epoch = await SocialE2eeService.instance.currentEpoch(widget.conversationId);
        final encryptedBytes = await SocialE2eeService.instance.encryptFile(widget.conversationId, bytes);
        await _db.storage.from('social-media').uploadBinary(objectPath, encryptedBytes, fileOptions: const FileOptions(contentType: 'application/octet-stream'));
        payload = await SocialE2eeService.instance.encryptPayload(widget.conversationId, {'body': gif.title, 'message_type': 'gif', 'media_url': objectPath, 'file_epoch': epoch, 'file_ext': 'gif'});
      } else {
        payload = await SocialE2eeService.instance.encryptPayload(widget.conversationId, {'body': gif.title.isEmpty ? 'GIF' : gif.title, 'message_type': 'gif', 'media_url': gif.gifUrl});
      }
      await _db.from('messages').insert({'conversation_id': widget.conversationId, 'sender_id': uid, 'body': '🔒 GIF cifrado', 'message_type': 'encrypted', 'media_object_path': communityObjectPath, 'one_time': _oneTimeMode, 'one_time_expires_at': _oneTimeMode ? DateTime.now().toUtc().add(const Duration(days: 7)).toIso8601String() : null, ...payload});
      unawaited(_sendMessagePush(widget.conversationId));
      setState(() => _oneTimeMode = false);
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar el GIF: $e'))); }
    finally { if (mounted) setState(() => _sending = false); }
  }

  Future<void> _openGifPicker() async {
    final query = TextEditingController();
    List<SocialGif> results = [];
    bool loading = false;
    bool showingFavorites = false;
    bool showingCommunity = false;
    List<CommunityGif> communityResults = [];
    final communityUrls = <String, String>{};
    Set<String> communityFavoriteIds = {};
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
            showingCommunity = false;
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

          Future<void> loadCommunity({bool favoritesOnly = false}) async {
            refresh(() { loading = true; showingCommunity = true; showingFavorites = favoritesOnly; error = null; });
            try {
              final rows = await SocialGifCommunityService.instance.popular(limit: 60);
              final favorites = await SocialGifCommunityService.instance.favoriteIds();
              final selected = favoritesOnly ? rows.where((gif) => favorites.contains(gif.id)).toList() : rows;
              communityFavoriteIds = favorites.toSet();
              communityResults = selected;
              communityUrls.clear();
              for (final gif in selected.take(24)) {
                try { communityUrls[gif.id] = await SocialGifCommunityService.instance.signedPreviewUrl(gif); } catch (_) {}
              }
            } catch (e) { refresh(() => error = 'No se pudo cargar la comunidad: $e'); }
            finally { refresh(() => loading = false); }
          }

          Future<void> uploadCommunityGif() async {
            final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['gif'], withData: true);
            if (result == null || result.files.single.bytes == null) return;
            final file = result.files.single;
            try {
              final decoded = img.decodeImage(file.bytes!);
              if (decoded == null) throw Exception('No se pudo leer el GIF.');
              final previewWidth = decoded.width > 480 ? 480 : decoded.width;
              final preview = img.copyResize(decoded, width: previewWidth);
              final previewBytes = Uint8List.fromList(img.encodeJpg(preview, quality: 72));
              await SocialGifCommunityService.instance.submit(title: file.name.replaceAll(RegExp(r'\.gif$', caseSensitive: false), ''), bytes: file.bytes!, width: decoded.width, height: decoded.height, previewBytes: previewBytes);
              refresh(() => error = 'GIF enviado a revisión. Aparecerá cuando sea aprobado.');
            } catch (e) { refresh(() => error = e.toString().replaceFirst('Exception: ', '')); }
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
                          tooltip: 'GIFs de la comunidad',
                          onPressed: loading ? null : () => loadCommunity(),
                          icon: Icon(Icons.people_alt_outlined, color: showingCommunity ? const Color(0xffc9c5ff) : Colors.white70),
                        ),
                        IconButton(
                          tooltip: 'Publicar GIF',
                          onPressed: uploadCommunityGif,
                          icon: const Icon(Icons.add_photo_alternate_outlined, color: Colors.white70),
                        ),
                        IconButton(
                          tooltip: 'GIF favoritos',
                          onPressed: () async {
                            if (showingCommunity) { await loadCommunity(favoritesOnly: true); return; }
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
                      child: showingCommunity
                        ? communityResults.isEmpty
                          ? Center(child: Text(showingFavorites ? 'No tienes GIFs comunitarios favoritos.' : 'La comunidad todavía no tiene GIFs aprobados.', style: const TextStyle(color: Colors.white54)))
                          : GridView.builder(
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, crossAxisSpacing: 8, mainAxisSpacing: 8, childAspectRatio: 1.25),
                              itemCount: communityResults.length,
                              itemBuilder: (_, i) {
                                final gif = communityResults[i];
                                final url = communityUrls[gif.id];
                                return Stack(children: [
                                  Positioned.fill(
                                    child: InkWell(
                                      onTap: url == null ? null : () async {
                                        await SocialGifCommunityService.instance.recordUse(gif.id);
                                        if (sheetContext.mounted) Navigator.pop(sheetContext);
                                        _sendGif(SocialGif(id: 'community:${gif.id}', title: gif.title, previewUrl: url, gifUrl: url, width: gif.width, height: gif.height));
                                      },
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: url == null
                                          ? const ColoredBox(color: Colors.white10)
                                          : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.white10, child: Icon(Icons.broken_image, color: Colors.white54))),
                                      ),
                                    ),
                                  ),
                                  Positioned(left: 6, bottom: 5, child: Text('♥ ${gif.usageCount}', style: const TextStyle(color: Colors.white, fontSize: 10, shadows: [Shadow(color: Colors.black, blurRadius: 4)]))),
                                  Positioned(
                                    right: 4,
                                    top: 4,
                                    child: IconButton.filledTonal(
                                      onPressed: () async {
                                        final next = !communityFavoriteIds.contains(gif.id);
                                        await SocialGifCommunityService.instance.toggleFavorite(gif.id, next);
                                        communityFavoriteIds = {...communityFavoriteIds};
                                        if (next) { communityFavoriteIds.add(gif.id); } else { communityFavoriteIds.remove(gif.id); }
                                        if (showingFavorites) await loadCommunity(favoritesOnly: true); else refresh(() {});
                                      },
                                      icon: Icon(communityFavoriteIds.contains(gif.id) ? Icons.favorite : Icons.favorite_border, size: 17),
                                    ),
                                  ),
                                ]);
                              },
                            )
                        : results.isEmpty
                          ? Center(child: Text(showingFavorites ? 'Todavía no guardaste GIFs favoritos.' : 'Busca una reacción o expresión.', style: const TextStyle(color: Colors.white54)))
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
          'body': '🔒 Archivo cifrado', 'message_type': 'encrypted', 'media_object_path': path, 'one_time': _oneTimeMode, 'one_time_expires_at': _oneTimeMode ? DateTime.now().toUtc().add(const Duration(days: 7)).toIso8601String() : null, ...payload,
        });
        setState(() => _oneTimeMode = false);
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
        if (kIsWeb) {
          // The browser recorder owns its Blob URL; path_provider is not implemented on Web.
          _recordPath = null;
          await _recorder.start(const RecordConfig(encoder: AudioEncoder.opus, bitRate: 96000, sampleRate: 48000));
        } else {
          final directory = await getTemporaryDirectory();
          _recordPath = '${directory.path}/nali_voice_${DateTime.now().microsecondsSinceEpoch}.m4a';
          await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 96000, sampleRate: 44100), path: _recordPath!);
        }
        await _amplitudeSubscription?.cancel();
        _waveSamples.clear();
        _amplitudeSubscription = _recorder.onAmplitudeChanged(const Duration(milliseconds: 90)).listen((amplitude) {
          if (!mounted || !_recording) return;
          final normalized = ((amplitude.current + 60) / 60).clamp(0.06, 1.0).toDouble();
          setState(() { _waveSamples.add(normalized); if (_waveSamples.length > 48) _waveSamples.removeAt(0); });
        });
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
    await _amplitudeSubscription?.cancel();
    _recordStopwatch.stop();
    setState(() { _recording = false; _sending = true; });
    try {
      final path = await _recorder.stop();
      final uid = _db.auth.currentUser?.id;
      if (path == null || uid == null) return;
      late final Uint8List voiceBytes;
      if (kIsWeb) {
        final response = await http.get(Uri.parse(path));
        if (response.statusCode != 200) throw Exception('No se pudo recuperar el audio grabado en el navegador.');
        voiceBytes = response.bodyBytes;
      } else {
        final file = File(path);
        if (!await file.exists()) throw Exception('La grabación está vacía.');
        voiceBytes = await file.readAsBytes();
      }
      if (voiceBytes.length < 512) throw Exception('La grabación está vacía.');
      if (voiceBytes.length > 12 * 1024 * 1024) throw Exception('La nota de voz supera el límite de 12 MB.');
      final objectPath = 'chat/${widget.conversationId}/$uid/voice_${DateTime.now().microsecondsSinceEpoch}.nali';
      final epoch = await SocialE2eeService.instance.currentEpoch(widget.conversationId);
      final encryptedBytes = await SocialE2eeService.instance.encryptFile(widget.conversationId, voiceBytes);
      await _db.storage.from('social-media').uploadBinary(objectPath, encryptedBytes, fileOptions: const FileOptions(contentType: 'application/octet-stream', upsert: false));
      final encrypted = await SocialE2eeService.instance.encryptPayload(widget.conversationId, {'body': 'Nota de voz', 'message_type': 'voice', 'media_url': objectPath, 'file_epoch': epoch, 'file_ext': kIsWeb ? 'webm' : 'm4a'});
      await _db.from('messages').insert({'conversation_id': widget.conversationId, 'sender_id': uid, 'body': '🔒 Nota de voz cifrada', 'message_type': 'encrypted', 'media_object_path': objectPath, 'one_time': _oneTimeMode, 'one_time_expires_at': _oneTimeMode ? DateTime.now().toUtc().add(const Duration(days: 7)).toIso8601String() : null, ...encrypted});
      unawaited(_sendMessagePush(widget.conversationId));
      setState(() => _oneTimeMode = false);
      await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar la nota de voz: $e'))); }
    finally { if (mounted) setState(() => _sending = false); }
  }

  Future<void> _openOneTimeMessage(Map<String, dynamic> message) async {
    final id = message['id'];
    if (id == null) return;
    String? ephemeralLocalPath;
    try {
      await _db.rpc('nali_claim_one_time_message', params: {'p_message_id': id});
      final copy = Map<String, dynamic>.from(message);
      copy['one_time_preview'] = true;
      final path = (copy['media_url'] ?? copy['attachment_url'] ?? copy['media_object_path'] ?? '').toString();
      if (path.isNotEmpty && !path.startsWith('http')) {
        final encryptedBytes = await _db.storage.from('social-media').download(path);
        final epoch = (copy['file_epoch'] ?? copy['encryption_key_version'] ?? 0) as num;
        final clear = await SocialE2eeService.instance.decryptFile(widget.conversationId, epoch.toInt(), encryptedBytes);
        final temp = await getTemporaryDirectory();
        final ext = (copy['file_ext'] ?? 'bin').toString();
        final local = File('${temp.path}/nali_once_${copy['id']}.$ext');
        await local.writeAsBytes(clear, flush: true);
        ephemeralLocalPath = local.path;
        copy['local_media_path'] = local.path;
        if (copy['message_type'] == 'voice') copy['resolved_media_url'] = local.path;
      }
      if (!mounted) return;
      await showDialog<void>(context: context, barrierDismissible: false, builder: (ctx) => Dialog(
        backgroundColor: const Color(0xff15161c),
        child: Padding(padding: const EdgeInsets.all(16), child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Row(children: [Icon(Icons.visibility_outlined, color: Colors.white70), SizedBox(width: 8), Text('Visualización única', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700))]),
          const SizedBox(height: 14),
          _messageContent(copy),
          const SizedBox(height: 12),
          const Text('Este contenido se eliminará al cerrar.', style: TextStyle(color: Colors.white54, fontSize: 11)),
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar'))),
        ])),
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Este mensaje ya no está disponible: $e')));
    } finally {
      if (ephemeralLocalPath != null) { try { await File(ephemeralLocalPath!).delete(); } catch (_) {} }
      try { await _db.rpc('nali_finish_one_time_message', params: {'p_message_id': id}); } catch (_) {}
      await _load();
    }
  }

  Future<void> _downloadAndOpenMessage(Map<String, dynamic> message) async {
    try {
      final localPath = message['local_media_path']?.toString();
      File file;
      if (localPath != null && await File(localPath).exists()) {
        final docs = await getApplicationDocumentsDirectory();
        final folder = Directory('${docs.path}/Nali/Received');
        await folder.create(recursive: true);
        final name = (message['file_name'] ?? 'nali_file_${message['id']}').toString().replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
        file = await File(localPath).copy('${folder.path}/$name');
      } else {
        final path = (message['media_url'] ?? message['attachment_url'] ?? message['media_object_path'] ?? '').toString();
        file = await SocialDownloadService.instance.downloadStorageObject(path, fileName: message['file_name']?.toString());
      }
      await SocialDownloadService.instance.openDownloadedFile(file);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo descargar el archivo: $e')));
    }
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
            child: SafeArea(child: Row(mainAxisSize: MainAxisSize.min, children: [
              _ViewerAction(icon: Icons.forward_rounded, label: 'Reenviar', onTap: () {
                Navigator.pop(dialogContext);
                _forwardMessage(message);
              }),
              const SizedBox(width: 8),
              _ViewerAction(icon: Icons.close_rounded, label: 'Cerrar', onTap: () => Navigator.pop(dialogContext)),
            ])),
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

  String _replyPreview(String id) {
    for (final m in _messages) {
      if (m['id']?.toString() == id) return '↪ ${m['one_time_locked'] == true ? 'Mensaje de una vista' : (m['body'] ?? 'Mensaje')}';
    }
    return '↪ Mensaje no disponible';
  }

  Widget _messageContent(Map<String, dynamic> message) {
    final type = message['message_type']?.toString() ?? 'text';
    final media = (message['signed_media_url'] ?? message['media_url'] ?? '').toString();

    if (type == 'system') return Text((message['body'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54, fontSize: 11, fontStyle: FontStyle.italic));

    if (type == 'gif' && media.isNotEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: message['local_media_path'] != null
              ? Image.file(File(message['local_media_path'].toString()), width: 220, height: 180, fit: BoxFit.cover)
              : Image.network(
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
          if (message['local_media_path'] != null && message['one_time_preview'] != true) Align(alignment: Alignment.centerRight, child: IconButton(tooltip: 'Descargar GIF', onPressed: () => _downloadAndOpenMessage(message), icon: const Icon(Icons.download_rounded, color: Colors.white70, size: 19))),
        ],
      );
    }


    if (type == 'voice') {
      final url = message['resolved_media_url']?.toString();
      return SizedBox(
        width: 204,
        child: StreamBuilder<Duration>(
          stream: _voicePlayer.onDurationChanged,
          initialData: Duration.zero,
          builder: (context, durationSnapshot) => StreamBuilder<Duration>(
            stream: _voicePlayer.onPositionChanged,
            initialData: Duration.zero,
            builder: (context, positionSnapshot) {
              final duration = durationSnapshot.data ?? Duration.zero;
              final position = positionSnapshot.data ?? Duration.zero;
              final max = duration.inMilliseconds.toDouble().clamp(1.0, double.infinity).toDouble();
              return Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                  onPressed: url == null ? null : () async {
                    if (_voicePlayer.state == PlayerState.playing) {
                      await _voicePlayer.pause();
                    } else if (url.startsWith('/')) {
                      await _voicePlayer.play(DeviceFileSource(url));
                    } else {
                      await _voicePlayer.play(UrlSource(url));
                    }
                  },
                  icon: const Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 29),
                ),
                const SizedBox(width: 7),
                Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Nota de voz', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 2.5, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                    ),
                    child: Slider(
                      value: position.inMilliseconds.toDouble().clamp(0.0, max).toDouble(),
                      max: max,
                      onChanged: duration == Duration.zero ? null : (value) => _voicePlayer.seek(Duration(milliseconds: value.round())),
                      activeColor: const Color(0xffff8298), inactiveColor: Colors.white24,
                    ),
                  ),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Text(_formatAudioTime(position), style: const TextStyle(color: Colors.white60, fontSize: 9)),
                    Text(_formatAudioTime(duration), style: const TextStyle(color: Colors.white60, fontSize: 9)),
                  ]),
                ])),
              ]);
            },
          ),
        ),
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
        Flexible(child: Text((message['file_name'] ?? message['body'] ?? 'Archivo').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white))),
        if (message['one_time_preview'] != true) IconButton(tooltip: 'Descargar y abrir', onPressed: () => _downloadAndOpenMessage(message), icon: const Icon(Icons.download_rounded, color: Colors.white70)),
      ]);
    }

    return Text((message['body'] ?? '').toString(), style: TextStyle(color: Colors.white, fontSize: _chatFontSize));
  }

  @override
  Widget build(BuildContext context) {
    final uid = _db.auth.currentUser?.id;
    return Scaffold(
      backgroundColor: Color(_chatColor),
      appBar: AppBar(
        backgroundColor: const Color(0xff101116),
        foregroundColor: Colors.white,
        elevation: 0,
        titleSpacing: 0,
        title: Row(children: [
          GestureDetector(onTap: _openChatInfo, child: _chatAvatar(radius: 18)),
          const SizedBox(width: 10),
          Expanded(child: InkWell(onTap: _openChatInfo, child: Text(_displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)))),
        ]),
        actions: [
          if (!_isGroup) IconButton(tooltip: 'Llamada de voz', onPressed: () => _startPrivateCall(video: false), icon: const Icon(Icons.call_outlined)),
          if (!_isGroup) IconButton(tooltip: 'Videollamada', onPressed: () => _startPrivateCall(video: true), icon: const Icon(Icons.videocam_outlined)),
          if (_isGroup) IconButton(onPressed: _manageGroupMembers, tooltip: 'Integrantes', icon: const Icon(Icons.group_outlined)),
          IconButton(
            tooltip: 'Más opciones',
            icon: const Icon(Icons.more_horiz_rounded),
            onPressed: _showChatActions,
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          color: Color(_chatColor),
          image: _wallpaperUrl == null || _wallpaperUrl!.isEmpty ? null : DecorationImage(
            image: NetworkImage(_wallpaperUrl!), fit: BoxFit.cover,
            colorFilter: ColorFilter.mode(Colors.black.withOpacity(.30), BlendMode.darken),
          ),
        ),
        child: Column(children: [
        if (_searching) Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: TextField(controller: _messageSearch, autofocus: true,
            style: const TextStyle(color: Colors.white),
            onChanged: (v) => setState(() => _messageQuery = v.trim().toLowerCase()),
            decoration: InputDecoration(hintText: 'Buscar en el chat', hintStyle: const TextStyle(color: Colors.white54),
              prefixIcon: const Icon(Icons.search, color: Colors.white70),
              suffixIcon: IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () {
                _messageSearch.clear(); setState(() { _searching = false; _messageQuery = ''; });
              }))),
        ),
        if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!, style: const TextStyle(color: Colors.redAccent))),
        Expanded(
          child: ListView.builder(
            controller: _messageScroll,
            reverse: false,
            padding: const EdgeInsets.all(12),
            itemCount: _messages.where((m) => _messageQuery.isEmpty || (m['body'] ?? '').toString().toLowerCase().contains(_messageQuery)).length,
            itemBuilder: (_, i) {
              final m = _messages.where((m) => _messageQuery.isEmpty || (m['body'] ?? '').toString().toLowerCase().contains(_messageQuery)).elementAt(i);
              final mine = m['sender_id'] == uid;
              return GestureDetector(
                onLongPress: () => _messageMenu(m),
                child: Align(
                alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.all(10),
                  constraints: const BoxConstraints(maxWidth: 300),
                  decoration: BoxDecoration(
                    color: mine ? Color(_bubbleColor) : Colors.white12,
                    borderRadius: BorderRadius.circular(_bubbleStyle == 'pill' ? 28 : _bubbleStyle == 'soft' ? 10 : 18),
                    border: _bubbleStyle == 'outline' ? Border.all(color: mine ? Color(_bubbleColor) : Colors.white38, width: 1.2) : null,
                  ),
                  child: DefaultTextStyle(style: TextStyle(fontFamily: switch (_chatFontFamily) {'Nothing' => 'Nothing','Clamofte' => 'Clamofte','Rogbold' => 'Rogbold','Alkia' => 'Alkia',_ => null}, color: Colors.white, fontSize: _chatFontSize), child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    if (m['encryption_version'] == null && m['message_type'] != 'system') const Text('Mensaje antiguo · sin cifrado E2EE', style: TextStyle(color: Colors.orangeAccent, fontSize: 9)),
                    if (m['one_time_locked'] == true)
                      InkWell(onTap: () => _openOneTimeMessage(m), child: const Padding(padding: EdgeInsets.all(10), child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.visibility_outlined, color: Colors.white), SizedBox(width: 8), Text('Ver una vez', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600))])))
                    else ...[
                      if (m['reply_to_id'] != null) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(_replyPreview(m['reply_to_id'].toString()), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 12))),
                      if (m['forwarded'] == true || m['forwarded_label'] == 'Reenvío')
                        const Padding(
                          padding: EdgeInsets.only(bottom: 5),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.forward_rounded, size: 13, color: Colors.white60),
                            SizedBox(width: 4),
                            Text('Reenvío', style: TextStyle(color: Colors.white60, fontSize: 10, fontWeight: FontWeight.w600)),
                          ]),
                        ),
                      _messageContent(m),
                      if (_reactions[m['id'].toString()]?.isNotEmpty ?? false)
                        Padding(padding: const EdgeInsets.only(top: 4), child: Text(
                          _reactions[m['id'].toString()]!.values.join(' '), style: const TextStyle(fontSize: 15))),
                    ],
                  ])),
                ),
              ));
            },
          ),
        ),
        if (_peerTyping) Padding(padding: const EdgeInsets.only(left: 18, right: 18, bottom: 3), child: Align(alignment: Alignment.centerLeft, child: _peerTypingAssetUrl != null ? Image.network(_peerTypingAssetUrl!, height: 30, width: 54, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Text(_typingStyle, style: const TextStyle(color: Colors.white60))) : Text(_typingStyle, style: const TextStyle(color: Colors.white60, fontSize: 17)))),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 8, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_reply != null) Row(children: [
                const Icon(Icons.reply, color: Colors.white70),
                Expanded(child: Text('Respondiendo: ${_reply!['body'] ?? 'Mensaje'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70))),
                IconButton(onPressed: () => setState(() => _reply = null), icon: const Icon(Icons.close, color: Colors.white70)),
              ]),
              if (_recording)
                Container(
                  margin: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xff263b3a).withOpacity(.96),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: Colors.white.withOpacity(.08)),
                    boxShadow: [BoxShadow(color: Colors.black.withOpacity(.18), blurRadius: 18, offset: const Offset(0, 7))],
                  ),
                  child: Row(children: [
                    const Icon(Icons.graphic_eq_rounded, color: Colors.redAccent),
                    const SizedBox(width: 8),
                    Expanded(child: SizedBox(height: 28, child: CustomPaint(painter: _VoiceWavePainter(List<double>.from(_waveSamples))))),
                    const SizedBox(width: 8),
                    Text('${_recordElapsed.inMinutes.toString().padLeft(2, '0')}:${(_recordElapsed.inSeconds % 60).toString().padLeft(2, '0')}', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                  ]),
                ),
              Container(
                margin: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xff294440).withOpacity(.98),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: Colors.white.withOpacity(.07)),
                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(.22), blurRadius: 20, offset: const Offset(0, 7))],
                ),
                child: Row(children: [
              IconButton(
                onPressed: _sending || _recording ? null : _takeChatPhoto,
                tooltip: 'Tomar foto',
                icon: const Icon(Icons.camera_alt_outlined, color: Colors.white70),
              ),
              Expanded(
                child: TextField(
                  controller: _text,
                  onChanged: _onChatTextChanged,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: _recording ? 'Grabando nota de voz…' : 'Enviar mensaje…',
                    hintStyle: const TextStyle(color: Colors.white38),
                    filled: true,
                    fillColor: Colors.white10,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  ),
                ),
              ),
              IconButton(onPressed: _sending ? null : _toggleVoiceRecording, tooltip: 'Grabar voz',
                icon: Icon(_recording ? Icons.stop_circle : Icons.mic_none_rounded, color: _recording ? Colors.redAccent : Colors.white70)),
              IconButton(onPressed: _sending || _recording ? null : () => _sendMedia(false), tooltip: 'Imagen',
                icon: const Icon(Icons.image_outlined, color: Colors.white70)),
              IconButton(onPressed: _sending || _recording ? null : _showAttachmentMenu, tooltip: 'Stickers y adjuntos',
                icon: const Icon(Icons.add_circle_outline, color: Colors.white70)),
              IconButton(onPressed: _sending || _recording ? null : _send, tooltip: 'Enviar',
                icon: const Icon(Icons.send_rounded, color: Colors.white70)),
              ]),
              ),
            ]),
          ),
        ),
      ]),
      ),
    );
  }
}

class _SocialStoryDecorations extends StatelessWidget {
  final String background;
  const _SocialStoryDecorations({required this.background});
  @override
  Widget build(BuildContext context) {
    Map<String, dynamic> meta = {};
    try { final decoded = jsonDecode(background); if (decoded is Map) meta = Map<String, dynamic>.from(decoded); } catch (_) { return const SizedBox.shrink(); }
    final raw = meta['stickers'];
    final sticker = raw is List ? raw.whereType<String>().firstWhere((s) => s.isNotEmpty, orElse: () => '') : '';
    final strokes = raw is List ? raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).where((m) => m['points'] is List).toList() : <Map<String, dynamic>>[];
    return IgnorePointer(child: Stack(children: [
      Positioned.fill(child: CustomPaint(painter: _PublishedStoryDrawingPainter(strokes))),
      if (sticker.isNotEmpty) Positioned(right: 18, top: 78, child: Text(sticker, style: const TextStyle(fontSize: 42))),
    ]));
  }
}

class _PublishedStoryDrawingPainter extends CustomPainter {
  final List<Map<String, dynamic>> strokes;
  _PublishedStoryDrawingPainter(this.strokes);
  @override
  void paint(Canvas canvas, Size size) {
    const source = 390.0;
    final sx = size.width / source; final sy = size.height / source;
    for (final stroke in strokes) {
      final raw = stroke['points']; if (raw is! List) continue;
      final points = raw.whereType<List>().where((p) => p.length >= 2).map((p) => Offset((p[0] as num).toDouble() * sx, (p[1] as num).toDouble() * sy)).toList();
      if (points.isEmpty) continue;
      final paint = Paint()..color = Color((stroke['color'] as num?)?.toInt() ?? 0xffb9a7ff)..strokeWidth = ((stroke['width'] as num?)?.toDouble() ?? 4) * ((sx + sy) / 2)..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
      for (var i = 1; i < points.length; i++) canvas.drawLine(points[i - 1], points[i], paint);
    }
  }
  @override
  bool shouldRepaint(covariant _PublishedStoryDrawingPainter oldDelegate) => true;
}

class _SocialStorySongPill extends StatelessWidget {
  final String background;
  const _SocialStorySongPill({required this.background});
  @override
  Widget build(BuildContext context) {
    try {
      final meta = Map<String, dynamic>.from(jsonDecode(background) as Map);
      final title = (meta['song'] ?? '').toString();
      if (title.isEmpty) return const SizedBox.shrink();
      final lrc = (meta['lyrics_lrc'] ?? '').toString();
      final lyric = lrc.split(RegExp(r'\r?\n')).where((line) => RegExp(r'^\[\d+:\d+').hasMatch(line)).map((line) => line.replaceFirst(RegExp(r'^\[[^]]+\]'), '').trim()).firstWhere((line) => line.isNotEmpty, orElse: () => '');
      return Align(alignment: Alignment.topCenter, child: Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9), decoration: BoxDecoration(color: Colors.black.withOpacity(.68), borderRadius: BorderRadius.circular(16)), child: Column(mainAxisSize: MainAxisSize.min, children: [Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.music_note, color: Colors.white, size: 18), const SizedBox(width: 7), Flexible(child: Text('$title · ${(meta['artist'] ?? '').toString()}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)))]), if (lyric.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(lyric, maxLines: 2, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 11)))])));
    } catch (_) { return const SizedBox.shrink(); }
  }
}

class _SocialThoughtViewer extends StatefulWidget {
  final Map<String, dynamic> story;
  const _SocialThoughtViewer({required this.story});
  @override
  State<_SocialThoughtViewer> createState() => _SocialThoughtViewerState();
}

class _SocialThoughtViewerState extends State<_SocialThoughtViewer> {
  Timer? _ticker;
  DateTime _opened = DateTime.now();
  Map<String, dynamic> _meta = {};
  List<(Duration, String)> _lines = [];
  int _active = -1;
  @override
  void initState() {
    super.initState();
    try {
      final raw = jsonDecode((widget.story['background'] ?? '{}').toString());
      if (raw is Map) _meta = Map<String, dynamic>.from(raw);
    } catch (_) {}
    final lrc = (_meta['lyrics_lrc'] ?? '').toString();
    final pattern = RegExp(r'^\[(\d+):(\d+)(?:\.(\d+))?\](.*)$');
    for (final line in lrc.split(RegExp(r'\r?\n'))) {
      final match = pattern.firstMatch(line.trim());
      if (match == null) continue;
      final fraction = (match.group(3) ?? '0').padRight(3, '0').substring(0, 3);
      final time = Duration(minutes: int.parse(match.group(1)!), seconds: int.parse(match.group(2)!), milliseconds: int.parse(fraction));
      final text = match.group(4)?.trim() ?? '';
      if (text.isNotEmpty) _lines.add((time, text));
    }
    _ticker = Timer.periodic(const Duration(milliseconds: 120), (_) => _updateLyric());
    _updateLyric();
  }
  void _updateLyric() {
    final base = (_meta['song_position_ms'] as num?)?.toInt() ?? 0;
    final elapsed = DateTime.now().difference(_opened).inMilliseconds;
    final position = Duration(milliseconds: base + elapsed);
    var next = -1;
    for (var i = 0; i < _lines.length; i++) { if (_lines[i].$1 <= position) next = i; else break; }
    if (mounted && next != _active) setState(() => _active = next);
  }
  @override
  void dispose() { _ticker?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final title = (_meta['song'] ?? '').toString();
    final artist = (_meta['artist'] ?? '').toString();
    final noteColor = Color((_meta['thought_background'] as num?)?.toInt() ?? 0xff30343d);
    return Container(width: 320, padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: noteColor, borderRadius: BorderRadius.circular(24)), child: Column(mainAxisSize: MainAxisSize.min, children: [
      if ((_meta['cover'] ?? '').toString().isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 12), child: ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.network(_meta['cover'].toString(), width: 108, height: 108, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.graphic_eq_rounded, color: Color(0xffc7b6ff), size: 34)))) else const Icon(Icons.graphic_eq_rounded, color: Color(0xffc7b6ff), size: 34),
      Text((widget.story['caption'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
      if (title.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('$title · $artist', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 12))),
      if (_lines.isNotEmpty) ...[
        const SizedBox(height: 20),
        AnimatedSwitcher(duration: const Duration(milliseconds: 280), transitionBuilder: (child, animation) => FadeTransition(opacity: animation, child: SlideTransition(position: Tween<Offset>(begin: const Offset(0, .25), end: Offset.zero).animate(animation), child: child)), child: Text(_active >= 0 ? _lines[_active].$2 : '♪', key: ValueKey(_active), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700, height: 1.25))),
        const SizedBox(height: 10),
        Text(_active >= 0 && _active + 1 < _lines.length ? _lines[_active + 1].$2 : ' ', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white38, fontSize: 14)),
      ] else const Padding(padding: EdgeInsets.only(top: 18), child: Text('Pensamiento musical', style: TextStyle(color: Colors.white54))),
    ]));
  }
}


class _ViewerAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ViewerAction({required this.icon, required this.label, required this.onTap});
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white.withOpacity(.13),
    shape: const StadiumBorder(),
    child: InkWell(
      onTap: onTap,
      customBorder: const StadiumBorder(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: Colors.white, size: 19),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
        ]),
      ),
    ),
  );
}

class _VoiceWavePainter extends CustomPainter {
  final List<double> samples;
  _VoiceWavePainter(this.samples);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xffff7f91)..strokeWidth = 3..strokeCap = StrokeCap.round;
    if (samples.isEmpty) {
      canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2), paint..color = Colors.white24);
      return;
    }
    final step = size.width / samples.length;
    for (var i = 0; i < samples.length; i++) {
      final h = (samples[i] * size.height * .9).clamp(3.0, size.height);
      final x = (i + .5) * step;
      canvas.drawLine(Offset(x, (size.height - h) / 2), Offset(x, (size.height + h) / 2), paint);
    }
  }
  @override
  bool shouldRepaint(covariant _VoiceWavePainter oldDelegate) => true;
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
    return SizedBox(
      width: widget.expanded ? double.infinity : 240,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() {
            if (controller.value.isPlaying) {
              controller.pause();
            } else {
              controller.play();
            }
          });
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: AspectRatio(
            aspectRatio: controller.value.aspectRatio,
            child: Stack(fit: StackFit.expand, children: [
              VideoPlayer(controller),
              if (!controller.value.isPlaying)
                Center(child: Container(
                  width: 54, height: 54,
                  decoration: BoxDecoration(color: Colors.black.withOpacity(.48), shape: BoxShape.circle, border: Border.all(color: Colors.white24)),
                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34),
                )),
            ]),
          ),
        ),
      ),
    );
  }
}
