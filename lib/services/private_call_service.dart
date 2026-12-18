import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'turn_credentials_service.dart';
import 'social_e2ee_service.dart';

/// One-to-one WebRTC calling. Supabase stores only call state and SDP/ICE
/// signaling; media travels peer-to-peer whenever ICE can establish a direct
/// path. TURN is available as a fallback, never forced by this service.
class PrivateCallService extends ChangeNotifier {
  PrivateCallService._();
  static final instance = PrivateCallService._();

  final SupabaseClient _db = Supabase.instance.client;
  RTCPeerConnection? _pc;
  MediaStream? _local;
  MediaStream? _remote;
  RealtimeChannel? _signals;
  RealtimeChannel? _callChanges;
  String? _callId;
  String? _peerId;
  bool _video = false;
  bool _muted = false;
  bool _cameraOff = false;
  bool _speaker = true;
  bool get isSpeaker => _speaker;
  bool _closed = false;
  bool _connected = false;
  bool _remoteDescriptionSet = false;
  bool _iceRestartAttempted = false;
  final List<RTCIceCandidate> _queuedCandidates = [];

  String? get callId => _callId;
  String? get peerId => _peerId;
  MediaStream? get localStream => _local;
  MediaStream? get remoteStream => _remote;
  bool get isVideo => _video;
  bool get isMuted => _muted;
  bool get isCameraOff => _cameraOff;
  bool get isConnected => _connected;

  String _newId() => base64Url.encode(List<int>.generate(18, (_) => Random.secure().nextInt(256))).replaceAll('=', '');

  Future<void> startOutgoing({required String peerUserId, required bool withVideo}) async {
    if (_db.auth.currentUser == null) throw StateError('Inicia sesión para llamar.');
    if (peerUserId == _db.auth.currentUser!.id) throw ArgumentError('No puedes llamarte a ti mismo.');
    await _reset();
    _callId = _newId();
    _peerId = peerUserId;
    _video = withVideo;
    final row = await _db.from('private_calls').insert({
      'id': _callId,
      'caller_id': _db.auth.currentUser!.id,
      'callee_id': peerUserId,
      'media_type': withVideo ? 'video' : 'audio',
      'status': 'ringing',
    }).select('id').single();
    _callId = row['id'].toString();
    try {
      await _prepareMedia(withVideo);
      await _createPeerConnection();
      await _bindCallSignals();
      final offer = await _pc!.createOffer({'offerToReceiveAudio': 1, 'offerToReceiveVideo': withVideo ? 1 : 0});
      await _pc!.setLocalDescription(offer);
      await _sendSignal('offer', {'sdp': offer.sdp, 'sdpType': offer.type, 'mediaType': withVideo ? 'video' : 'audio'});
      notifyListeners();
    } catch (_) {
      try { await _db.from('private_calls').update({'status': 'ended', 'ended_at': DateTime.now().toUtc().toIso8601String()}).eq('id', _callId!); } catch (_) {}
      await _reset();
      rethrow;
    }
  }

  Future<void> answerIncoming({required String callId}) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw StateError('Inicia sesión para responder.');
    await _reset();
    final row = await _db.from('private_calls').select().eq('id', callId).eq('callee_id', uid).eq('status', 'ringing').single();
    _callId = callId;
    _peerId = row['caller_id'].toString();
    _video = row['media_type'] == 'video';
    try {
      await _prepareMedia(_video);
      await _createPeerConnection();
      await _bindCallSignals();
      await _db.from('private_calls').update({'status': 'accepted', 'answered_at': DateTime.now().toUtc().toIso8601String()}).eq('id', callId);
      notifyListeners();
    } catch (_) {
      try { await _db.from('private_calls').update({'status': 'rejected', 'ended_at': DateTime.now().toUtc().toIso8601String()}).eq('id', callId); } catch (_) {}
      await _reset();
      rethrow;
    }
  }

  Future<void> _prepareMedia(bool withVideo) async {
    final mic = await Permission.microphone.request();
    if (!mic.isGranted) throw StateError('Se necesita permiso de micrófono.');
    if (withVideo) {
      final camera = await Permission.camera.request();
      if (!camera.isGranted) throw StateError('Se necesita permiso de cámara.');
    }
    await Helper.setSpeakerphoneOn(true);
    _local = await navigator.mediaDevices.getUserMedia({
      'audio': {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true},
      'video': withVideo ? {
        'facingMode': 'user',
        'width': {'ideal': 640, 'max': 960},
        'height': {'ideal': 360, 'max': 540},
        'frameRate': {'ideal': 20, 'max': 24},
      } : false,
    });
  }

  Future<void> _createPeerConnection() async {
    // STUN and TURN credentials are fetched from the authenticated Edge Function.
    // Do not set iceTransportPolicy=relay: that would relay every call and waste quota.
    List<RTCIceServer> iceServers;
    try {
      iceServers = await TurnCredentialsService.instance.getIceServers(room: _callId, peerUserId: _peerId);
    } catch (e) {
      debugPrint('TURN credentials unavailable; trying STUN/direct ICE: $e');
      iceServers = [RTCIceServer(urls: 'stun:stun.l.google.com:19302')];
    }
    if (!iceServers.any((s) {
      final urls = s.urls;
      if (urls is String) return urls.startsWith('stun:');
      if (urls is List) return urls.any((u) => u.toString().startsWith('stun:'));
      return false;
    })) {
      iceServers.insert(0, RTCIceServer(urls: 'stun:stun.l.google.com:19302'));
    }
    _pc = await createPeerConnection({
      'iceServers': iceServers.map((s) => {
        'urls': s.urls,
        if (s.username != null) 'username': s.username,
        if (s.credential != null) 'credential': s.credential,
      }).toList(),
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
      'iceCandidatePoolSize': 0,
    });
    for (final track in _local?.getTracks() ?? <MediaStreamTrack>[]) {
      await _pc!.addTrack(track, _local!);
    }
    _pc!.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        _remote = event.streams.first;
        notifyListeners();
      }
    };
    _pc!.onIceCandidate = (candidate) {
      if (candidate.candidate == null || _closed) return;
      unawaited(_sendSignal('ice', {
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      }));
    };
    _pc!.onConnectionState = (state) {
      _connected = state == RTCPeerConnectionState.RTCPeerConnectionStateConnected;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed && !_iceRestartAttempted) {
        // ICE restart is attempted once; do not silently force relay for all calls.
        unawaited(_restartIce());
      }
      notifyListeners();
    };
  }

  Future<void> _bindCallSignals() async {
    final id = _callId!;
    _signals = _db.channel('private-call-signals-$id');
    _signals!.onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public', table: 'private_call_signals',
      filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'call_id', value: id),
      callback: (payload) {
        final row = payload.newRecord;
        if (row['sender_id']?.toString() == _db.auth.currentUser?.id) return;
        unawaited(_handleSignal(row));
      },
    ).subscribe();
    // Replay signals inserted before this device finished subscribing.
    final previous = await _db.from('private_call_signals').select().eq('call_id', id).neq('sender_id', _db.auth.currentUser!.id).order('id');
    for (final signal in previous) { await _handleSignal(Map<String, dynamic>.from(signal)); }
    _callChanges = _db.channel('private-call-state-$id');
    _callChanges!.onPostgresChanges(
      event: PostgresChangeEvent.update,
      schema: 'public', table: 'private_calls',
      filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'id', value: id),
      callback: (payload) {
        final status = payload.newRecord['status']?.toString();
        if (status == 'rejected' || status == 'ended' || status == 'missed') unawaited(_reset());
      },
    ).subscribe();
  }

  Future<void> _sendSignal(String kind, Map<String, dynamic> data) async {
    final uid = _db.auth.currentUser?.id;
    final id = _callId;
    if (uid == null || id == null || _closed) return;
    final signedPayload = await SocialE2eeService.instance.signCallSignal(
      callId: id, recipientId: _peerId!, kind: kind, payload: data,
    );
    await _db.from('private_call_signals').insert({
      'call_id': id, 'sender_id': uid, 'kind': kind, 'payload': signedPayload,
    });
  }

  Future<void> _handleSignal(Map<String, dynamic> row) async {
    final pc = _pc;
    if (pc == null || _closed) return;
    final kind = row['kind']?.toString();
    final payload = Map<String, dynamic>.from(row['payload'] as Map? ?? const {});
    try {
      final senderId = row['sender_id']?.toString();
      final localId = _db.auth.currentUser?.id;
      if (senderId == null || localId == null || _peerId == null) return;
      final verified = await SocialE2eeService.instance.verifyCallSignal(
        callId: _callId!, senderId: senderId, recipientId: localId, kind: kind ?? '', payload: payload,
      );
      if (!verified) { debugPrint('Rejected unauthenticated WebRTC signal'); return; }
      payload.remove('sender_device_id');
      payload.remove('signal_signature');
      if (kind == 'offer' || kind == 'ice_restart_offer') {
        await pc.setRemoteDescription(RTCSessionDescription(payload['sdp']?.toString(), 'offer'));
        _remoteDescriptionSet = true;
        await _flushCandidates();
        final answer = await pc.createAnswer({'offerToReceiveAudio': 1, 'offerToReceiveVideo': _video ? 1 : 0});
        await pc.setLocalDescription(answer);
        await _sendSignal('answer', {'sdp': answer.sdp, 'sdpType': answer.type});
      } else if (kind == 'answer') {
        await pc.setRemoteDescription(RTCSessionDescription(payload['sdp']?.toString(), 'answer'));
        _remoteDescriptionSet = true;
        await _flushCandidates();
      } else if (kind == 'ice') {
        final candidate = RTCIceCandidate(payload['candidate']?.toString(), payload['sdpMid']?.toString(), (payload['sdpMLineIndex'] as num?)?.toInt());
        if (_remoteDescriptionSet) { await pc.addCandidate(candidate); } else { _queuedCandidates.add(candidate); }
      } else if (kind == 'hangup') {
        await _reset();
      }
    } catch (e) { debugPrint('Private call signal failed: $e'); }
  }

  Future<void> _flushCandidates() async {
    final pc = _pc;
    if (pc == null) return;
    for (final candidate in _queuedCandidates) { await pc.addCandidate(candidate); }
    _queuedCandidates.clear();
  }

  Future<void> _restartIce() async {
    final pc = _pc;
    if (pc == null || _closed) return;
    try {
      _iceRestartAttempted = true;
      final offer = await pc.createOffer({'iceRestart': true, 'offerToReceiveAudio': 1, 'offerToReceiveVideo': _video ? 1 : 0});
      await pc.setLocalDescription(offer);
      await _sendSignal('ice_restart_offer', {'sdp': offer.sdp, 'sdpType': offer.type});
    } catch (e) { debugPrint('ICE restart failed: $e'); }
  }

  Future<void> toggleMicrophone() async {
    _muted = !_muted;
    for (final track in _local?.getAudioTracks() ?? <MediaStreamTrack>[]) { track.enabled = !_muted; }
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    _cameraOff = !_cameraOff;
    for (final track in _local?.getVideoTracks() ?? <MediaStreamTrack>[]) { track.enabled = !_cameraOff; }
    notifyListeners();
  }

  Future<void> switchCamera() async {
    final tracks = _local?.getVideoTracks() ?? <MediaStreamTrack>[];
    if (tracks.isNotEmpty) await Helper.switchCamera(tracks.first);
  }

  Future<void> toggleSpeaker() async { _speaker = !_speaker; await Helper.setSpeakerphoneOn(_speaker); notifyListeners(); }

  Future<void> endCall({bool rejected = false}) async {
    final id = _callId;
    if (id != null) {
      try { await _sendSignal('hangup', {}); } catch (_) {}
      try {
        await _db.from('private_calls').update({
          'status': rejected ? 'rejected' : 'ended',
          'ended_at': DateTime.now().toUtc().toIso8601String(),
        }).eq('id', id);
      } catch (_) {}
    }
    await _reset();
  }

  Future<void> _reset() async {
    _closed = true;
    for (final channel in [_signals, _callChanges]) { if (channel != null) { try { await _db.removeChannel(channel); } catch (_) {} } }
    _signals = null; _callChanges = null;
    try { await _pc?.close(); } catch (_) {}
    _pc = null;
    try { await _local?.dispose(); } catch (_) {}
    try { await _remote?.dispose(); } catch (_) {}
    _local = null; _remote = null;
    _queuedCandidates.clear(); _remoteDescriptionSet = false; _iceRestartAttempted = false;
    _callId = null; _peerId = null; _video = false; _muted = false; _cameraOff = false; _speaker = true; _connected = false;
    _closed = false;
    notifyListeners();
  }
}
