import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/listen_together_service.dart';
import 'package:nali/services/supabase_service.dart';

const _card = Color(0xff1c1c1e);
const _red = Color(0xfffc3c44);

/// Mientras seas host, mantiene viva la sala; al salir la borra.
void _keepAlive(String code) {
  Timer.periodic(const Duration(seconds: 30), (timer) async {
    final svc = ListenTogetherService.instance;
    final rooms = SupabaseService.kokoro.from('nali_rooms');
    try {
      if (svc.active && svc.isHost && svc.roomCode == code) {
        await rooms.update({'last_seen': DateTime.now().toUtc().toIso8601String()}).eq('code', code);
      } else {
        timer.cancel();
        await rooms.delete().eq('code', code);
      }
    } catch (e) {
      debugPrint('sala: $e');
    }
  });
}

class NaliRoomsLobby extends StatefulWidget {
  const NaliRoomsLobby({super.key});
  @override
  State<NaliRoomsLobby> createState() => _NaliRoomsLobbyState();
}

class _NaliRoomsLobbyState extends State<NaliRoomsLobby> {
  final _name = TextEditingController(), _code = TextEditingController();
  List<Map<String, dynamic>> _rooms = [];
  bool _public = true, _busy = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final since = DateTime.now().toUtc().subtract(const Duration(minutes: 2)).toIso8601String();
      final rows = await SupabaseService.kokoro.from('nali_rooms').select('code,name')
          .eq('is_public', true).gte('last_seen', since).order('last_seen', ascending: false).limit(30);
      if (mounted) setState(() => _rooms = List<Map<String, dynamic>>.from(rows));
    } catch (e) {
      if (mounted) setState(() => _notice = 'No se pudieron cargar las salas: $e');
    }
  }

  Future<void> _guard(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _notice = null; });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _notice = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() => _guard(() async {
        final svc = ListenTogetherService.instance;
        final name = _name.text.trim().isEmpty ? 'Sala de música' : _name.text.trim();
        final isPublic = _public;
        final code = await svc.host();
        if (code == null) throw Exception(svc.lastError ?? 'No se pudo crear');
        try {
          await SupabaseService.kokoro.from('nali_rooms').insert({'code': code, 'name': name, 'is_public': isPublic});
        } catch (_) {
          await svc.leave();
          rethrow;
        }
        _keepAlive(code);
      });

  Future<void> _join(String input) => _guard(() async {
        final found = await SupabaseService.kokoro.rpc('nali_join_room', params: {'p_key': input.trim().toUpperCase()});
        if (found == null) throw Exception('Sala no encontrada o invitación ya usada.');
        await ListenTogetherService.instance.join(found as String);
      });

  InputDecoration _input(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Colors.white38),
        filled: true,
        fillColor: Colors.white10,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      );

  Widget _box(List<Widget> children) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(24)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _title(String text) => Text(text, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800));

  @override
  Widget build(BuildContext context) => Column(children: [
        _box([
          _title('Nueva sala'),
          const SizedBox(height: 10),
          TextField(controller: _name, maxLength: 40, style: const TextStyle(color: Colors.white), decoration: _input('Nombre de la sala')),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Pública'), icon: Icon(Icons.public_rounded)),
              ButtonSegment(value: false, label: Text('Privada'), icon: Icon(Icons.lock_rounded)),
            ],
            selected: {_public},
            onSelectionChanged: (s) => setState(() => _public = s.first),
            style: SegmentedButton.styleFrom(foregroundColor: Colors.white, selectedForegroundColor: Colors.white, selectedBackgroundColor: _red),
          ),
          const SizedBox(height: 10),
          FilledButton(onPressed: _busy ? null : _create, style: FilledButton.styleFrom(backgroundColor: _red), child: const Text('Crear sala')),
        ]),
        _box([
          TextField(controller: _code, textCapitalization: TextCapitalization.characters, style: const TextStyle(color: Colors.white),
              onSubmitted: _join, decoration: _input('Código o invitación')),
          TextButton(onPressed: _busy ? null : () => _join(_code.text), child: const Text('Entrar')),
          if (_notice != null) Text(_notice!, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
        ]),
        _box([
          Row(children: [
            Expanded(child: _title('Salas públicas')),
            IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded, color: Colors.white70)),
          ]),
          if (_rooms.isEmpty) const Text('No hay salas abiertas ahora.', style: TextStyle(color: Colors.white38)),
          for (final room in _rooms)
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(backgroundColor: _red, child: Icon(Icons.graphic_eq_rounded, color: Colors.white)),
                title: Text('${room['name']}', style: const TextStyle(color: Colors.white)),
                subtitle: Text('${room['code']}', style: const TextStyle(color: Colors.white38)),
                trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
                onTap: () => _join('${room['code']}'),
              ),
            ),
        ]),
      ]);
}

/// Copia una invitación que solo sirve una vez.
class NaliInviteButton extends StatelessWidget {
  const NaliInviteButton({super.key});

  Future<void> _invite(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();
    final token = List.generate(12, (_) => chars[random.nextInt(chars.length)]).join();
    try {
      await SupabaseService.kokoro.from('nali_room_invites').insert({'token': token, 'code': ListenTogetherService.instance.roomCode});
      await Clipboard.setData(ClipboardData(text: token));
      messenger.showSnackBar(const SnackBar(content: Text('Invitación de un solo uso copiada.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('No se pudo crear la invitación: $e')));
    }
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: () => _invite(context),
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: const Text('Invitación de un solo uso'),
      );
}
