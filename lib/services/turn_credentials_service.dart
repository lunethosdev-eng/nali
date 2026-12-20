import 'package:supabase_flutter/supabase_flutter.dart';

/// Fetches short-lived TURN credentials through the authenticated Supabase
/// Edge Function. The Turnix API token must never be stored in the app.
class TurnCredentialsService {
  TurnCredentialsService._();
  static final TurnCredentialsService instance = TurnCredentialsService._();

  DateTime? _expiresAt;
  List<Map<String, dynamic>>? _cached;
  String? _cacheScope;

  Future<List<Map<String, dynamic>>> getIceServers({
    String? room,
    String? peerUserId,
    bool forceRefresh = false,
  }) async {
    final now = DateTime.now().toUtc();
    final scope = '${room ?? 'default'}:${peerUserId ?? 'any'}';
    if (_cacheScope != scope) { _cached = null; _expiresAt = null; _cacheScope = scope; }
    if (!forceRefresh && _cached != null && _expiresAt != null &&
        _expiresAt!.isAfter(now.add(const Duration(minutes: 2)))) {
      return List<Map<String, dynamic>>.unmodifiable(_cached!);
    }

    // The deployed Edge Function's URL slug is `rapid-api`; its dashboard name
    // is `nali-turn-credentials`. Functions.invoke must use the deployed slug.
    final response = await Supabase.instance.client.functions.invoke(
      'rapid-api',
      body: {
        if (room != null) 'room': room,
        if (peerUserId != null) 'receiver_client': peerUserId,
      },
    );
    if (response.status < 200 || response.status >= 300) {
      throw StateError('No se pudieron obtener credenciales TURN (${response.status}).');
    }
    final body = response.data;
    if (body is! Map || body['iceServers'] is! List) {
      throw StateError('Respuesta TURN inválida.');
    }

    final servers = <Map<String, dynamic>>[];
    for (final raw in body['iceServers'] as List) {
      if (raw is! Map) continue;
      final urls = raw['urls'];
      if (urls == null) continue;
      servers.add({
        'urls': urls,
        if (raw['username'] != null) 'username': raw['username'].toString(),
        if (raw['credential'] != null) 'credential': raw['credential'].toString(),
      });
    }
    if (servers.isEmpty) throw StateError('El proveedor no devolvió servidores ICE.');

    final expiry = DateTime.tryParse(body['expiresAt']?.toString() ?? '');
    _cached = servers;
    _expiresAt = expiry ?? now.add(const Duration(minutes: 55));
    return List<Map<String, dynamic>>.unmodifiable(servers);
  }

  void clear() {
    _cached = null;
    _expiresAt = null;
    _cacheScope = null;
  }
}
