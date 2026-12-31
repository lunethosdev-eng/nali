import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/services/chat_weather_service.dart';
import 'package:nali/widgets/weather_fx.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Foreground-only live location sharing. Permission is requested only after
/// the user explicitly taps Enable; no background location service is started.
class PrivateFriendsMapScreen extends StatefulWidget {
  const PrivateFriendsMapScreen({super.key});
  @override
  State<PrivateFriendsMapScreen> createState() => _PrivateFriendsMapScreenState();
}

class _PrivateFriendsMapScreenState extends State<PrivateFriendsMapScreen> with WidgetsBindingObserver {
  final _db = Supabase.instance.client;
  StreamSubscription<Position>? _positionSubscription;
  RealtimeChannel? _channel;
  List<Map<String, dynamic>> _friends = [];
  List<Map<String, dynamic>> _locations = [];
  Map<String, Map<String, dynamic>> _profiles = {};
  Set<String> _allowedFriendIds = {};
  Position? _myPosition;
  String _shareMode = 'selected';
  bool _sharing = false;
  bool _hasLocationRow = false;
  final Battery _battery = Battery();
  bool _shareBattery = false;
  bool _shareTopArtist = false;
  bool _shareTopSong = false;
  bool _shareListeningHours = false;
  int? _batteryPercent;
  String? _topArtist;
  String? _topSong;
  bool _loading = true;
  String? _error;
  String? get _uid => _db.auth.currentUser?.id;

  @override
  void initState() {
    super.initState(); _loadSky();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _channel = _db.channel('nali-friend-locations-${_uid ?? 'guest'}')
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'friend_locations', callback: (_) {
        if (mounted) _loadLocations();
      }).subscribe();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _sharing) _stopSharing();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _positionSubscription?.cancel();
    if (_sharing && _uid != null) {
      unawaited(_db.from('friend_locations').update({'sharing_enabled': false, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('user_id', _uid!));
    }
    if (_channel != null) _db.removeChannel(_channel!);
    super.dispose();
  }

  Future<void> _load() async {
    if (_uid == null) { setState(() { _loading = false; _error = 'Inicia sesión para usar el mapa privado.'; }); return; }
    setState(() { _loading = true; _error = null; });
    try {
      final links = await _db.from('friendships').select('requester_id,addressee_id').eq('status', 'accepted').or('requester_id.eq.$_uid,addressee_id.eq.$_uid');
      final ids = <String>{};
      ids.add(_uid!);
      for (final row in links) {
        final other = row['requester_id'] == _uid ? row['addressee_id'] : row['requester_id'];
        if (other is String) ids.add(other);
      }
      final profiles = ids.isEmpty ? <dynamic>[] : await _db.from('profiles').select('id,username,display_name,avatar_url').inFilter('id', ids.toList());
      _friends = profiles.map((e) => Map<String, dynamic>.from(e)).toList();
      _profiles = {for (final p in _friends) p['id'].toString(): p};
      final own = await _db.from('friend_locations').select('share_mode,allowed_friend_ids,sharing_enabled,share_battery,battery_percent,share_top_artist,top_artist,share_top_song,top_song,share_listening_hours').eq('user_id', _uid!).maybeSingle();
      _hasLocationRow = own != null;
      if (own != null) {
        _shareMode = (own['share_mode'] ?? 'selected').toString();
        _allowedFriendIds = ((own['allowed_friend_ids'] as List?) ?? const []).map((e) => e.toString()).toSet();
        _sharing = own['sharing_enabled'] == true;
        _shareBattery = own['share_battery'] == true;
        _batteryPercent = (own['battery_percent'] as num?)?.toInt();
        _shareTopArtist = own['share_top_artist'] == true;
        _topArtist = own['top_artist']?.toString();
        _shareTopSong = own['share_top_song'] == true;
        _topSong = own['top_song']?.toString();
        _shareListeningHours = own['share_listening_hours'] == true;
      }
      await _loadLocations();
      if (_sharing) await _resumeForegroundSharing();
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo cargar el mapa privado: $e');
    } finally { if (mounted) setState(() => _loading = false); }
  }

  Future<void> _loadLocations() async {
    try {
      final rows = await _db.from('friend_locations').select('user_id,latitude,longitude,sharing_enabled,share_mode,allowed_friend_ids,updated_at,share_battery,battery_percent,share_top_artist,top_artist,share_top_song,top_song,share_listening_hours,listening_hours').eq('sharing_enabled', true);
      if (!mounted) return;
      setState(() => _locations = rows.map((e) => Map<String, dynamic>.from(e)).toList());
    } catch (_) {}
  }

  Future<void> _resumeForegroundSharing() async {
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.whileInUse || permission == LocationPermission.always) {
      try {
        final position = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
        await _savePosition(position);
        await _startPositionStream();
      } catch (e) { if (mounted) _message('No se pudo reanudar la ubicación: $e'); }
    } else {
      await _stopSharing();
    }
  }

  Future<void> _startPositionStream() async {
    await _positionSubscription?.cancel();
    _positionSubscription = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 35)).listen((position) {
      _savePosition(position);
    }, onError: (Object error) { if (mounted) _message('Se detuvo la actualización de ubicación: $error'); });
  }

  Future<bool> _requestLocationPermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      if (mounted) _message('Activa la ubicación del dispositivo para compartir tu posición.');
      return false;
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      if (mounted) _message('No se concedió el permiso de ubicación. El mapa seguirá sin compartir tu posición.');
      return false;
    }
    return true;
  }

  Future<void> _startSharing() async {
    if (_uid == null || _sharing) return;
    if (!await _requestLocationPermission()) return;
    try {
      final position = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
      await _savePosition(position);
      await _startPositionStream();
      if (mounted) setState(() { _myPosition = position; _sharing = true; _hasLocationRow = true; });
      _message('Ubicación compartida mientras mantengas abierto el mapa.');
    } catch (e) { if (mounted) _message('No se pudo activar la ubicación: $e'); }
  }

  Future<void> _savePosition(Position position) async {
    final uid = _uid;
    if (uid == null) return;
    try {
      await _db.from('friend_locations').upsert({
        'user_id': uid,
        'latitude': position.latitude,
        'longitude': position.longitude,
        'sharing_enabled': true,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'share_mode': _shareMode,
        'allowed_friend_ids': _allowedFriendIds.toList(),
        'share_music': _shareTopArtist || _shareTopSong || _shareListeningHours,
        'share_battery': _shareBattery,
        'battery_percent': _shareBattery ? await _battery.batteryLevel : null,
        'share_top_artist': _shareTopArtist,
        'top_artist': _shareTopArtist ? _topArtist : null,
        'share_top_song': _shareTopSong,
        'top_song': _shareTopSong ? _topSong : null,
        'share_listening_hours': _shareListeningHours,
      }, onConflict: 'user_id');
      if (mounted) setState(() { _myPosition = position; _sharing = true; _hasLocationRow = true; });
    } catch (e) { if (mounted) _message('No se pudo guardar tu ubicación: $e'); }
  }

  Future<void> _stopSharing() async {
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    final uid = _uid;
    if (uid != null) {
      try { await _db.from('friend_locations').update({'sharing_enabled': false, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('user_id', uid); }
      catch (e) { if (mounted) _message('No se pudo detener el uso compartido: $e'); }
    }
    if (mounted) setState(() => _sharing = false);
    await _loadLocations();
  }

  Future<void> _savePrivacy() async {
    final uid = _uid;
    if (uid == null) return;
    if (!_hasLocationRow) { _message('Activa primero el uso compartido para guardar la configuración de privacidad.'); return; }
    try {
      if (_shareBattery) _batteryPercent = await _battery.batteryLevel;
      if (_shareTopArtist || _shareTopSong) {
        final summary = Map<String, dynamic>.from(await _db.rpc('get_my_listening_summary') as Map);
        if (_shareTopArtist) _topArtist = summary['top_artist']?.toString();
        if (_shareTopSong) _topSong = summary['top_song']?.toString();
      }
      var listeningHours = 0.0;
      if (_shareListeningHours) {
        final total = await _db.rpc('get_my_listening_hours');
        listeningHours = (total as num?)?.toDouble() ?? 0;
      }
      await _db.from('friend_locations').update({'listening_hours': _shareListeningHours ? listeningHours : 0, 'share_mode': _shareMode, 'allowed_friend_ids': _allowedFriendIds.toList(), 'share_battery': _shareBattery, 'battery_percent': _shareBattery ? _batteryPercent : null, 'share_top_artist': _shareTopArtist, 'top_artist': _shareTopArtist ? _topArtist : null, 'share_top_song': _shareTopSong, 'top_song': _shareTopSong ? _topSong : null, 'share_listening_hours': _shareListeningHours, 'share_music': _shareTopArtist || _shareTopSong || _shareListeningHours, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('user_id', uid);
      if (mounted) _message('Privacidad actualizada.');
      await _loadLocations();
      if (_sharing) await _resumeForegroundSharing();
    } catch (e) { if (mounted) _message('No se pudo guardar la privacidad: $e'); }
  }

  static int _mapStyle = 0;

  Widget _blueTiles(BuildContext context, Widget tile, TileImage image) => ColorFiltered(
        colorFilter: const ColorFilter.mode(Color(0xff5b6fb8), BlendMode.multiply),
        child: tile,
      );

  void _showPrivacySheet() {
    showModalBottomSheet<void>(context: context, isScrollControlled: true, backgroundColor: const Color(0xff17181e), shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))), builder: (ctx) => SafeArea(child: StatefulBuilder(builder: (ctx, refresh) => SizedBox(height: MediaQuery.of(ctx).size.height * .78, child: ListView(padding: const EdgeInsets.fromLTRB(20, 18, 20, 24), children: [
      Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(8)))),
      const SizedBox(height: 18), const Text('Privacidad del mapa', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700)),
      const SizedBox(height: 5), const Text('Controla quién puede verte y qué datos aparecen en tu perfil del mapa.', style: TextStyle(color: Colors.white60, height: 1.4)),
      const SizedBox(height: 16),
      _card([
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Compartir ubicación', style: TextStyle(color: Colors.white)), value: _sharing, onChanged: (v) async { Navigator.pop(ctx); if (v) { await _startSharing(); } else { await _stopSharing(); } }),
      ]),
      _card([
      DropdownButtonFormField<String>(initialValue: _shareMode, dropdownColor: const Color(0xff25252d), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Quién puede ver mi ubicación', labelStyle: TextStyle(color: Colors.white54)), items: const [DropdownMenuItem(value: 'selected', child: Text('Solo amigos seleccionados')), DropdownMenuItem(value: 'all_friends', child: Text('Todos mis amigos'))], onChanged: (v) => refresh(() => _shareMode = v ?? 'selected')),
      if (_shareMode == 'selected') ...[const SizedBox(height: 8), ..._friends.where((f) => f['id'] != _uid).map((friend) { final id = friend['id'].toString(); return CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, value: _allowedFriendIds.contains(id), activeColor: const Color(0xffc6a5ff), title: Text('@${friend['username'] ?? 'usuario'}', style: const TextStyle(color: Colors.white)), onChanged: (v) => refresh(() { if (v == true) { _allowedFriendIds.add(id); } else { _allowedFriendIds.remove(id); } })); })],
      ]),
      const Text('Información que compartes', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      _card([
      SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Batería', style: TextStyle(color: Colors.white70)), value: _shareBattery, onChanged: (v) => refresh(() => _shareBattery = v)),
      SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Artista más escuchado', style: TextStyle(color: Colors.white70)), value: _shareTopArtist, onChanged: (v) => refresh(() => _shareTopArtist = v)),
      SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Canción más reproducida', style: TextStyle(color: Colors.white70)), value: _shareTopSong, onChanged: (v) => refresh(() => _shareTopSong = v)),
      SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Horas de escucha', style: TextStyle(color: Colors.white70)), value: _shareListeningHours, onChanged: (v) => refresh(() => _shareListeningHours = v)),
      ]),
      FilledButton(onPressed: () async { Navigator.pop(ctx); await _savePrivacy(); }, child: const Text('Guardar cambios')),
    ])))));
  }

  ({int code, double temp, double wind})? _friendSky;

  Future<void> _showMapProfile(Map<String, dynamic> row) async {
    final profile = _profiles[row['user_id'].toString()] ?? <String, dynamic>{};
    final avatar = (profile['avatar_url'] ?? '').toString();
    final name = (profile['display_name'] ?? profile['username'] ?? 'Amigo').toString();
    // Clima en las coordenadas que esa persona ya comparte.
    try {
      final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': '${row['latitude']}',
        'longitude': '${row['longitude']}',
        'current': 'temperature_2m,weather_code,wind_speed_10m',
      });
      final res = await http.get(uri).timeout(const Duration(seconds: 5));
      final c = jsonDecode(res.body)['current'] as Map;
      if (mounted) {
        setState(() => _friendSky = (
              code: (c['weather_code'] as num).toInt(),
              temp: (c['temperature_2m'] as num).toDouble(),
              wind: (c['wind_speed_10m'] as num).toDouble(),
            ));
      }
    } catch (_) {}
    if (!mounted) return;
    final stats = <(IconData, String, String)>[
      if (row['share_battery'] == true && row['battery_percent'] != null)
        (Icons.battery_5_bar_rounded, 'Batería', '${row['battery_percent']}%'),
      if (row['share_listening_hours'] == true)
        (Icons.headphones_rounded, 'Escuchado', '${((row['listening_hours'] as num?) ?? 0).toStringAsFixed(1)} h'),
      if (row['share_top_artist'] == true && (row['top_artist'] ?? '').toString().isNotEmpty)
        (Icons.mic_rounded, 'Artista top', row['top_artist'].toString().replaceAll(' - Topic', '')),
      if (row['share_top_song'] == true && (row['top_song'] ?? '').toString().isNotEmpty)
        (Icons.music_note_rounded, 'Canción top', row['top_song'].toString()),
    ];
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: LiquidGlass(
            borderRadius: BorderRadius.circular(30),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                CircleAvatar(
                  radius: 36,
                  backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
                  child: avatar.isEmpty ? const Icon(Icons.person_outline) : null,
                ),
                const SizedBox(height: 10),
                Text(name, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                if (_friendSky != null)
                  Text('${_friendSky!.temp.round()}° donde está', style: const TextStyle(color: Colors.white60)),
                const SizedBox(height: 16),
                if (stats.isEmpty)
                  const Text('Solo comparte su ubicación.', style: TextStyle(color: Colors.white54)),
                LayoutBuilder(
                  builder: (_, box) => Wrap(spacing: 10, runSpacing: 10, children: [
                    for (final (icon, label, value) in stats)
                      Container(
                        width: (box.maxWidth - 10) / 2,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(18)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Icon(icon, color: Colors.white70, size: 18),
                          const SizedBox(height: 8),
                          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                          Text(label, style: const TextStyle(color: Colors.white54, fontSize: 11)),
                        ]),
                      ),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
    if (mounted) setState(() => _friendSky = null);
  }

  Widget _card(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Material(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ),
      );

  void _message(String value) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value))); }

  @override
  Widget build(BuildContext context) {
    final fallback = LatLng(13.7942, -88.8965);
    final first = _locations.isNotEmpty ? LatLng((_locations.first['latitude'] as num).toDouble(), (_locations.first['longitude'] as num).toDouble()) : fallback;
    final center = _myPosition != null ? LatLng(_myPosition!.latitude, _myPosition!.longitude) : first;
    return Scaffold(
      backgroundColor: const Color(0xff0b0b0e),
      body: Stack(children: [
        Positioned.fill(child: _loading ? const Center(child: CircularProgressIndicator()) : _error != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: const TextStyle(color: Colors.white70)))) : Stack(children: [
        FlutterMap(
          options: MapOptions(initialCenter: center, initialZoom: _locations.isEmpty ? 7 : 12),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              key: ValueKey(_mapStyle),
              tileBuilder: _mapStyle == 0 ? darkModeTileBuilder : _mapStyle == 1 ? null : _blueTiles,
              userAgentPackageName: 'com.pokke.app',
              maxZoom: 19,
            ),
            Align(alignment: Alignment.centerRight, child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: LiquidGlass(
                borderRadius: BorderRadius.circular(24),
                child: IconButton(
                  tooltip: 'Estilo del mapa',
                  icon: const Icon(Icons.layers_outlined, color: Colors.white),
                  onPressed: () => setState(() => _mapStyle = (_mapStyle + 1) % 3),
                ),
              ),
            )),
            MarkerLayer(markers: [
              for (final row in _locations) Marker(
                point: LatLng((row['latitude'] as num).toDouble(), (row['longitude'] as num).toDouble()), width: 76, height: 76,
                child: GestureDetector(onTap: () => _showMapProfile(row), child: Column(children: [Container(width: 48, height: 48, decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xff25262c), border: Border.all(color: row['user_id'] == _uid ? const Color(0xffc6a5ff) : Colors.white, width: 2.5), boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 8, offset: Offset(0, 3))]), child: ClipOval(child: (( _profiles[row['user_id']]?['avatar_url'] ?? '').toString().isNotEmpty) ? Image.network((_profiles[row['user_id']]?['avatar_url'] ?? '').toString(), fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xff282832), child: Icon(Icons.person_outline, color: Colors.white70))) : const ColoredBox(color: Color(0xff282832), child: Icon(Icons.person_outline, color: Colors.white70)))), Container(margin: const EdgeInsets.only(top: 3), padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2), decoration: BoxDecoration(color: const Color(0xdd111217), borderRadius: BorderRadius.circular(10)), child: Text((_profiles[row['user_id']]?['username'] ?? (row['user_id'] == _uid ? 'Tú' : 'Amigo')).toString(), style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis))])),
              ),
            ]),
          ],
        ),
        if (_friendSky != null || _sky != null)
          Positioned.fill(child: IgnorePointer(child: WeatherFx(code: _friendSky?.code ?? _sky!.weatherCode, windKmh: _friendSky?.wind ?? _sky!.windKmh))),
        const Positioned(left: 8, top: 0, bottom: 0, child: Align(alignment: Alignment(-1, .7), child: Text('© OpenStreetMap', style: TextStyle(color: Colors.white54, fontSize: 9)))),
        Positioned(
          left: 12, right: 12, bottom: 12,
          child: SafeArea(top: false, child: _floating(Row(children: [
            const SizedBox(width: 16),
            Expanded(child: Text(_sharing ? 'Compartiendo ubicación' : 'Modo fantasma', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
            Switch(value: _sharing, onChanged: (on) => on ? _startSharing() : _stopSharing()),
            IconButton(tooltip: 'Privacidad', onPressed: _showPrivacySheet, icon: const Icon(Icons.tune_rounded, color: Colors.white)),
          ]))),
        ),
      ])),
        Positioned(
          left: 12, right: 12, top: 0,
          child: SafeArea(bottom: false, child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _floating(Row(children: [
              IconButton(tooltip: 'Atrás', onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20)),
              Expanded(child: Column(children: [
                const Text('Mapa', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                Text(_sky == null ? '${_locations.length} compartiendo' : '${_sky!.temperature.round()}° · ${_sky!.condition}',
                    style: const TextStyle(color: Colors.white60, fontSize: 11)),
              ])),
              IconButton(tooltip: 'Actualizar', onPressed: _load, icon: const Icon(Icons.refresh_rounded, color: Colors.white)),
            ])),
          )),
        ),
      ]),
    );
  }

  ChatWeather? _sky;

  Future<void> _loadSky() async {
    try {
      final sky = await ChatWeatherService.currentLocation();
      if (mounted) setState(() => _sky = sky);
    } catch (_) {}
  }

  Widget _floating(Widget child) => LiquidGlass(
        borderRadius: BorderRadius.circular(28),
        child: Material(
          type: MaterialType.transparency,
          child: SizedBox(height: 56, child: child),
        ),
      );
}
