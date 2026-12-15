// Nali Plugin Store Service
// Communicates only with Supabase (RLS + Edge Functions).
// Never holds or exposes AI / Resend API keys.

import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/plugin_models.dart';

class PluginStoreService {
  PluginStoreService._();
  static final PluginStoreService instance = PluginStoreService._();

  SupabaseClient get _client => Supabase.instance.client;

  // ── Catalog ──────────────────────────────────────────────────────────────

  Future<List<PluginListing>> fetchFeatured({int limit = 10}) async {
    try {
      final res = await _client
          .from('plugins')
          .select()
          .eq('status', 'published')
          .eq('is_featured', true)
          .order('published_at', ascending: false)
          .limit(limit);
      return (res as List).map((e) => PluginListing.fromJson(Map<String, dynamic>.from(e))).toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<PluginListing>> fetchByCategory(PluginCategory category, {int limit = 30}) async {
    try {
      final res = await _client
          .from('plugins')
          .select()
          .eq('status', 'published')
          .eq('category', category.databaseKey)
          .order('download_count', ascending: false)
          .limit(limit);
      return (res as List).map((e) => PluginListing.fromJson(Map<String, dynamic>.from(e))).toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<PluginListing>> search(String query, {int limit = 30}) async {
    if (query.trim().isEmpty) return [];
    try {
      final res = await _client
          .from('plugins')
          .select()
          .eq('status', 'published')
          .ilike('name', '%${query.trim()}%')
          .limit(limit);
      return (res as List).map((e) => PluginListing.fromJson(Map<String, dynamic>.from(e))).toList();
    } catch (_) {
      return [];
    }
  }

  Future<PluginListing?> getPlugin(String id) async {
    try {
      final res = await _client.from('plugins').select().eq('id', id).maybeSingle();
      if (res == null) return null;
      return PluginListing.fromJson(Map<String, dynamic>.from(res));
    } catch (_) {
      return null;
    }
  }

  Future<List<PluginReview>> fetchReviews(String pluginId, {int limit = 20}) async {
    try {
      final res = await _client
          .from('plugin_reviews')
          .select()
          .eq('plugin_id', pluginId)
          .order('created_at', ascending: false)
          .limit(limit);
      return (res as List).map((e) => PluginReview.fromJson(Map<String, dynamic>.from(e))).toList();
    } catch (_) {
      return [];
    }
  }

  // ── Installations (local + remote) ───────────────────────────────────────

  Future<List<PluginListing>> fetchInstalled() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return [];
    try {
      final res = await _client
          .from('plugin_installations')
          .select('*, plugins(*)')
          .eq('user_id', userId)
          .eq('is_active', true);
      return (res as List).map((e) {
        final map = Map<String, dynamic>.from(e);
        final plugin = map['plugins'] as Map<String, dynamic>? ?? {};
        return PluginListing.fromJson({
          ...plugin,
          'is_installed': true,
          'installed_version': map['version'] as String?,
        });
      }).toList();
    } catch (_) {
      return [];
    }
  }

  /// Requests installation. Actual package download + verification happens
  /// through a controlled path (RPC + local verification of SHA-256).
  Future<bool> requestInstall(String pluginId) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return false;
    try {
      // Call secure RPC that increments downloads and returns signed package URL
      await _client.rpc('plugin_download', params: {'p_id': pluginId});
      // Local installation + permission grant would continue here
      // after package verification (not implemented in this skeleton).
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> uninstall(String pluginId) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return false;
    try {
      await _client
          .from('plugin_installations')
          .update({'is_active': false, 'uninstalled_at': DateTime.now().toIso8601String()})
          .eq('user_id', userId)
          .eq('plugin_id', pluginId);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── Developer Program ────────────────────────────────────────────────────

  Future<bool> isDeveloper() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return false;
    try {
      final res = await _client
          .from('plugin_developers')
          .select('id')
          .eq('user_id', userId)
          .eq('status', 'approved')
          .maybeSingle();
      return res != null;
    } catch (_) {
      return false;
    }
  }


  /// Aggregate statistics for the signed-in developer, read from published plugin rows.
  Future<Map<String, dynamic>> fetchDeveloperStats() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) throw StateError('Inicia sesión para ver estadísticas.');
    final developer = await _client.from('plugin_developers').select('id')
        .eq('user_id', userId).eq('status', 'approved').maybeSingle();
    if (developer == null) throw StateError('La cuenta no tiene acceso de desarrollador aprobado.');
    final rows = await _client.from('plugins')
        .select('id,name,status,download_count,average_rating,rating_count,updated_at')
        .eq('developer_id', developer['id']).order('updated_at', ascending: false);
    final plugins = (rows as List).map((e) => Map<String, dynamic>.from(e)).toList();
    int total(String key) => plugins.fold<int>(0, (sum, p) => sum + ((p[key] as num?)?.toInt() ?? 0));
    return {
      'plugin_count': plugins.length,
      'published_count': plugins.where((p) => p['status'] == 'published').length,
      'downloads': total('download_count'),
      'ratings': total('rating_count'),
      'plugins': plugins,
    };
  }

  /// Returns null on success, or an error message for the UI.
  Future<String?> applyAsDeveloper({
    required String publicName,
    required String email,
    required String intent,
    String? previousExperience,
  }) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      return 'Debes iniciar sesión con tu cuenta Nali.';
    }

    final payload = {
      'user_id': userId,
      'public_name': publicName,
      'email': email,
      'intent': intent,
      'previous_experience': previousExperience,
      'status': 'pending',
      'created_at': DateTime.now().toIso8601String(),
    };

    // 1) Preferred: dedicated Edge Function (service role + email).
    // Preserve the server error so the UI can show the actual configuration/RLS issue.
    String? edgeFunctionError;
    try {
      final res = await _client.functions.invoke('nali-developer-apply', body: {
        'public_name': publicName,
        'email': email,
        'intent': intent,
        'previous_experience': previousExperience,
      });
      if (res.status >= 200 && res.status < 300) {
        return null;
      }
      final data = res.data;
      edgeFunctionError = data is Map
          ? (data['error']?.toString() ?? data.toString())
          : (res.data?.toString() ?? 'HTTP ${res.status}');
    } catch (e) {
      edgeFunctionError = e.toString();
    }

    // 2) Direct table insert
    try {
      await _client.from('plugin_developer_applications').insert(payload);
      try {
        await _client.functions.invoke('nali-send-admin-notification', body: {
          'type': 'developer_application',
          'user_id': userId,
          'public_name': publicName,
          'summary': 'Nueva solicitud de desarrollador: $publicName ($email)\nIntent: $intent',
        });
      } catch (_) {}
      return null;
    } catch (e) {
      // 3) Last resort: notification-only edge function with full payload
      try {
        final res = await _client.functions.invoke('nali-send-admin-notification', body: {
          'type': 'developer_application',
          'user_id': userId,
          'public_name': publicName,
          'summary':
              'SOLICITUD DESARROLLADOR\nNombre: $publicName\nEmail: $email\nIntent: $intent\nExperiencia: ${previousExperience ?? "-"}\nUser: $userId',
        });
        if (res.status >= 200 && res.status < 300) {
          return null; // at least admin got the email
        }
      } catch (_) {}
      final server = edgeFunctionError == null ? '' : '\nEdge Function: $edgeFunctionError';
      return 'No se pudo registrar la solicitud. Revisa la migración SQL, el despliegue de nali-developer-apply y la variable SUPABASE_SERVICE_ROLE_KEY. Detalle: $e$server';
    }
  }

  /// Submit a plugin version for review → triggers Guardian analysis.
  Future<Map<String, dynamic>?> submitPluginForReview({
    required String pluginId,
    required String versionId,
    Map<String, dynamic>? manifest,
    List<String>? permissions,
    List<String>? capabilities,
    int? sizeBytes,
    String? sha256,
  }) async {
    try {
      // Mark as analyzing
      await _client.from('plugin_versions').update({
        'status': 'analyzing',
      }).eq('id', versionId);

      await _client.from('plugins').update({
        'status': 'analyzing',
      }).eq('id', pluginId);

      // Call Guardian
      final res = await _client.functions.invoke('nali-guardian-analyze', body: {
        'plugin_id': pluginId,
        'version_id': versionId,
        if (manifest != null) 'manifest': manifest,
        if (permissions != null) 'permissions': permissions,
        if (capabilities != null) 'capabilities': capabilities,
        'package_meta': {
          if (sizeBytes != null) 'size_bytes': sizeBytes,
          if (sha256 != null) 'sha256': sha256,
        },
      });

      if (res.status == 200 && res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // ── Saved / Follows ──────────────────────────────────────────────────────

  Future<void> toggleSaved(String pluginId) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    try {
      final existing = await _client
          .from('plugin_saved_items')
          .select('id')
          .eq('user_id', userId)
          .eq('plugin_id', pluginId)
          .maybeSingle();
      if (existing != null) {
        await _client.from('plugin_saved_items').delete().eq('id', existing['id']);
      } else {
        await _client.from('plugin_saved_items').insert({
          'user_id': userId,
          'plugin_id': pluginId,
        });
      }
    } catch (_) {}
  }
}
