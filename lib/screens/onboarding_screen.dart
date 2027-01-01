import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/settings_service.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late final PageController _pages;
  final _nick = TextEditingController();
  final _user = TextEditingController();
  final _friend = TextEditingController();
  final _artists = <String>{};
  List<Map<String, dynamic>> _deezer = [];
  List<Map<String, dynamic>> _people = [];
  final _sent = <String>{};
  int _step = 0;
  bool _busy = false;
  bool _glass = false;
  String? _error;
  static const _last = 7;
  SupabaseClient get _db => SupabaseService.kokoro;

  @override
  void initState() {
    super.initState();
    final meta = _db.auth.currentUser?.userMetadata;
    if (meta?['basics'] == true) {
      _step = 2; // Nickname y usuario ya se pidieron al crear la cuenta.
      _user.text = '${meta?['username'] ?? ''}';
    }
    _pages = PageController(initialPage: _step);
    _loadArtists('');
    SettingsService.instance.setFlag('ui_liquid_glass', false); // Apagado por defecto.
  }

  @override
  void dispose() {
    for (final c in [_pages, _nick, _user, _friend]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadArtists(String q) async {
    try {
      final uri = q.isEmpty
          ? Uri.https('api.deezer.com', '/chart/0/artists', {'limit': '30'})
          : Uri.https('api.deezer.com', '/search/artist', {'q': q, 'limit': '30'});
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      final data = List<Map<String, dynamic>>.from(jsonDecode(res.body)['data'] as List);
      if (mounted) setState(() => _deezer = data);
    } catch (_) {}
  }

  Future<void> _next() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_step == 0) {
        if (_nick.text.trim().isEmpty) throw 'Escribe un nickname.';
        await SupabaseService.updateProfile(displayName: _nick.text.trim());
      } else if (_step == 1) {
        final name = _user.text.trim().toLowerCase();
        if (!RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(name)) throw 'Usa de 3 a 20 letras, números, punto o guion bajo.';
        final mine = await _db.from('profiles').select('username').eq('id', _db.auth.currentUser!.id).maybeSingle();
        if (mine?['username'] != name && !await SupabaseService.isUsernameAvailable(name)) throw 'Ese usuario ya está ocupado.';
        await SupabaseService.updateProfile(username: name);
      } else if (_step == _last) {
        await _db.auth.updateUser(UserAttributes(data: {'onboarded': true, 'favorite_artists': _artists.toList()}));
        if (mounted) Navigator.pushReplacementNamed(context, '/firstpage');
        return;
      }
      _step++;
      await _pages.animateToPage(_step, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _search(String q) async {
    final clean = q.trim().toLowerCase().replaceAll('@', '');
    if (clean.length < 2) return;
    try {
      final rows = await _db.from('profiles').select('id,username,display_name,avatar_url').ilike('username', '%$clean%').neq('id', _db.auth.currentUser!.id).limit(10);
      if (mounted) setState(() => _people = List<Map<String, dynamic>>.from(rows));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _add(String id) async {
    try {
      await _db.from('friendships').insert({'requester_id': _db.auth.currentUser!.id, 'addressee_id': id, 'status': 'pending'});
      if (mounted) setState(() => _sent.add(id));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _background() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1440, imageQuality: 80);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    await SettingsService.instance.setHomeBackgroundDataUrl('data:image/jpeg;base64,${base64Encode(bytes)}');
    if (mounted) setState(() {});
  }

  InputDecoration _field(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Colors.white38),
        filled: true,
        fillColor: Colors.white10,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
      );

  Widget _page(String title, String subtitle, List<Widget> children) => ListView(
        padding: const EdgeInsets.fromLTRB(26, 24, 26, 24),
        children: [
          Text(title, style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -1)),
          const SizedBox(height: 8),
          Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 15)),
          const SizedBox(height: 28),
          ...children,
        ],
      );

  @override
  Widget build(BuildContext context) {
    const white = TextStyle(color: Colors.white);
    final base = _nick.text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final avatar = (_db.auth.currentUser?.userMetadata?['avatar_url'] ?? '').toString();
    return Scaffold(
      backgroundColor: const Color(0xff09090d),
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 16, 26, 0),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: (_step + 1) / (_last + 1)),
              duration: const Duration(milliseconds: 450),
              builder: (_, v, __) => LinearProgressIndicator(value: v, minHeight: 4, color: Colors.white, backgroundColor: Colors.white12, borderRadius: BorderRadius.circular(4)),
            ),
          ),
          Expanded(
            child: PageView(controller: _pages, physics: const NeverScrollableScrollPhysics(), children: [
              _page('¿Cómo te llamas?', 'Elige tu nickname.', [
                TextField(controller: _nick, style: white, maxLength: 30, decoration: _field('Nickname')),
              ]),
              _page('Tu usuario', 'Así te encontrarán tus amigos.', [
                TextField(controller: _user, style: white, decoration: _field('usuario')),
                const SizedBox(height: 12),
                if (base.length >= 2)
                  Wrap(spacing: 8, children: [
                    for (final s in [base, '${base}_nali', '$base.music'])
                      ActionChip(label: Text('@$s'), onPressed: () => _user.text = s),
                  ]),
              ]),
              _page('Tu perfil', 'Foto, banner y personalización.', [
                Center(child: CircleAvatar(radius: 56, backgroundImage: avatar.isEmpty ? null : NetworkImage(avatar), child: avatar.isEmpty ? const Icon(Icons.person, size: 48) : null)),
                const SizedBox(height: 20),
                OutlinedButton(onPressed: () => Navigator.pushNamed(context, '/profile_edit'), child: const Text('Editar foto y banner')),
              ]),
              _page('Tus artistas', 'Elige los que te gustan.', [
                TextField(style: white, decoration: _field('Buscar artista'), onSubmitted: _loadArtists),
                const SizedBox(height: 16),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  for (final a in _deezer)
                    FilterChip(
                      avatar: CircleAvatar(backgroundImage: NetworkImage('${a['picture_medium']}')),
                      label: Text('${a['name']}'),
                      selected: _artists.contains('${a['name']}'),
                      onSelected: (on) => setState(() => on ? _artists.add('${a['name']}') : _artists.remove('${a['name']}')),
                    ),
                ]),
              ]),
              _page('Tus amigos', '¿Ya están en Nali? Búscalos por usuario.', [
                TextField(controller: _friend, style: white, decoration: _field('@usuario'), onSubmitted: _search),
                for (final p in _people)
                  ListTile(
                    title: Text('${p['display_name'] ?? p['username']}', style: white),
                    subtitle: Text('@${p['username']}', style: const TextStyle(color: Colors.white54)),
                    trailing: TextButton(onPressed: _sent.contains(p['id']) ? null : () => _add('${p['id']}'), child: Text(_sent.contains(p['id']) ? 'Enviada' : 'Agregar')),
                  ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  icon: const Icon(Icons.ios_share),
                  label: const Text('Invitar amigos'),
                  onPressed: () => SharePlus.instance.share(ShareParams(text: 'Agrégame en Nali, ya estoy: @${_user.text.trim()}')),
                ),
              ]),
              _page('Tu fondo', 'Se usará en toda la app.', [
                FilledButton.tonal(onPressed: _background, child: const Text('Elegir imagen')),
              ]),
              _page('Liquid Glass', 'Beta. Puedes cambiarlo cuando quieras.', [
                SwitchListTile(
                  title: const Text('Activar Liquid Glass', style: white),
                  value: _glass,
                  onChanged: (v) {
                    setState(() => _glass = v);
                    SettingsService.instance.setFlag('ui_liquid_glass', v);
                  },
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 400),
                  child: !_glass
                      ? const SizedBox(width: double.infinity)
                      : Column(children: [
                          for (final p in const [
                            ('low', 'Ahorro', 'Menos efectos, más batería.'),
                            ('balanced', 'Equilibrado', 'Recomendado.'),
                            ('high', 'Alto', 'Todos los efectos.'),
                          ])
                            ListTile(
                              title: Text(p.$2, style: white),
                              subtitle: Text(p.$3, style: const TextStyle(color: Colors.white54)),
                              trailing: SettingsService.instance.performanceProfile == p.$1 ? const Icon(Icons.check_circle, color: Colors.white) : null,
                              onTap: () async {
                                await SettingsService.instance.setPerformanceProfile(p.$1);
                                if (mounted) setState(() {});
                              },
                            ),
                        ]),
                ),
              ]),
              Center(
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(_step == _last),
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 1100),
                  curve: Curves.elasticOut,
                  builder: (_, v, child) => Transform.scale(scale: v, child: child),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    CircleAvatar(radius: 64, backgroundImage: avatar.isEmpty ? null : NetworkImage(avatar), child: avatar.isEmpty ? const Icon(Icons.person, size: 56) : null),
                    const SizedBox(height: 24),
                    Text('Bienvenido,\n@${_user.text.trim()}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)),
                  ]),
                ),
              ),
            ]),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 26), child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent))),
          Padding(
            padding: const EdgeInsets.all(20),
            child: SizedBox(
              width: double.infinity,
              height: 54,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, shape: const StadiumBorder()),
                onPressed: _busy ? null : _next,
                child: Text(_step == _last ? 'Entrar a Nali' : 'Continuar'),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
