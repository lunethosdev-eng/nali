import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'turn_credentials_service.dart';
import 'social_e2ee_service.dart';
import 'call_tone_service.dart';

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
  Timer? _statsTimer;
  DateTime? _lastStatsAt;
  int? _lastVideoBytesSent;
  int _videoProfile = 2;
  int _poorVideoSamples = 0;
  int _goodVideoSamples = 0;
  CallNetworkStats _networkStats = const CallNetworkStats();
  CallNetworkStats get networkStats => _networkStats;

  String? get callId => _callId;
  String? get peerId => _peerId;
  MediaStream? get localStream => _local;
  MediaStream? get remoteStream => _remote;
  bool get isVideo => _video;
  bool get isMuted => _muted;
  bool get isCameraOff => _cameraOff;
  bool get isConnected => _connected;

  String _newId() => base64Url.encode(List<int>.generate(18, (_) => Random.secure().nextInt(256))).replaceAll('=', '');

  Future<void> _setNativeCallForeground({required bool active, bool video = false}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await const MethodChannel('nali/private_call').invokeMethod(
        active ? 'startForeground' : 'stopForeground',
        active ? {'video': video} : null,
      );
    } catch (e) {
      debugPrint('Android call foreground service unavailable: $e');
    }
  }

  Future<void> startOutgoing({required String peerUserId, required bool withVideo}) async {
    if (_db.auth.currentUser == null) throw StateError('Inicia sesión para llamar.');
    if (peerUserId == _db.auth.currentUser!.id) throw ArgumentError('No puedes llamarte a ti mismo.');
    await _reset();
    await CallToneService.instance.playOutgoing();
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
      await _setNativeCallForeground(active: true, video: withVideo);
      await _createPeerConnection();
      await _bindCallSignals();
      final offer = await _pc!.createOffer({'offerToReceiveAudio': 1, 'offerToReceiveVideo': withVideo ? 1 : 0});
      await _pc!.setLocalDescription(offer);
      await _sendSignal('offer', {'sdp': offer.sdp, 'sdpType': offer.type, 'mediaType': withVideo ? 'video' : 'audio'});
      // Send the OS push only after local media and signaling are ready.
      // This prevents a permission-denied camera/mic request leaving a stale ring.
      try {
        await _db.functions.invoke('nali-call-push', body: {'call_id': _callId});
      } catch (e) {
        debugPrint('Incoming-call push unavailable; Realtime remains active: $e');
      }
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
      await _setNativeCallForeground(active: true, video: _video);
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

  Future<void> declineIncoming({required String callId}) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw StateError('Inicia sesión para rechazar la llamada.');
    await _db.from('private_calls').update({
      'status': 'rejected',
      'ended_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', callId).eq('callee_id', uid).eq('status', 'ringing');
  }

  Future<void> _prepareMedia(bool withVideo) async {
    final mic = await Permission.microphone.request();
    if (!mic.isGranted) throw StateError('Se necesita permiso de micrófono.');
    if (withVideo) {
      final camera = await Permission.camera.request();
      if (!camera.isGranted) throw StateError('Se necesita permiso de cámara.');
    }
    if (!kIsWeb) await Helper.setSpeakerphoneOn(true);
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
    List<Map<String, dynamic>> iceServers;
    try {
      iceServers = await TurnCredentialsService.instance.getIceServers(room: _callId, peerUserId: _peerId);
    } catch (e) {
      debugPrint('TURN credentials unavailable; trying STUN/direct ICE: $e');
      iceServers = const [{'urls': 'stun:stun.l.google.com:19302'}];
    }
    final hasStun = iceServers.any((server) {
      final urls = server['urls'];
      if (urls is String) return urls.startsWith('stun:');
      if (urls is List) return urls.any((url) => url.toString().startsWith('stun:'));
      return false;
    });
    if (!hasStun) {
      iceServers.insert(0, const {'urls': 'stun:stun.l.google.com:19302'});
    }
    _pc = await createPeerConnection({
      'iceServers': iceServers,
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
      'iceCandidatePoolSize': 0,
    });
    for (final track in _local?.getTracks() ?? <MediaStreamTrack>[]) {
      await _pc!.addTrack(track, _local!);
    }
    _pc!.onTrack = (event) async {
      try {
        if (event.streams.isNotEmpty) {
          _remote = event.streams.first;
        } else {
          // Some Android/WebRTC combinations deliver a track without a
          // MediaStream wrapper. Build one so RTCVideoRenderer can display it.
          final stream = _remote ?? await createLocalMediaStream('nali-remote-${_callId ?? 'call'}');
          if (!stream.getTracks().any((track) => track.id == event.track.id)) {
            await stream.addTrack(event.track);
          }
          _remote = stream;
        }
        notifyListeners();
      } catch (e) {
        debugPrint('Unable to attach remote call track: $e');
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
      if (_connected) _startStatsMonitoring();
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed && !_iceRestartAttempted) {
        // ICE restart is attempted once; do not silently force relay for all calls.
        unawaited(_restartIce());
      }
      notifyListeners();
    };
  }

  void _startStatsMonitoring() {
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 3), (_) => unawaited(_collectNetworkStats()));
    unawaited(_collectNetworkStats());
  }

  Future<void> _collectNetworkStats() async {
    final pc = _pc;
    if (pc == null || _closed) return;
    try {
      final reports = await pc.getStats();
      final byId = <String, dynamic>{};
      for (final report in reports) {
        byId[report.id] = report;
      }
      Map<String, dynamic> valuesOf(dynamic report) {
        final raw = report.values;
        return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      }

      String? selectedPairId;
      for (final report in reports) {
        if (report.type == 'transport') {
          selectedPairId = valuesOf(report)['selectedCandidatePairId']?.toString();
          if (selectedPairId != null) break;
        }
      }
      dynamic selectedPair = selectedPairId == null ? null : byId[selectedPairId];
      if (selectedPair == null) {
        for (final report in reports) {
          if (report.type == 'candidate-pair') {
            final v = valuesOf(report);
            if (v['selected'] == true || (v['nominated'] == true && v['state'] == 'succeeded')) {
              selectedPair = report;
              break;
            }
          }
        }
      }
      final pairValues = selectedPair == null ? <String, dynamic>{} : valuesOf(selectedPair);
      final localCandidateId = pairValues['localCandidateId']?.toString();
      final remoteCandidateId = pairValues['remoteCandidateId']?.toString();
      final localCandidate = localCandidateId == null ? null : byId[localCandidateId];
      final remoteCandidate = remoteCandidateId == null ? null : byId[remoteCandidateId];
      final localValues = localCandidate == null ? <String, dynamic>{} : valuesOf(localCandidate);
      final remoteValues = remoteCandidate == null ? <String, dynamic>{} : valuesOf(remoteCandidate);
      final localType = localValues['candidateType']?.toString() ?? 'unknown';
      final remoteType = remoteValues['candidateType']?.toString() ?? 'unknown';
      final isRelay = localType == 'relay' || remoteType == 'relay';
      final rtt = (pairValues['currentRoundTripTime'] as num?)?.toDouble();
      double? loss;
      for (final report in reports) {
        if (report.type == 'inbound-rtp') {
          final v = valuesOf(report);
          final lost = (v['packetsLost'] as num?)?.toDouble();
          final received = (v['packetsReceived'] as num?)?.toDouble();
          if (lost != null && received != null && lost + received > 0) {
            final candidate = lost / (lost + received);
            loss = loss == null ? candidate : (loss + candidate) / 2;
          }
        }
      }
      int? videoBytes;
      for (final report in reports) {
        if (report.type == 'outbound-rtp') {
          final v = valuesOf(report);
          if (v['kind'] == 'video' || v['mediaType'] == 'video') {
            videoBytes = (v['bytesSent'] as num?)?.toInt();
            break;
          }
        }
      }
      final now = DateTime.now();
      double? videoKbps;
      if (videoBytes != null && _lastVideoBytesSent != null && _lastStatsAt != null) {
        final seconds = now.difference(_lastStatsAt!).inMilliseconds / 1000;
        if (seconds > 0) videoKbps = ((videoBytes - _lastVideoBytesSent!) * 8 / seconds) / 1000;
      }
      _lastVideoBytesSent = videoBytes ?? _lastVideoBytesSent;
      _lastStatsAt = now;

      final quality = (rtt != null && rtt > .35) || (loss != null && loss > .06)
          ? 'poor'
          : (rtt != null && rtt > .18) || (loss != null && loss > .025)
              ? 'fair' : 'good';
      _networkStats = CallNetworkStats(
        usingTurn: isRelay,
        localCandidateType: isRelay ? 'relay' : localType,
        bytesSent: (pairValues['bytesSent'] as num?)?.toInt() ?? 0,
        bytesReceived: (pairValues['bytesReceived'] as num?)?.toInt() ?? 0,
        roundTripMs: rtt == null ? null : (rtt * 1000).round(),
        packetLossPercent: loss == null ? null : loss * 100,
        videoKbps: videoKbps,
        quality: quality,
      );
      if (_video) await _adaptVideo(quality);
      notifyListeners();
    } catch (e) {
      debugPrint('WebRTC stats unavailable: $e');
    }
  }

  Future<void> _adaptVideo(String quality) async {
    final tracks = _local?.getVideoTracks() ?? <MediaStreamTrack>[];
    if (tracks.isEmpty) return;
    final track = tracks.first;
    // Hysteresis: only move one profile at a time and avoid renegotiation.
    final target = quality == 'poor' ? 0 : quality == 'fair' ? 1 : 2;
    if (target < _videoProfile) {
      _poorVideoSamples++;
      _goodVideoSamples = 0;
      if (_poorVideoSamples < 2) return;
    } else if (target > _videoProfile) {
      _goodVideoSamples++;
      _poorVideoSamples = 0;
      if (_goodVideoSamples < 3) return;
    } else {
      _poorVideoSamples = 0;
      _goodVideoSamples = 0;
      return;
    }
    _videoProfile = target;
    _poorVideoSamples = 0;
    _goodVideoSamples = 0;
    final constraints = switch (target) {
      0 => {'width': 320, 'height': 180, 'frameRate': 12},
      1 => {'width': 480, 'height': 270, 'frameRate': 15},
      _ => {'width': 640, 'height': 360, 'frameRate': 20},
    };
    try {
      await track.applyConstraints(constraints);
    } catch (e) {
      debugPrint('Adaptive video constraints not supported on this device: $e');
    }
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
        if (status == 'accepted') unawaited(CallToneService.instance.playAnswered());
        if (status == 'rejected' || status == 'ended' || status == 'missed') { unawaited(CallToneService.instance.playEnded()); unawaited(Future<void>.delayed(const Duration(milliseconds: 900), _reset)); }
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
    if (tracks.isNotEmpty) if (!kIsWeb && tracks.isNotEmpty) await Helper.switchCamera(tracks.first);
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
    await CallToneService.instance.stop();
    await _setNativeCallForeground(active: false);
    _statsTimer?.cancel();
    _statsTimer = null;
    _lastStatsAt = null;
    _lastVideoBytesSent = null;
    _videoProfile = 2;
    _poorVideoSamples = 0;
    _goodVideoSamples = 0;
    _networkStats = const CallNetworkStats();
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


class CallNetworkStats {
  final bool usingTurn;
  final String localCandidateType;
  final int? roundTripMs;
  final int bytesSent;
  final int bytesReceived;
  final double? packetLossPercent;
  final double? videoKbps;
  final String quality;

  const CallNetworkStats({
    this.usingTurn = false,
    this.localCandidateType = 'unknown',
    this.roundTripMs,
    this.bytesSent = 0,
    this.bytesReceived = 0,
    this.packetLossPercent,
    this.videoKbps,
    this.quality = 'unknown',
  });

  int get totalBytes => bytesSent + bytesReceived;
  String get transferredLabel {
    final mb = totalBytes / (1024 * 1024);
    return mb < 1 ? '${(totalBytes / 1024).toStringAsFixed(0)} KB' : '${mb.toStringAsFixed(2)} MB';
  }
  String get routeLabel => usingTurn ? 'TURN · retransmitiendo' : 'P2P · directo';
  String get qualityLabel => switch (quality) {
    'good' => 'Buena',
    'fair' => 'Media',
    'poor' => 'Débil',
    _ => 'Midiendo',
  };
}
