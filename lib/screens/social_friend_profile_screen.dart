import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';

import '../services/social_e2ee_service.dart';

/// Private friend profile. The Multimedia tab is built only from image/video
/// messages in the existing one-to-one conversation, never from public posts.
class SocialFriendProfileScreen extends StatefulWidget {
  final Map<String, dynamic> profile;
  const SocialFriendProfileScreen({super.key, required this.profile});

  @override
  State<SocialFriendProfileScreen> createState() => _SocialFriendProfileScreenState();
}

class _SocialFriendProfileScreenState extends State<SocialFriendProfileScreen> {
  final _db = Supabase.instance.client;
  bool _loading = true;
  String? _error;
  String? _conversationId;
  List<Map<String, dynamic>> _media = [];
  final List<File> _temporaryFiles = [];

  String get _peerId => widget.profile['id'].toString();
  String? get _uid => _db.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    _loadSharedMedia();
  }

  @override
  void dispose() {
    for (final file in _temporaryFiles) {
      // The decrypted previews are temporary and are removed when this page closes.
      file.delete().catchError((_) => file);
    }
    super.dispose();
  }

  Future<String?> _findDirectConversation() async {
    final uid = _uid;
    if (uid == null) return null;
    final mine = await _db.from('conversation_members').select('conversation_id').eq('user_id', uid);
    for (final membership in mine) {
      final id = membership['conversation_id'].toString();
      final members = await _db.from('conversation_members').select('user_id').eq('conversation_id', id);
      final ids = members.map((m) => m['user_id'].toString()).toSet();
      if (ids.length == 2 && ids.contains(uid) && ids.contains(_peerId)) {
        final conversation = await _db.from('conversations').select('is_group').eq('id', id).maybeSingle();
        if (conversation?['is_group'] != true) return id;
      }
    }
    return null;
  }

  Future<void> _loadSharedMedia() async {
    if (_uid == null) {
      setState(() { _loading = false; _error = 'Inicia sesión para ver el contenido compartido.'; });
      return;
    }
    try {
      final conversationId = await _findDirectConversation();
      if (conversationId == null) {
        if (mounted) setState(() { _conversationId = null; _media = []; _loading = false; });
        return;
      }
      _conversationId = conversationId;
      await SocialE2eeService.instance.initializeConversation(conversationId);
      final rows = await _db.from('messages')
          .select('id,sender_id,body,created_at,message_type,media_url,attachment_url,encryption_version,encryption_key_version,encrypted_payload,sender_device_id,encryption_signature,one_time,opened_at,media_object_path,deleted_at')
          .eq('conversation_id', conversationId)
          .isFilter('deleted_at', null)
          .order('created_at', ascending: false)
          .limit(500);
      final items = <Map<String, dynamic>>[];
      for (final raw in rows) {
        var row = Map<String, dynamic>.from(raw);
        if (row['one_time'] == true) continue; // Disappearing media is not retained in the gallery.
        if (row['encryption_version'] != null) {
          try {
            row = await SocialE2eeService.instance.decryptPayload(conversationId, row);
          } catch (_) {
            continue; // Never expose an undecryptable encrypted attachment as a gallery item.
          }
        }
        final type = (row['message_type'] ?? '').toString().toLowerCase();
        if (type != 'image' && type != 'video') continue;
        final path = (row['media_url'] ?? row['attachment_url'] ?? row['media_object_path'] ?? '').toString();
        if (path.isEmpty) continue;
        if (row['encryption_version'] != null && !path.startsWith('http')) {
          try {
            final encrypted = await _db.storage.from('social-media').download(path);
            final epoch = ((row['file_epoch'] ?? row['encryption_key_version']) as num).toInt();
            final clear = await SocialE2eeService.instance.decryptFile(conversationId, epoch, encrypted);
            final dir = await getTemporaryDirectory();
            final ext = (row['file_ext'] ?? (type == 'video' ? 'mp4' : 'jpg')).toString();
            final file = File('${dir.path}/nali_shared_${row['id']}.$ext');
            await file.writeAsBytes(clear, flush: true);
            _temporaryFiles.add(file);
            row['local_media_path'] = file.path;
          } catch (_) { continue; }
        } else if (path.startsWith('http')) {
          row['resolved_media_url'] = path;
        } else {
          try {
            row['resolved_media_url'] = await _db.storage.from('social-media').createSignedUrl(path, 1800);
          } catch (_) { continue; }
        }
        items.add(row);
      }
      if (mounted) setState(() { _media = items; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = 'No se pudo cargar el contenido compartido: $e'; _loading = false; });
    }
  }

  void _openMedia(Map<String, dynamic> item) {
    final local = item['local_media_path']?.toString();
    final url = item['resolved_media_url']?.toString();
    final isVideo = item['message_type'] == 'video';
    Navigator.push(context, MaterialPageRoute(builder: (_) => _SharedMediaViewer(
      localPath: local, url: url, video: isVideo,
    )));
  }

  @override
  Widget build(BuildContext context) {
    final name = (widget.profile['display_name'] ?? widget.profile['username'] ?? 'Usuario').toString();
    final avatar = widget.profile['avatar_url']?.toString();
    return DefaultTabController(
      length: 1,
      child: Scaffold(
        backgroundColor: const Color(0xff08090c),
        appBar: AppBar(backgroundColor: const Color(0xff08090c), foregroundColor: Colors.white, title: Text(name)),
        body: Column(children: [
          const SizedBox(height: 22),
          CircleAvatar(radius: 48, backgroundColor: Colors.white12,
            backgroundImage: avatar != null && avatar.isNotEmpty ? NetworkImage(avatar) : null,
            child: avatar == null || avatar.isEmpty ? const Icon(Icons.person, color: Colors.white70, size: 42) : null),
          const SizedBox(height: 12),
          Text(name, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700)),
          if ((widget.profile['username'] ?? '').toString().isNotEmpty)
            Text('@${widget.profile['username']}', style: const TextStyle(color: Colors.white54)),
          if ((widget.profile['status_text'] ?? '').toString().trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 28), child: Text(widget.profile['status_text'].toString(), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70))),
          ],
          const SizedBox(height: 20),
          const TabBar(
            indicatorColor: Color(0xffc9c5ff),
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white54,
            tabs: [Tab(icon: Icon(Icons.photo_library_outlined), text: 'Multimedia compartida')],
          ),
          Expanded(child: TabBarView(children: [_buildMediaGrid()])),
        ]),
      ),
    );
  }

  Widget _buildMediaGrid() {
    if (_loading) return const Center(child: CircularProgressIndicator(color: Color(0xffc9c5ff)));
    if (_error != null) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: const TextStyle(color: Colors.white70), textAlign: TextAlign.center)));
    if (_conversationId == null || _media.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.photo_library_outlined, color: Colors.white30, size: 42),
        SizedBox(height: 12),
        Text('Todavía no han compartido fotos ni vídeos.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white54)),
        SizedBox(height: 5),
        Text('Los archivos enviados en su conversación aparecerán aquí.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 12)),
      ])));
    }
    return GridView.builder(
      padding: const EdgeInsets.all(2),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 2, mainAxisSpacing: 2),
      itemCount: _media.length,
      itemBuilder: (context, index) {
        final item = _media[index];
        final local = item['local_media_path']?.toString();
        final url = item['resolved_media_url']?.toString();
        final video = item['message_type'] == 'video';
        return GestureDetector(
          onTap: () => _openMedia(item),
          child: Stack(fit: StackFit.expand, children: [
            if (video)
              const ColoredBox(color: Color(0xff20222a), child: Center(child: Icon(Icons.videocam_outlined, color: Colors.white70, size: 34)))
            else if (local != null) Image.file(File(local), fit: BoxFit.cover)
            else if (url != null) Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xff20222a), child: Icon(Icons.broken_image_outlined, color: Colors.white54)))
            else const ColoredBox(color: Color(0xff20222a)),
            if (video) const Positioned(right: 6, top: 6, child: Icon(Icons.play_circle_fill, color: Colors.white, size: 23)),
            Positioned(left: 5, bottom: 5, child: Icon(item['sender_id'] == _uid ? Icons.north_east : Icons.south_west, color: Colors.white, size: 15)),
          ]),
        );
      },
    );
  }
}

class _SharedMediaViewer extends StatefulWidget {
  final String? localPath;
  final String? url;
  final bool video;
  const _SharedMediaViewer({this.localPath, this.url, required this.video});

  @override
  State<_SharedMediaViewer> createState() => _SharedMediaViewerState();
}

class _SharedMediaViewerState extends State<_SharedMediaViewer> {
  VideoPlayerController? _controller;
  bool _videoReady = false;
  String? _videoError;

  @override
  void initState() {
    super.initState();
    if (widget.video) _initializeVideo();
  }

  Future<void> _initializeVideo() async {
    try {
      final controller = widget.localPath != null
          ? VideoPlayerController.file(File(widget.localPath!))
          : VideoPlayerController.networkUrl(Uri.parse(widget.url ?? ''));
      _controller = controller;
      await controller.initialize();
      await controller.setLooping(true);
      await controller.play();
      if (mounted) setState(() => _videoReady = true);
    } catch (e) {
      if (mounted) setState(() => _videoError = 'No se pudo reproducir este vídeo.');
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
      body: Center(child: widget.video
          ? _videoError != null
              ? Text(_videoError!, style: const TextStyle(color: Colors.white70))
              : !_videoReady || _controller == null
                  ? const CircularProgressIndicator(color: Colors.white)
                  : GestureDetector(
                      onTap: () => setState(() => _controller!.value.isPlaying ? _controller!.pause() : _controller!.play()),
                      child: AspectRatio(aspectRatio: _controller!.value.aspectRatio, child: VideoPlayer(_controller!)),
                    )
          : InteractiveViewer(child: widget.localPath != null ? Image.file(File(widget.localPath!), fit: BoxFit.contain) : Image.network(widget.url ?? '', fit: BoxFit.contain))),
    );
  }
}
