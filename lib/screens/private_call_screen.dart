import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/private_call_service.dart';
import '../services/call_capsule_controller.dart';
import '../widgets/liquid_glass.dart';
import '../widgets/call_message_toast.dart';
import '../services/settings_service.dart';
import '../services/local_push_service.dart';
import '../services/social_e2ee_service.dart';
import '../services/call_tone_service.dart';

String callPeerHeroTag(String callId) => 'nali-call-peer-$callId';

Route<void> privateCallRoute({
  required String peerName,
  String? peerAvatar,
  required bool video,
}) => PageRouteBuilder<void>(
  pageBuilder: (_, __, ___) => PrivateCallScreen(
    peerName: peerName,
    peerAvatar: peerAvatar,
    video: video,
  ),
  transitionDuration: const Duration(milliseconds: 420),
  reverseTransitionDuration: const Duration(milliseconds: 360),
  transitionsBuilder: (context, animation, secondaryAnimation, child) {
    final curve = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, .035),
          end: Offset.zero,
        ).animate(curve),
        child: ScaleTransition(
          scale: Tween<double>(begin: .975, end: 1).animate(curve),
          child: child,
        ),
      ),
    );
  },
);

/// Instagram-inspired 1:1 call surface. Push this screen after startOutgoing
/// or answerIncoming; it deliberately contains no participant list/group UI.
class PrivateCallScreen extends StatefulWidget {
  const PrivateCallScreen({super.key, required this.peerName, this.peerAvatar, required this.video});
  final String peerName;
  final String? peerAvatar;
  final bool video;

  @override
  State<PrivateCallScreen> createState() => _PrivateCallScreenState();
}

class _PrivateCallScreenState extends State<PrivateCallScreen> {
  final _call = PrivateCallService.instance;
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  bool _renderersReady = false;
  bool _closing = false;
  bool _hadCallSession = false;
  Timer? _audioTimer;
  String _bluetooth = '';
  Future<void> _checkBluetooth() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final names = await const MethodChannel('nali/call_audio_devices').invokeListMethod<String>('connectedBluetooth');
      final name = names?.join(', ') ?? '';
      if (mounted && name != _bluetooth) setState(() => _bluetooth = name);
    } on PlatformException { /* Audio device information unavailable. */ }
      on MissingPluginException { /* Other platforms may not expose audio routes. */ }
  }

  @override
  void initState() {
    super.initState();
    _hadCallSession = _call.callId != null;
    _call.addListener(_refreshStreams);
    _initializeRenderers();
    _checkBluetooth();
    _audioTimer = Timer.periodic(const Duration(seconds: 3), (_) => _checkBluetooth());
  }

  Future<void> _initializeRenderers() async {
    try {
      await _localRenderer.initialize();
      await _remoteRenderer.initialize();
    } catch (e) {
      debugPrint('Nali call renderer initialization failed: $e');
    }
    if (!mounted) return;
    _renderersReady = true;
    _refreshStreams();
  }

  void _refreshStreams() {
    if (!mounted) return;
    if (_call.callId != null) _hadCallSession = true;
    if (_hadCallSession && _call.callId == null && !_closing) {
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).maybePop();
      });
      return;
    }
    if (!_renderersReady) return;
    _localRenderer.srcObject = _call.localStream;
    _remoteRenderer.srcObject = _call.remoteStream;
    setState(() {});
  }

  @override
  void dispose() {
    _audioTimer?.cancel();
    _call.removeListener(_refreshStreams);
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF08090D),
      body: SafeArea(
        child: Stack(children: [
          Positioned.fill(
            child: widget.video && _renderersReady && _call.remoteStream != null
                ? Stack(children: [
                    Positioned.fill(child: RTCVideoView(_remoteRenderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
                    Positioned(
                      top: 68,
                      right: 18,
                      child: Hero(
                        tag: callPeerHeroTag(_call.callId ?? CallCapsuleController.instance.active?.callId ?? 'active-call'),
                        child: CircleAvatar(
                          radius: 19,
                          backgroundColor: const Color(0xff252630),
                          backgroundImage: widget.peerAvatar == null ? null : NetworkImage(widget.peerAvatar!),
                          child: widget.peerAvatar == null ? const Icon(Icons.person, color: Colors.white70) : null,
                        ),
                      ),
                    ),
                  ])
                : Container(color: const Color(0xFF17191F), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Hero(
                      tag: callPeerHeroTag(_call.callId ?? CallCapsuleController.instance.active?.callId ?? 'active-call'),
                      child: CircleAvatar(
                        radius: 54,
                        backgroundImage: widget.peerAvatar == null ? null : NetworkImage(widget.peerAvatar!),
                        child: widget.peerAvatar == null ? const Icon(Icons.person, size: 54) : null,
                      ),
                    ),
                    const SizedBox(height: 20), Text(widget.peerName, style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8), Text(_call.isConnected ? 'Conectado' : 'Llamando…', style: const TextStyle(color: Colors.white70)),
                  ]))),
          ),
          if (widget.video && _renderersReady && _call.localStream != null)
            Positioned(right: 18, top: 54, width: 112, height: 158, child: ClipRRect(borderRadius: BorderRadius.circular(18), child: RTCVideoView(_localRenderer, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover))),
          Positioned(top: 12, left: 16, right: 16, child: GestureDetector(onTap: _call.isConnected ? null : () => CallToneService.instance.tapConnectyEasterEgg(), child: Text(widget.peerName, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)))),
          Positioned(
            top: 2, left: 4,
            child: IconButton(
              tooltip: 'Minimizar llamada',
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 30),
              style: IconButton.styleFrom(backgroundColor: const Color(0x55292c34)),
            ),
          ),
          Positioned(top: 44, left: 16, child: _NetworkBadge(stats: _call.networkStats)),
          if (_bluetooth.isNotEmpty)
            Positioned(bottom: 104, left: 16, right: 16, child: Semantics(
              liveRegion: true, child: Container(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(color: const Color(0xff292c34), borderRadius: BorderRadius.circular(20)),
                child: Row(children: [const Icon(Icons.bluetooth, color: Colors.white70), const SizedBox(width: 10),
                  Expanded(child: Text('Bluetooth conectado: $_bluetooth', style: const TextStyle(color: Colors.white))) ])))),
          Positioned(bottom: 28, left: 16, right: 16, child: _CallControls(
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              if (widget.video) _Control(icon: _call.isCameraOff ? Icons.videocam_off : Icons.videocam, label: 'Cámara', onTap: _call.toggleCamera),
              _Control(icon: _call.isMuted ? Icons.mic_off : Icons.mic, label: 'Micrófono', onTap: _call.toggleMicrophone),
              if (widget.video) _Control(icon: Icons.cameraswitch, label: 'Girar cámara', onTap: _call.switchCamera),
              _Control(icon: _call.isSpeaker ? Icons.volume_up : Icons.hearing, label: 'Audio', onTap: _call.toggleSpeaker),
              _Control(icon: Icons.call_end, label: 'Finalizar', color: const Color(0xFFE94255), onTap: () async {
                if (_closing) return;
                _closing = true;
                await _call.endCall();
                if (mounted) Navigator.of(context).maybePop();
              }),
            ]),
          )),
          const CallMessageToastOverlay(),
        ]),
      ),
    );
  }
}

class _CallControls extends StatelessWidget {
  const _CallControls({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final settings = SettingsService.instance;
    final content = Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12), child: child);
    final radius = BorderRadius.circular(40);
    return AnimatedSwitcher(
      duration: settings.effectiveReduceAnimations ? Duration.zero : const Duration(milliseconds: 260),
      child: settings.liquidGlassEnabled && settings.flag('ui_liquid_glass', def: true)
          ? LiquidGlass(key: const ValueKey('glass'), borderRadius: radius, child: content)
          : Container(key: const ValueKey('solid'), decoration: BoxDecoration(color: const Color(0xff292c34), borderRadius: radius), child: content),
    );
  }
}

class _Control extends StatelessWidget {
  const _Control({required this.icon, required this.label, required this.onTap, this.color = const Color(0x55292C34)});
  final IconData icon; final String label; final VoidCallback onTap; final Color color;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true, label: label,
    child: Material(color: color, shape: const CircleBorder(), child: InkWell(customBorder: const CircleBorder(), onTap: onTap,
      child: SizedBox(width: 48, height: 48, child: Icon(icon, color: Colors.white, size: 24)))),
  );
}

class _NetworkBadge extends StatelessWidget {
  const _NetworkBadge({required this.stats});
  final CallNetworkStats stats;

  @override
  Widget build(BuildContext context) {
    final relay = stats.usingTurn;
    final color = stats.quality == 'poor'
        ? const Color(0xffffb15c)
        : stats.quality == 'fair'
            ? const Color(0xffe8d17d)
            : const Color(0xff8dd8aa);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xcc111319),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: .10)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(relay ? Icons.route_rounded : Icons.bolt_rounded, size: 14, color: relay ? const Color(0xffd4b3ff) : color),
        const SizedBox(width: 6),
        Text(relay ? 'TURN' : 'P2P', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
        const SizedBox(width: 8),
        Text(stats.qualityLabel, style: TextStyle(color: color, fontSize: 11)),
        if (relay && stats.totalBytes > 0) ...[
          const SizedBox(width: 7),
          Text(stats.transferredLabel, style: const TextStyle(color: Colors.white60, fontSize: 10)),
        ],
        if (stats.roundTripMs != null) ...[
          const SizedBox(width: 7),
          Text('${stats.roundTripMs} ms', style: const TextStyle(color: Colors.white60, fontSize: 10)),
        ],
      ]),
    );
  }
}


/// Entry point opened by a high-priority FCM notification when Nali was in
/// background or terminated. The caller identity is reloaded from Supabase;
/// notification text is never trusted as authorization.
class IncomingPrivateCallScreen extends StatefulWidget {
  const IncomingPrivateCallScreen({super.key, required this.callId, this.initialAction});
  final String callId;
  final String? initialAction;

  @override
  State<IncomingPrivateCallScreen> createState() => _IncomingPrivateCallScreenState();
}

class _IncomingPrivateCallScreenState extends State<IncomingPrivateCallScreen> with SingleTickerProviderStateMixin {
  final _db = Supabase.instance.client;
  bool _loading = true;
  bool _working = false;
  String? _error;
  String _name = 'Llamada entrante';
  String _username = 'usuario';
  String? _avatar;
  bool _video = false;
  String? _callerId;
  late final AnimationController _acceptBounce;

  @override
  void initState() {
    super.initState();
    _acceptBounce = AnimationController(vsync: this, duration: const Duration(milliseconds: 720))
      ..repeat(reverse: true);
    _loadCall();
  }

  Future<void> _loadCall() async {
    try {
      final uid = _db.auth.currentUser?.id;
      if (uid == null) throw StateError('Inicia sesión para responder.');
      final call = await _db.from('private_calls')
          .select('id,caller_id,callee_id,media_type,status')
          .eq('id', widget.callId)
          .eq('callee_id', uid)
          .eq('status', 'ringing')
          .maybeSingle();
      if (call == null) throw StateError('Esta llamada ya terminó o no está dirigida a tu cuenta.');
      _callerId = call['caller_id'].toString();
      String? chatTone;
      try {
        final uidNow = _db.auth.currentUser!.id;
        final mine = await _db.from('conversation_members').select('conversation_id').eq('user_id', uidNow);
        final theirs = await _db.from('conversation_members').select('conversation_id').eq('user_id', _callerId!);
        final mineIds = mine.map((r) => r['conversation_id'].toString()).toSet();
        final shared = theirs.map((r) => r['conversation_id'].toString()).where(mineIds.contains).toList();
        if (shared.isNotEmpty) {
          final settings = await _db.from('nali_chat_settings').select('incoming_tone').eq('conversation_id', shared.first).maybeSingle();
          chatTone = settings?['incoming_tone']?.toString();
        }
      } catch (_) {}
      _video = call['media_type'] == 'video';
      await CallToneService.instance.playIncoming(toneOverride: chatTone);
      final profile = await _db.from('profiles')
          .select('username,display_name,avatar_url')
          .eq('id', call['caller_id'].toString())
          .maybeSingle();
      _username = (profile?['username'] ?? 'usuario').toString();
      _name = (profile?['display_name'] ?? _username).toString();
      _avatar = profile?['avatar_url']?.toString();
    } catch (e) {
      _error = e.toString();
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        final action = widget.initialAction;
        if (action != null) WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (action == 'accept') _answer();
          else if (action == 'decline') _decline();
          else if (action == 'remind') _remindMe();
          else if (action == 'message') _quickMessage();
        });
      }
    }
  }


  Future<void> _remindMe() async {
    await LocalPushService.instance.scheduleCallReminder(callerName: _name);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Te recordaremos devolver la llamada en 10 minutos.')));
    Navigator.of(context).maybePop();
  }

  Future<void> _quickMessage() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: const Color(0xff20252b),
        title: const Text('Mensaje rápido', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller, autofocus: true, maxLines: 3,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(hintText: 'No puedo contestar ahora…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(dialog, controller.text.trim()), child: const Text('Enviar')),
        ],
      ),
    );
    controller.dispose();
    if (text == null || text.isEmpty || _callerId == null) return;
    try {
      final uid = _db.auth.currentUser!.id;
      String? conversationId;
      final memberships = await _db.from('conversation_members').select('conversation_id').eq('user_id', uid);
      for (final membership in memberships) {
        final cid = membership['conversation_id'].toString();
        final other = await _db.from('conversation_members').select('user_id')
            .eq('conversation_id', cid).eq('user_id', _callerId!).maybeSingle();
        if (other != null) { conversationId = cid; break; }
      }
      if (conversationId == null) {
        final created = await _db.from('conversations').insert({'created_by': uid, 'is_group': false})
            .select('id').single();
        conversationId = created['id'].toString();
        await _db.from('conversation_members').insert([
          {'conversation_id': conversationId, 'user_id': uid},
          {'conversation_id': conversationId, 'user_id': _callerId},
        ]);
      }
      final encrypted = await SocialE2eeService.instance.encryptPayload(conversationId, {
        'body': text, 'message_type': 'text', 'quick_reply_to_call': widget.callId,
      });
      await _db.from('messages').insert({
        'conversation_id': conversationId, 'sender_id': uid,
        'body': '🔒 Mensaje cifrado', 'message_type': 'text', ...encrypted,
      });
      if (mounted) Navigator.of(context).maybePop();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar el mensaje: $e')));
    }
  }

  Future<void> _answer() async {
    if (_working) return;
    await CallToneService.instance.stop();
    setState(() => _working = true);
    try {
      await PrivateCallService.instance.answerIncoming(callId: widget.callId);
      CallCapsuleController.instance.setActive(CallPeerPresentation(
        callId: widget.callId,
        userId: _callerId ?? '',
        displayName: _name,
        username: _username,
        avatarUrl: _avatar,
        video: _video,
      ));
      if (!mounted) return;
      Navigator.of(context).pushReplacement(privateCallRoute(
        peerName: _name, peerAvatar: _avatar, video: _video,
      ));
    } catch (e) {
      if (mounted) setState(() { _working = false; _error = 'No se pudo responder: $e'; });
    }
  }

  Future<void> _decline() async {
    if (_working) return;
    await CallToneService.instance.playEnded();
    setState(() => _working = true);
    try {
      await _db.from('private_calls').update({
        'status': 'rejected',
        'ended_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', widget.callId)
        .eq('callee_id', _db.auth.currentUser!.id)
        .eq('status', 'ringing');
    } catch (_) {}
    CallCapsuleController.instance.clearIncoming(widget.callId);
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  void dispose() { _acceptBounce.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xff090a0e),
      body: SafeArea(child: Center(child: _loading
          ? const CircularProgressIndicator(color: Colors.white)
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Spacer(),
                Hero(
                  tag: callPeerHeroTag(widget.callId),
                  child: CircleAvatar(
                    radius: 66,
                    backgroundColor: const Color(0xff252630),
                    backgroundImage: _avatar == null || _avatar!.isEmpty ? null : NetworkImage(_avatar!),
                    child: _avatar == null || _avatar!.isEmpty
                        ? const Icon(Icons.person_outline, size: 64, color: Colors.white70) : null,
                  ),
                ),
                const SizedBox(height: 24),
                Text(_name, style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w700)),
                const SizedBox(height: 9),
                Text(_error ?? (_video ? 'Videollamada entrante' : 'Llamada de voz entrante'),
                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, fontSize: 15)),
                const Spacer(),
                if (_error == null) ...[
                  Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                    _IncomingUtility(icon: Icons.alarm_rounded, label: 'Recordarme', onTap: _remindMe),
                    _IncomingUtility(icon: Icons.message_outlined, label: 'Mensaje', onTap: _quickMessage),
                  ]),
                  const SizedBox(height: 34),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                    _IncomingAction(icon: Icons.call_end_rounded, label: 'Rechazar', color: const Color(0xffe94357), onTap: _decline),
                    AnimatedBuilder(
                      animation: _acceptBounce,
                      builder: (_, child) => Transform.scale(
                        scale: 1 + (_acceptBounce.value * .055), child: child,
                      ),
                      child: _IncomingAction(icon: _video ? Icons.videocam_rounded : Icons.call_rounded,
                        label: 'Aceptar', color: const Color(0xff26b86a), onTap: _answer),
                    ),
                  ]),
                ] else FilledButton(onPressed: () => Navigator.of(context).maybePop(), child: const Text('Cerrar')),
                const SizedBox(height: 54),
              ]),
            ))),
    );
  }
}


class _IncomingUtility extends StatelessWidget {
  const _IncomingUtility({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(18),
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      child: Column(children: [
        Icon(icon, color: Colors.white, size: 25),
        const SizedBox(height: 7),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
      ]),
    ),
  );
}

class _IncomingAction extends StatelessWidget {
  const _IncomingAction({required this.icon, required this.label, required this.color, required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Column(children: [
    Material(
      color: color,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(width: 70, height: 70, child: Icon(icon, color: Colors.white, size: 30)),
      ),
    ),
    const SizedBox(height: 10),
    Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
  ]);
}
