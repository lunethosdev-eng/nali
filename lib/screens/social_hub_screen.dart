import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Flutter entry point for Nali's existing friends, messaging and stories tables.
/// All reads/writes are user-scoped and rely on the project's RLS policies.
class SocialHubScreen extends StatefulWidget {
  const SocialHubScreen({super.key});
  @override
  State<SocialHubScreen> createState() => _SocialHubScreenState();
}

class _SocialHubScreenState extends State<SocialHubScreen> with SingleTickerProviderStateMixin {
  final _db = Supabase.instance.client;
  late final TabController _tabs = TabController(length: 3, vsync: this);
  final _search = TextEditingController();
  bool _busy = false;
  List<Map<String, dynamic>> _friends = [];
  List<Map<String, dynamic>> _requests = [];
  List<Map<String, dynamic>> _stories = [];
  List<Map<String, dynamic>> _chats = [];
  String? _error;
  String? get _uid => _db.auth.currentUser?.id;

  @override
  void initState() { super.initState(); _loadAll(); }
  @override
  void dispose() { _tabs.dispose(); _search.dispose(); super.dispose(); }

  Future<void> _loadAll() async {
    if (_uid == null) { setState(() => _error = 'Inicia sesión para usar las funciones sociales.'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      final uid = _uid!;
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
      if (conversationIds.isNotEmpty) {
        final convs = await _db.from('conversations').select('id,title,is_group,created_at').inFilter('id', conversationIds);
        for (final conv in convs) {
          final last = await _db.from('messages').select('body,created_at,sender_id').eq('conversation_id', conv['id']).order('created_at', ascending: false).limit(1);
          chatRows.add({...Map<String, dynamic>.from(conv), 'last_message': last.isEmpty ? null : last.first});
        }
      }
      final stories = await _db.from('stories').select('id,user_id,media_url,media_type,caption,background,expires_at,created_at,audience').gt('expires_at', DateTime.now().toUtc().toIso8601String()).order('created_at', ascending: false).limit(80);
      if (!mounted) return;
      setState(() {
        _friends = accepted.map((e) => {...e, 'profile': e['profile']}).toList();
        _requests = incoming.map((e) => {...e, 'profile': e['profile']}).toList();
        _stories = stories.map((e) => Map<String, dynamic>.from(e)).toList();
        _chats = chatRows;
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
      // Reuse an existing one-to-one conversation instead of creating a new
      // empty thread every time the friend row is opened.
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
      await Navigator.push(context, MaterialPageRoute(builder: (_) => _SocialChatScreen(conversationId: conversationId!, title: '@${friend['profile']['username']}')));
      await _loadAll();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo abrir el chat: $e'))); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff0b0b0e),
    appBar: AppBar(backgroundColor: const Color(0xff0b0b0e), foregroundColor: Colors.white, title: const Text('Nali Social'), actions: [IconButton(onPressed: _busy ? null : _loadAll, icon: const Icon(Icons.refresh_rounded))], bottom: TabBar(controller: _tabs, indicatorColor: const Color(0xffe8a0c0), labelColor: Colors.white, unselectedLabelColor: Colors.white54, tabs: const [Tab(icon: Icon(Icons.people_alt_outlined), text: 'Amigos'), Tab(icon: Icon(Icons.chat_bubble_outline), text: 'Chats'), Tab(icon: Icon(Icons.circle_outlined), text: 'Historias')])),
    body: _error != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: const TextStyle(color: Colors.white70), textAlign: TextAlign.center))) : Stack(children: [TabBarView(controller: _tabs, children: [_friendsTab(), _chatsTab(), _storiesTab()]), if (_busy) const LinearProgressIndicator(minHeight: 2, color: Color(0xffe8a0c0), backgroundColor: Colors.transparent)]),
  );

  Widget _friendsTab() => ListView(padding: const EdgeInsets.all(16), children: [
    Row(children: [Expanded(child: TextField(controller: _search, style: const TextStyle(color: Colors.white), decoration: InputDecoration(hintText: 'Buscar por nombre de usuario', hintStyle: const TextStyle(color: Colors.white38), prefixIcon: const Icon(Icons.search, color: Colors.white54), filled: true, fillColor: Colors.white10, border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none)))), const SizedBox(width: 8), IconButton.filled(onPressed: _busy ? null : _findAndRequest, icon: const Icon(Icons.person_add_alt_1))]),
    if (_requests.isNotEmpty) ...[const SizedBox(height: 22), const Text('Solicitudes recibidas', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)), for (final r in _requests) _profileTile(r['profile'], trailing: Row(mainAxisSize: MainAxisSize.min, children: [IconButton(onPressed: () => _respond(r, true), icon: const Icon(Icons.check_circle, color: Colors.greenAccent)), IconButton(onPressed: () => _respond(r, false), icon: const Icon(Icons.close, color: Colors.white54))]))],
    const SizedBox(height: 22), Text('Amigos · ${_friends.length}', style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
    if (_friends.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Todavía no tienes amigos agregados.', style: TextStyle(color: Colors.white54))),
    for (final f in _friends) _profileTile(f['profile'], trailing: IconButton(onPressed: () => _openChat(f), icon: const Icon(Icons.chat_bubble_outline, color: Colors.white70))),
  ]);

  Widget _chatsTab() => ListView(padding: const EdgeInsets.all(16), children: [if (_chats.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Tus conversaciones aparecerán aquí.', style: TextStyle(color: Colors.white54))), for (final c in _chats) ListTile(leading: CircleAvatar(backgroundColor: Colors.white12, child: Icon(c['is_group'] == true ? Icons.groups : Icons.person, color: Colors.white70)), title: Text((c['title'] ?? (c['is_group'] == true ? 'Grupo' : 'Conversación')).toString(), style: const TextStyle(color: Colors.white)), subtitle: Text((c['last_message']?['body'] ?? 'Sin mensajes').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54)), trailing: const Icon(Icons.chevron_right, color: Colors.white38), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _SocialChatScreen(conversationId: c['id'].toString(), title: (c['title'] ?? 'Chat').toString()))).then((_) => _loadAll()))]);

  Widget _storiesTab() => ListView(padding: const EdgeInsets.all(16), children: [Row(children: [const Expanded(child: Text('Historias recientes', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700))), FilledButton.icon(onPressed: _createTextStory, icon: const Icon(Icons.add), label: const Text('Crear'))]), const SizedBox(height: 8), if (_stories.isEmpty) const Text('No hay historias disponibles ahora.', style: TextStyle(color: Colors.white54)), for (final s in _stories) Card(color: Colors.white10, child: ListTile(leading: CircleAvatar(backgroundColor: Colors.white12, child: Icon(s['media_type'] == 'video' ? Icons.play_arrow : Icons.photo, color: Colors.white70)), title: Text((s['caption'] ?? 'Historia').toString(), style: const TextStyle(color: Colors.white)), subtitle: Text('Audiencia: ${s['audience']} · ${s['media_type']}', style: const TextStyle(color: Colors.white54)), onTap: () => _showStory(s))) ]);

  Future<void> _createTextStory() async {
    final controller = TextEditingController();
    String audience = 'friends';
    final value = await showDialog<Map<String, String>>(context: context, builder: (dialogContext) => StatefulBuilder(builder: (context, refresh) => AlertDialog(backgroundColor: const Color(0xff1b1b22), title: const Text('Nueva historia', style: TextStyle(color: Colors.white)), content: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: controller, maxLength: 400, maxLines: 4, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(hintText: '¿Qué quieres compartir?', hintStyle: TextStyle(color: Colors.white38))), const SizedBox(height: 8), DropdownButtonFormField<String>(value: audience, dropdownColor: const Color(0xff25252d), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Quién puede verla', labelStyle: TextStyle(color: Colors.white60)), items: const [DropdownMenuItem(value: 'friends', child: Text('Amigos')), DropdownMenuItem(value: 'public', child: Text('Pública'))], onChanged: (v) => refresh(() => audience = v ?? 'friends'))]), actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')), FilledButton(onPressed: () { final text = controller.text.trim(); if (text.isNotEmpty) Navigator.pop(dialogContext, {'text': text, 'audience': audience}); }, child: const Text('Publicar'))])));
    controller.dispose();
    if (value == null || _uid == null) return;
    try {
      await _db.from('stories').insert({'user_id': _uid, 'media_url': '', 'media_type': 'text', 'caption': value['text'], 'background': value['text'], 'audience': value['audience']});
      await _loadAll();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo publicar la historia: $e'))); }
  }

  Widget _profileTile(dynamic profile, {Widget? trailing}) => ListTile(leading: CircleAvatar(backgroundColor: Colors.white12, backgroundImage: (profile['avatar_url'] is String && (profile['avatar_url'] as String).isNotEmpty) ? NetworkImage(profile['avatar_url']) : null, child: profile['avatar_url'] == null ? const Icon(Icons.person, color: Colors.white70) : null), title: Text((profile['display_name'] ?? profile['username'] ?? 'Usuario').toString(), style: const TextStyle(color: Colors.white)), subtitle: Text('@${profile['username'] ?? 'usuario'}', style: const TextStyle(color: Colors.white54)), trailing: trailing);

  void _showStory(Map<String, dynamic> story) { showDialog(context: context, builder: (dialogContext) => Dialog(backgroundColor: const Color(0xff17171d), child: Padding(padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [Text((story['caption'] ?? 'Historia').toString(), style: const TextStyle(color: Colors.white, fontSize: 18)), const SizedBox(height: 12), if (story['media_type'] == 'text') Text((story['background'] ?? '').toString(), style: const TextStyle(color: Colors.white70)) else SelectableText((story['media_url'] ?? '').toString(), style: const TextStyle(color: Colors.white54)), const SizedBox(height: 14), Wrap(spacing: 8, children: ['❤️','😂','🔥','👏'].map((emoji) => ActionChip(label: Text(emoji), onPressed: () async { try { await _db.from('story_reactions').insert({'story_id': story['id'], 'user_id': _uid, 'emoji': emoji}); if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reacción enviada.'))); } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo reaccionar: $e'))); } if (dialogContext.mounted) Navigator.pop(dialogContext); })).toList()), const SizedBox(height: 8), Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cerrar')))]))); }
}

class _SocialChatScreen extends StatefulWidget {
  final String conversationId; final String title;
  const _SocialChatScreen({required this.conversationId, required this.title});
  @override State<_SocialChatScreen> createState() => _SocialChatScreenState();
}
class _SocialChatScreenState extends State<_SocialChatScreen> {
  final _db = Supabase.instance.client; final _text = TextEditingController();
  List<Map<String, dynamic>> _messages = []; bool _sending = false; String? _error;
  @override void initState() { super.initState(); _load(); }
  @override void dispose() { _text.dispose(); super.dispose(); }
  Future<void> _load() async { try { final rows = await _db.from('messages').select('id,sender_id,body,created_at,message_type,media_url').eq('conversation_id', widget.conversationId).isFilter('deleted_at', null).order('created_at'); if (mounted) setState(() { _messages = rows.map((e) => Map<String, dynamic>.from(e)).toList(); _error = null; }); } catch (e) { if (mounted) setState(() => _error = '$e'); } }
  Future<void> _send() async { final body = _text.text.trim(); final uid = _db.auth.currentUser?.id; if (body.isEmpty || uid == null || _sending) return; setState(() => _sending = true); try { await _db.from('messages').insert({'conversation_id': widget.conversationId, 'sender_id': uid, 'body': body, 'message_type': 'text'}); _text.clear(); await _load(); } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar: $e'))); } finally { if (mounted) setState(() => _sending = false); } }
  @override Widget build(BuildContext context) { final uid = _db.auth.currentUser?.id; return Scaffold(backgroundColor: const Color(0xff0b0b0e), appBar: AppBar(backgroundColor: const Color(0xff0b0b0e), foregroundColor: Colors.white, title: Text(widget.title), actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]), body: Column(children: [if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!, style: const TextStyle(color: Colors.redAccent))), Expanded(child: ListView.builder(padding: const EdgeInsets.all(12), itemCount: _messages.length, itemBuilder: (_, i) { final m = _messages[i]; final mine = m['sender_id'] == uid; return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, child: Container(margin: const EdgeInsets.symmetric(vertical: 4), padding: const EdgeInsets.all(12), constraints: const BoxConstraints(maxWidth: 300), decoration: BoxDecoration(color: mine ? const Color(0xff704f68) : Colors.white12, borderRadius: BorderRadius.circular(16)), child: Text((m['body'] ?? '').toString(), style: const TextStyle(color: Colors.white)))); })), SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 12), child: Row(children: [Expanded(child: TextField(controller: _text, style: const TextStyle(color: Colors.white), decoration: InputDecoration(hintText: 'Escribe un mensaje…', hintStyle: const TextStyle(color: Colors.white38), filled: true, fillColor: Colors.white10, border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none)))), const SizedBox(width: 8), IconButton.filled(onPressed: _sending ? null : _send, icon: const Icon(Icons.send_rounded))])))])); }
}
