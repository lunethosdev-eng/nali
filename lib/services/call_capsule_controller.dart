import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'private_call_service.dart';
import 'social_e2ee_service.dart';

/// Presentation metadata for the existing one-to-one call engine.
/// It never owns media, signaling, or a second call state.
class CallPeerPresentation {
  const CallPeerPresentation({
    required this.callId,
    required this.userId,
    required this.displayName,
    required this.username,
    required this.avatarUrl,
    required this.video,
  });

  final String callId;
  final String userId;
  final String displayName;
  final String username;
  final String? avatarUrl;
  final bool video;
}

class CallCapsuleController extends ChangeNotifier {
  CallCapsuleController._() {
    PrivateCallService.instance.addListener(_syncWithCallEngine);
    _subscribeIncomingCalls();
    _subscribeCallMessages();
  }

  static final CallCapsuleController instance = CallCapsuleController._();

  CallPeerPresentation? _incoming;
  CallPeerPresentation? _active;
  DateTime? _connectedAt;
  Timer? _ticker;
  Duration _elapsed = Duration.zero;
  RealtimeChannel? _messageChannel;
  RealtimeChannel? _incomingCallChannel;
  Timer? _messageExpiry;
  CallMessagePreview? _messagePreview;
  bool _replySending = false;
  final Set<String> _closedIncomingCallIds = <String>{};

  CallPeerPresentation? get incoming => _incoming;
  CallPeerPresentation? get active => _active;
  bool get hasIncoming => _incoming != null;
  bool get hasActive => _active != null;
  Duration get elapsed => _elapsed;
  bool get hasCall => hasIncoming || hasActive;
  CallMessagePreview? get messagePreview => _messagePreview;
  bool get replySending => _replySending;

  String get elapsedLabel {
    final total = _elapsed.inSeconds;
    final minutes = total ~/ 60;
    final seconds = total % 60;
    final hours = minutes ~/ 60;
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  void _subscribeIncomingCalls() {
    final db = Supabase.instance.client;
    final uid = db.auth.currentUser?.id;
    if (uid == null) return;
    _incomingCallChannel = db.channel('nali-capsule-incoming-calls-$uid')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'private_calls',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'callee_id',
          value: uid,
        ),
        callback: (payload) {
          final row = Map<String, dynamic>.from(payload.newRecord);
          final callId = row['id']?.toString();
          if (callId == null) return;
          if (payload.eventType == PostgresChangeEvent.insert &&
              row['status']?.toString() == 'ringing') {
            unawaited(_loadIncomingCall(row));
          } else if (payload.eventType == PostgresChangeEvent.update &&
              row['status']?.toString() != 'ringing') {
            _rememberClosedCall(callId);
            clearIncoming(callId);
          }
        },
      )
      .subscribe();
  }

  Future<void> _loadIncomingCall(Map<String, dynamic> row) async {
    if (_incoming != null || _active != null ||
        PrivateCallService.instance.callId != null) return;
    final db = Supabase.instance.client;
    final callerId = row['caller_id']?.toString();
    final callId = row['id']?.toString();
    if (callerId == null || callId == null) return;
    try {
      final profile = await db.from('profiles')
          .select('username,display_name,avatar_url')
          .eq('id', callerId).maybeSingle();
      if (_incoming != null || _active != null ||
          _closedIncomingCallIds.contains(callId) ||
          PrivateCallService.instance.callId != null) return;
      final username = (profile?['username'] ?? 'usuario').toString();
      showIncoming(CallPeerPresentation(
        callId: callId,
        userId: callerId,
        displayName: (profile?['display_name'] ?? username).toString(),
        username: username,
        avatarUrl: profile?['avatar_url']?.toString(),
        video: row['media_type'] == 'video',
      ));
    } catch (e) {
      debugPrint('No se pudo cargar la llamada entrante para la cápsula: $e');
    }
  }

  void _subscribeCallMessages() {
    final db = Supabase.instance.client;
    final uid = db.auth.currentUser?.id;
    if (uid == null) return;
    _messageChannel = db.channel('nali-call-message-preview-$uid')
      .onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'messages',
        callback: (payload) => unawaited(_handleIncomingMessage(
          Map<String, dynamic>.from(payload.newRecord),
        )),
      )
      .subscribe();
  }

  Future<void> _handleIncomingMessage(Map<String, dynamic> row) async {
    final activeCall = _active;
    final db = Supabase.instance.client;
    final uid = db.auth.currentUser?.id;
    final senderId = row['sender_id']?.toString();
    final conversationId = row['conversation_id']?.toString();
    if (activeCall == null || uid == null || senderId == null ||
        senderId == uid || conversationId == null ||
        PrivateCallService.instance.callId == null) return;
    try {
      final membership = await db.from('conversation_members')
          .select('conversation_id')
          .eq('conversation_id', conversationId)
          .eq('user_id', uid)
          .maybeSingle();
      if (membership == null) return;
      final clear = await SocialE2eeService.instance.decryptPayload(conversationId, row);
      final type = (clear['message_type'] ?? 'text').toString();
      final body = (clear['body'] ?? '').toString();
      final preview = body.isNotEmpty
          ? body
          : type == 'image' ? 'Te envió una foto'
          : type == 'audio' ? 'Te envió una nota de voz'
          : type == 'video' ? 'Te envió un video'
          : 'Nuevo mensaje';
      final profile = await db.from('profiles')
          .select('username,display_name,avatar_url')
          .eq('id', senderId).maybeSingle();
      if (_active == null || PrivateCallService.instance.callId == null) return;
      showMessage(CallMessagePreview(
        conversationId: conversationId,
        senderId: senderId,
        senderName: (profile?['display_name'] ?? profile?['username'] ?? 'Nuevo mensaje').toString(),
        avatarUrl: profile?['avatar_url']?.toString(),
        body: preview,
      ));
    } catch (e) {
      debugPrint('No se pudo preparar el aviso de mensaje durante la llamada: $e');
    }
  }

  void showMessage(CallMessagePreview preview) {
    _messageExpiry?.cancel();
    _messagePreview = preview;
    notifyListeners();
    _messageExpiry = Timer(const Duration(seconds: 6), dismissMessage);
  }

  void holdMessageVisible() {
    _messageExpiry?.cancel();
    _messageExpiry = null;
  }

  void resumeMessageExpiry() {
    if (_messagePreview == null) return;
    _messageExpiry?.cancel();
    _messageExpiry = Timer(const Duration(seconds: 6), dismissMessage);
  }

  void dismissMessage() {
    _messageExpiry?.cancel();
    _messageExpiry = null;
    if (_messagePreview == null) return;
    _messagePreview = null;
    notifyListeners();
  }

  Future<void> sendQuickReply(String text) async {
    final preview = _messagePreview;
    final uid = Supabase.instance.client.auth.currentUser?.id;
    final body = text.trim();
    if (preview == null || uid == null || body.isEmpty || _replySending) return;
    _replySending = true;
    notifyListeners();
    try {
      final encrypted = await SocialE2eeService.instance.encryptPayload(
        preview.conversationId,
        {'body': body, 'message_type': 'text'},
      );
      await Supabase.instance.client.from('messages').insert({
        'conversation_id': preview.conversationId,
        'sender_id': uid,
        'body': '🔒 Mensaje cifrado',
        'message_type': 'text',
        ...encrypted,
      });
      dismissMessage();
    } finally {
      _replySending = false;
      notifyListeners();
    }
  }

  void showIncoming(CallPeerPresentation call) {
    if (PrivateCallService.instance.callId != null ||
        _closedIncomingCallIds.contains(call.callId)) return;
    _incoming = call;
    notifyListeners();
  }

  void _rememberClosedCall(String callId) {
    _closedIncomingCallIds.add(callId);
    if (_closedIncomingCallIds.length > 128) {
      _closedIncomingCallIds.remove(_closedIncomingCallIds.first);
    }
  }

  void clearIncoming([String? callId]) {
    if (callId != null) _rememberClosedCall(callId);
    if (callId != null && _incoming?.callId != callId) return;
    if (_incoming == null) return;
    _incoming = null;
    notifyListeners();
  }

  void setActive(CallPeerPresentation call) {
    _incoming = null;
    _active = call;
    _connectedAt = PrivateCallService.instance.isConnected ? DateTime.now() : null;
    _elapsed = Duration.zero;
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final started = _connectedAt;
      if (started == null) return;
      _elapsed = DateTime.now().difference(started);
      notifyListeners();
    });
    notifyListeners();
  }

  void _syncWithCallEngine() {
    final engine = PrivateCallService.instance;
    if (engine.callId == null) {
      if (_active != null) {
        _active = null;
        _connectedAt = null;
        _elapsed = Duration.zero;
        dismissMessage();
        _ticker?.cancel();
        _ticker = null;
        notifyListeners();
      }
      return;
    }
    if (_active != null && engine.isConnected && _connectedAt == null) {
      _connectedAt = DateTime.now();
      _elapsed = Duration.zero;
      notifyListeners();
    }
  }

  void clearAll() {
    _incoming = null;
    _active = null;
    _connectedAt = null;
    _elapsed = Duration.zero;
    _ticker?.cancel();
    _ticker = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _messageExpiry?.cancel();
    if (_messageChannel != null) Supabase.instance.client.removeChannel(_messageChannel!);
    if (_incomingCallChannel != null) Supabase.instance.client.removeChannel(_incomingCallChannel!);
    PrivateCallService.instance.removeListener(_syncWithCallEngine);
    super.dispose();
  }
}


class CallMessagePreview {
  const CallMessagePreview({
    required this.conversationId,
    required this.senderId,
    required this.senderName,
    required this.body,
    this.avatarUrl,
  });

  final String conversationId;
  final String senderId;
  final String senderName;
  final String body;
  final String? avatarUrl;
}
