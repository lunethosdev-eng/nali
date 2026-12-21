import 'dart:math';
import 'package:audioplayers/audioplayers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/supabase_service.dart';

/// Centralized call audio: outgoing ringback, incoming ringtone and the
/// deliberately hidden three-tap connecty easter egg.
class CallToneService {
  CallToneService._();
  static final instance = CallToneService._();
  final AudioPlayer _player = AudioPlayer();
  int _connectyTapCount = 0;
  int _connectyIndex = 0;
  DateTime? _lastTap;
  static const _incomingKey = 'nali_incoming_call_tone';
  static const incomingTones = <String, String>{
    'nokia-ringtone': 'Nokia', 'bells': 'Bells', 'miss': 'Miss',
    'oshino': 'Oshino', 'pli': 'Pli', 'pulsi': 'Pulsi', 'turip': 'Turip',
    'overtime-timer': 'Overtime Timer', 'heart-boom': 'Heart Boom',
  };

  Future<void> playIncoming({bool preview = false, String? toneOverride}) async {
    final prefs = await SharedPreferences.getInstance();
    String id = toneOverride ?? prefs.getString(_incomingKey) ?? 'nokia-ringtone';
    try {
      final user = SupabaseService.currentUser;
      if (user != null) {
        final row = await SupabaseService.kokoro.from('nali_user_chat_preferences').select('incoming_tone').eq('user_id', user.id).maybeSingle();
        final serverTone = row?['incoming_tone']?.toString();
        if (serverTone != null && incomingTones.containsKey(serverTone)) id = serverTone;
      }
    } catch (_) {}
    final file = switch (id) {
      'heart-boom' => '#U200bHeart-Boom.mp3',
      'overtime-timer' => 'Overtime-Timer.mp3',
      _ => '$id.mp3',
    };
    await _player.stop();
    await _player.setReleaseMode(preview ? ReleaseMode.stop : ReleaseMode.loop);
    await _player.play(AssetSource('Sounds/incoming-calls/$file'));
  }

  Future<void> previewIncoming(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_incomingKey, id);
    await playIncoming(preview: true);
  }

  Future<void> playOutgoing() async {
    await _player.stop();
    await _player.setReleaseMode(ReleaseMode.loop);
    await _player.play(const AssetSource('Sounds/calling/conecty1.mp3'));
  }

  Future<void> tapConnectyEasterEgg() async {
    final now = DateTime.now();
    if (_lastTap == null || now.difference(_lastTap!) > const Duration(seconds: 2)) {
      _connectyTapCount = 0;
    }
    _lastTap = now;
    _connectyTapCount++;
    if (_connectyTapCount < 3) return;
    _connectyTapCount = 0;
    _connectyIndex = (_connectyIndex + 1) % 3;
    await _player.stop();
    await _player.setReleaseMode(ReleaseMode.loop);
    await _player.play(AssetSource('Sounds/calling/conecty${_connectyIndex + 1}.mp3'));
  }

  Future<void> playAnswered() async {
    await stop();
    await _player.setReleaseMode(ReleaseMode.stop);
    await _player.play(const AssetSource('Sounds/answercall/answercall.mp3'));
  }

  Future<void> playEnded() async {
    await stop();
    await _player.setReleaseMode(ReleaseMode.stop);
    await _player.play(const AssetSource('Sounds/canclecallorendcall/rejectcallorendcall.mp3'));
  }

  Future<void> stop() => _player.stop();
  Future<void> dispose() => _player.dispose();
}
