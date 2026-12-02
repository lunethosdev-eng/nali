import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:nali/services/player_controller.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Listen Together: host shares a room code; guests follow song + position
/// via Supabase Realtime broadcast on channel `listen_<CODE>`.
class ListenTogetherService extends ChangeNotifier {
  static final ListenTogetherService instance = ListenTogetherService._();
  ListenTogetherService._();

  String? roomCode;
  bool isHost = false;
  bool active = false;
  String? lastError;
  final List<String> peers = [];
  RealtimeChannel? _channel;
  Timer? _broadcast;
  bool _applyingRemote = false;
  final List<Map<String, dynamic>> chat = [];
  void Function(Map<String, dynamic>)? onChatMessage;

  String _code() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    return List.generate(6, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Future<String?> host() async {
    try {
      await leave();
      roomCode = _code();
      isHost = true;
      active = true;
      peers
        ..clear()
        ..add('Tú (host)');
      lastError = null;
      await _bindChannel();
      _startBroadcast();
      notifyListeners();
      return roomCode;
    } catch (e) {
      lastError = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<bool> join(String code) async {
    try {
      final c = code.trim().toUpperCase();
      if (c.length < 4) {
        lastError = 'Código inválido';
        notifyListeners();
        return false;
      }
      await leave();
      roomCode = c;
      isHost = false;
      active = true;
      peers
        ..clear()
        ..add('Host')
        ..add('Tú');
      lastError = null;
      await _bindChannel();
      notifyListeners();
      return true;
    } catch (e) {
      lastError = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<void> _bindChannel() async {
    final code = roomCode;
    if (code == null) return;
    try {
      final ch = SupabaseService.kokoro.channel(
        'listen_$code',
        opts: const RealtimeChannelConfig(self: true),
      );
      ch.onBroadcast(
        event: 'sync',
        callback: (payload) {
          if (isHost) return;
          _onRemoteSync(Map<String, dynamic>.from(payload));
        },
      );
      ch.onBroadcast(
        event: 'chat',
        callback: (payload) {
          final data = payload['payload'] is Map
              ? Map<String, dynamic>.from(payload['payload'] as Map)
              : Map<String, dynamic>.from(payload);
          chat.add(data);
          onChatMessage?.call(data);
          notifyListeners();
        },
      );
      ch.subscribe();
      _channel = ch;
    } catch (e) {
      debugPrint('listen_together channel: $e');
      lastError = 'Realtime no disponible: $e';
    }
  }

  void _onRemoteSync(Map<String, dynamic> raw) {
    if (_applyingRemote || !active || isHost) return;
    try {
      final data = raw['payload'] is Map
          ? Map<String, dynamic>.from(raw['payload'] as Map)
          : raw;
      final song = data['song'];
      final posMs = (data['position_ms'] as num?)?.toInt() ?? 0;
      final playing = data['playing'] == true;
      final pc = PlayerController.instance;
      _applyingRemote = true;
      () async {
        try {
          if (song is Map) {
            final map = Map<String, dynamic>.from(song);
            final cur = pc.current;
            final same = cur != null &&
                '${cur['id'] ?? cur['title']}' ==
                    '${map['id'] ?? map['title']}';
            if (!same) {
              await pc.playSong(map, forceRestart: true);
            }
          }
          final target = Duration(milliseconds: posMs);
          final drift = (pc.position - target).inMilliseconds.abs();
          if (drift > 1200) {
            await pc.seekTo(target);
          }
          if (playing && !pc.isPlaying) {
            await pc.resume();
          } else if (!playing && pc.isPlaying) {
            await pc.pause();
          }
        } catch (e) {
          debugPrint('listen_together apply: $e');
        } finally {
          _applyingRemote = false;
        }
      }();
    } catch (e) {
      debugPrint('listen_together remote: $e');
      _applyingRemote = false;
    }
  }

  void _startBroadcast() {
    _broadcast?.cancel();
    if (!isHost) return;
    _broadcast = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      _emit();
    });
  }

  Future<void> _emit() async {
    if (!isHost || !active || roomCode == null) return;
    final pc = PlayerController.instance;
    final song = pc.current;
    final payload = {
      'song': song == null
          ? null
          : {
              'id': song['id'],
              'title': song['title'],
              'artist': song['artist'],
              'cover_url': song['cover_url'] ?? song['animated_cover_url'],
              'audio_url': song['audio_url'] ?? song['stream_url'],
              'stream_url': song['stream_url'] ?? song['audio_url'],
              'provider': song['provider'] ?? song['source'],
              'duration_seconds': song['duration_seconds'],
            },
      'position_ms': pc.position.inMilliseconds,
      'playing': pc.isPlaying,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    try {
      await _channel?.sendBroadcastMessage(
        event: 'sync',
        payload: payload,
      );
    } catch (e) {
      debugPrint('listen_together emit: $e');
    }
  }

  Future<void> sendChat(String text, {String? name}) async {
    final msg = {
      'text': text.trim(),
      'name': name ?? (isHost ? 'Host' : 'Guest'),
      'ts': DateTime.now().millisecondsSinceEpoch,
      'me_token': isHost ? 'host' : 'guest',
    };
    if (msg['text'].toString().isEmpty) return;
    chat.add({...msg, 'me': true});
    notifyListeners();
    try {
      await _channel?.sendBroadcastMessage(event: 'chat', payload: msg);
    } catch (e) {
      debugPrint('listen chat: $e');
    }
  }

  Future<void> leave() async {
    _broadcast?.cancel();
    _broadcast = null;
    try {
      await _channel?.unsubscribe();
    } catch (_) {}
    _channel = null;
    active = false;
    isHost = false;
    roomCode = null;
    peers.clear();
    chat.clear();
    lastError = null;
    notifyListeners();
  }

  bool dualSession = false;
  void setDualSession(bool v) {
    dualSession = v;
    notifyListeners();
  }
}
