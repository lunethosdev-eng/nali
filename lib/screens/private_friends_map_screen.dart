import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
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
  bool _loading = true;
  String? _error;
  String? get _uid => _db.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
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
      for (final row in links) {
        final other = row['requester_id'] == _uid ? row['addressee_id'] : row['requester_id'];
        if (other is String) ids.add(other);
      }
      final profiles = ids.isEmpty ? <dynamic>[] : await _db.from('profiles').select('id,username,display_name,avatar_url').inFilter('id', ids.toList());
      _friends = profiles.map((e) => Map<String, dynamic>.from(e)).toList();
      _profiles = {for (final p in _friends) p['id'].toString(): p};
      final own = await _db.from('friend_locations').select('share_mode,allowed_friend_ids,sharing_enabled').eq('user_id', _uid!).maybeSingle();
      _hasLocationRow = own != null;
      if (own != null) {
        _shareMode = (own['share_mode'] ?? 'selected').toString();
        _allowedFriendIds = ((own['allowed_friend_ids'] as List?) ?? const []).map((e) => e.toString()).toSet();
        _sharing = own['sharing_enabled'] == true;
      }
      await _loadLocations();
      if (_sharing) await _resumeForegroundSharing();
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo cargar el mapa privado: $e');
    } finally { if (mounted) setState(() => _loading = false); }
  }

  Future<void> _loadLocations() async {
    try {
      final rows = await _db.from('friend_locations').select('user_id,latitude,longitude,sharing_enabled,share_mode,allowed_friend_ids,updated_at').eq('sharing_enabled', true);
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
        'share_music': false,
        'share_battery': false,
        'battery_percent': null,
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
      await _db.from('friend_locations').update({'share_mode': _shareMode, 'allowed_friend_ids': _allowedFriendIds.toList(), 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('user_id', uid);
      if (mounted) _message('Privacidad actualizada.');
      await _loadLocations();
      if (_sharing) await _resumeForegroundSharing();
    } catch (e) { if (mounted) _message('No se pudo guardar la privacidad: $e'); }
  }

  void _message(String value) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value))); }

  @override
  Widget build(BuildContext context) {
    final fallback = LatLng(13.7942, -88.8965);
    final first = _locations.isNotEmpty ? LatLng((_locations.first['latitude'] as num).toDouble(), (_locations.first['longitude'] as num).toDouble()) : fallback;
    final center = _myPosition != null ? LatLng(_myPosition!.latitude, _myPosition!.longitude) : first;
    return Scaffold(
      backgroundColor: const Color(0xff0b0b0e),
      appBar: AppBar(backgroundColor: const Color(0xff0b0b0e), foregroundColor: Colors.white, title: const Text('Mapa privado'), actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
      body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: const TextStyle(color: Colors.white70)))) : Column(children: [
        Expanded(child: Stack(children: [FlutterMap(
          options: MapOptions(initialCenter: center, initialZoom: _locations.isEmpty ? 7 : 12),
          children: [
            TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.pokke.app'),
            MarkerLayer(markers: [
              for (final row in _locations) Marker(
                point: LatLng((row['latitude'] as num).toDouble(), (row['longitude'] as num).toDouble()), width: 58, height: 58,
                child: Column(children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xff24242b),
                      shape: BoxShape.circle,
                      border: Border.all(color: row['user_id'] == _uid ? const Color(0xffe8a0c0) : Colors.white, width: 2),
                    ),
                    child: ClipOval(
                      child: ((_profiles[row['user_id']]?['avatar_url'] ?? '').toString().startsWith('http'))
                          ? Image.network(
                              _profiles[row['user_id']]['avatar_url'].toString(),
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const Icon(Icons.person_outline_rounded, color: Colors.white70),
                            )
                          : const Icon(Icons.person_outline_rounded, color: Colors.white70),
                    ),
                  ),
                  Text((_profiles[row['user_id']]?['username'] ?? (row['user_id'] == _uid ? 'Tú' : 'Amigo')).toString(), style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
                ]),
              ),
            ]),
          ],
        ), Positioned(left: 8, bottom: 8, child: Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3), color: Colors.black54, child: const Text('© OpenStreetMap contributors', style: TextStyle(color: Colors.white70, fontSize: 10))))])),
        Container(color: const Color(0xff17171d), padding: const EdgeInsets.fromLTRB(16, 12, 16, 18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [const Expanded(child: Text('Compartir mi ubicación', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16))), Switch(value: _sharing, onChanged: (enabled) => enabled ? _startSharing() : _stopSharing())]),
          const Text('Solo se actualiza mientras esta pantalla está abierta. No se activa el seguimiento en segundo plano.', style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.35)),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(value: _shareMode, dropdownColor: const Color(0xff25252d), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Quién puede ver mi ubicación', labelStyle: TextStyle(color: Colors.white54)), items: const [DropdownMenuItem(value: 'selected', child: Text('Solo amigos seleccionados')), DropdownMenuItem(value: 'all_friends', child: Text('Todos mis amigos'))], onChanged: (v) => setState(() => _shareMode = v ?? 'selected')),
          if (_shareMode == 'selected') ...[
            const SizedBox(height: 6),
            SizedBox(height: 108, child: ListView(children: _friends.map((friend) { final id = friend['id'].toString(); return CheckboxListTile(dense: true, value: _allowedFriendIds.contains(id), activeColor: const Color(0xffe8a0c0), title: Text('@${friend['username'] ?? 'usuario'}', style: const TextStyle(color: Colors.white, fontSize: 13)), onChanged: (v) => setState(() { if (v == true) { _allowedFriendIds.add(id); } else { _allowedFriendIds.remove(id); } })); }).toList())),
          ],
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: _savePrivacy, child: const Text('Guardar privacidad'))),
        ])),
      ]),
    );
  }
}
