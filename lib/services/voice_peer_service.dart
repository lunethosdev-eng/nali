import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:nali/services/listen_together_service.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Voz P2P (WebRTC) para Escuchar juntos.
/// Señalización por Supabase Realtime broadcast en el canal de la sala.
class VoicePeerService extends ChangeNotifier {
  VoicePeerService._();
  static final instance = VoicePeerService._();

  RTCPeerConnection? _pc;
  MediaStream? _local;
  MediaStream? _remote;
  RealtimeChannel? _signal;
  bool micEnabled = false;
  bool connected = false;
  String? lastError;
  final List<RTCIceCandidate> _pendingIce = [];

  MediaStream? get remoteStream => _remote;
  MediaStream? get localStream => _local;

  static const _ice = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ]
  };

  Future<bool> ensureMicPermission() async {
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  Future<void> start({required bool asHost}) async {
    lastError = null;
    final ok = await ensureMicPermission();
    if (!ok) {
      lastError = 'Permiso de micrófono denegado';
      notifyListeners();
      return;
    }
    final room = ListenTogetherService.instance.roomCode;
    if (room == null || !ListenTogetherService.instance.active) {
      lastError = 'Entra a una sala primero';
      notifyListeners();
      return;
    }

    await stop();
    try {
      _local = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });
      micEnabled = true;

      _pc = await createPeerConnection(_ice);
      for (final track in _local!.getTracks()) {
        await _pc!.addTrack(track, _local!);
      }

      _pc!.onIceCandidate = (c) {
        if (c.candidate == null) return;
        _sendSignal({
          'type': 'ice',
          'candidate': c.candidate,
          'sdpMid': c.sdpMid,
          'sdpMLineIndex': c.sdpMLineIndex,
        });
      };

      _pc!.onConnectionState = (s) {
        connected = s ==
                RTCPeerConnectionState.RTCPeerConnectionStateConnected ||
            s == RTCPeerConnectionState.RTCPeerConnectionStateCompleted;
        notifyListeners();
      };

      _pc!.onTrack = (ev) {
        if (ev.streams.isNotEmpty) {
          _remote = ev.streams.first;
          notifyListeners();
        }
      };

      _bindSignal(room);

      if (asHost) {
        final offer = await _pc!.createOffer({'offerToReceiveAudio': 1});
        await _pc!.setLocalDescription(offer);
        await _sendSignal({
          'type': 'offer',
          'sdp': offer.sdp,
          'sdpType': offer.type,
        });
      }

      notifyListeners();
    } catch (e, st) {
      debugPrint('VoicePeer start: $e\n$st');
      lastError = e.toString();
      await stop();
      notifyListeners();
    }
  }

  void _bindSignal(String room) {
    try {
      final ch = SupabaseService.kokoro.channel(
        'listen_voice_$room',
        opts: const RealtimeChannelConfig(self: false),
      );
      ch.onBroadcast(
        event: 'webrtc',
        callback: (payload) {
          final data = payload['payload'] is Map
              ? Map<String, dynamic>.from(payload['payload'] as Map)
              : Map<String, dynamic>.from(payload);
          _onSignal(data);
        },
      );
      ch.subscribe();
      _signal = ch;
    } catch (e) {
      debugPrint('voice signal bind: $e');
    }
  }

  Future<void> _sendSignal(Map<String, dynamic> msg) async {
    try {
      await _signal?.sendBroadcastMessage(event: 'webrtc', payload: msg);
    } catch (e) {
      debugPrint('voice signal send: $e');
    }
  }

  Future<void> _onSignal(Map<String, dynamic> msg) async {
    final pc = _pc;
    if (pc == null) return;
    final type = msg['type']?.toString();
    try {
      if (type == 'offer') {
        await pc.setRemoteDescription(
          RTCSessionDescription(msg['sdp']?.toString(), 'offer'),
        );
        for (final c in _pendingIce) {
          await pc.addCandidate(c);
        }
        _pendingIce.clear();
        final answer = await pc.createAnswer({'offerToReceiveAudio': 1});
        await pc.setLocalDescription(answer);
        await _sendSignal({
          'type': 'answer',
          'sdp': answer.sdp,
          'sdpType': answer.type,
        });
      } else if (type == 'answer') {
        await pc.setRemoteDescription(
          RTCSessionDescription(msg['sdp']?.toString(), 'answer'),
        );
        for (final c in _pendingIce) {
          await pc.addCandidate(c);
        }
        _pendingIce.clear();
      } else if (type == 'ice') {
        final cand = RTCIceCandidate(
          msg['candidate']?.toString(),
          msg['sdpMid']?.toString(),
          msg['sdpMLineIndex'] as int?,
        );
        final remote = await pc.getRemoteDescription();
        if (remote == null) {
          _pendingIce.add(cand);
        } else {
          await pc.addCandidate(cand);
        }
      }
    } catch (e) {
      debugPrint('voice onSignal: $e');
    }
  }

  Future<void> setMicEnabled(bool enabled) async {
    micEnabled = enabled;
    final tracks = _local?.getAudioTracks() ?? [];
    for (final t in tracks) {
      t.enabled = enabled;
    }
    notifyListeners();
  }

  Future<void> stop() async {
    try {
      await _signal?.unsubscribe();
    } catch (_) {}
    _signal = null;
    try {
      await _pc?.close();
    } catch (_) {}
    _pc = null;
    try {
      await _local?.dispose();
    } catch (_) {}
    _local = null;
    _remote = null;
    connected = false;
    micEnabled = false;
    _pendingIce.clear();
    notifyListeners();
  }
}
