// Nali Guardian client — talks only to Edge Functions

import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/plugin_models.dart';

class PluginGuardianService {
  PluginGuardianService._();
  static final PluginGuardianService instance = PluginGuardianService._();

  SupabaseClient get _client => Supabase.instance.client;

  /// Calls nali-guardian-analyze Edge Function.
  /// Returns structured risk report. Never receives API keys.
  Future<Map<String, dynamic>?> analyzePlugin({
    required String pluginId,
    String? versionId,
    Map<String, dynamic>? manifest,
    List<String>? permissions,
    List<String>? capabilities,
    int? sizeBytes,
    int? fileCount,
    String? sha256,
  }) async {
    try {
      final res = await _client.functions.invoke(
        'nali-guardian-analyze',
        body: {
          'plugin_id': pluginId,
          if (versionId != null) 'version_id': versionId,
          if (manifest != null) 'manifest': manifest,
          if (permissions != null) 'permissions': permissions,
          if (capabilities != null) 'capabilities': capabilities,
          'package_meta': {
            if (sizeBytes != null) 'size_bytes': sizeBytes,
            if (fileCount != null) 'file_count': fileCount,
            if (sha256 != null) 'sha256': sha256,
          },
        },
      );
      if (res.status != 200) return null;
      return Map<String, dynamic>.from(res.data as Map);
    } catch (_) {
      return null;
    }
  }

  Future<SecurityScanResult?> latestScan(String versionId) async {
    try {
      final res = await _client
          .from('plugin_security_scans')
          .select()
          .eq('plugin_version_id', versionId)
          .order('scanned_at', ascending: false)
          .limit(1)
          .maybeSingle();
      if (res == null) return null;
      return SecurityScanResult.fromJson(Map<String, dynamic>.from(res));
    } catch (_) {
      return null;
    }
  }
}
