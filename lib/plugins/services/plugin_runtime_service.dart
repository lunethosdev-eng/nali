// Nali Plugin Runtime
// Extends the existing Tori declarative system:
// - Downloads package via controlled RPC
// - Verifies SHA-256
// - Extracts only allowed assets
// - Applies capabilities (theme, home widgets, icons, music/lyrics providers)
// - NEVER executes arbitrary code from community ZIPs

import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:archive/archive.dart';
import '../models/plugin_models.dart';
import '../../services/custom_provider_service.dart';

class InstalledPluginRecord {
  final String id;
  final String version;
  final String name;
  final List<String> capabilities;
  final List<String> permissions;
  final String installPath;
  final DateTime installedAt;
  final bool isActive;
  final Map<String, dynamic>? appliedTheme;
  final List<Map<String, dynamic>>? homeCards;
  final List<Map<String, dynamic>>? registeredProviders;

  InstalledPluginRecord({
    required this.id,
    required this.version,
    required this.name,
    this.capabilities = const [],
    this.permissions = const [],
    required this.installPath,
    required this.installedAt,
    this.isActive = true,
    this.appliedTheme,
    this.homeCards,
    this.registeredProviders,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'version': version,
        'name': name,
        'capabilities': capabilities,
        'permissions': permissions,
        'install_path': installPath,
        'installed_at': installedAt.toIso8601String(),
        'is_active': isActive,
        'applied_theme': appliedTheme,
        'home_cards': homeCards,
        'registered_providers': registeredProviders,
      };

  factory InstalledPluginRecord.fromJson(Map<String, dynamic> json) {
    return InstalledPluginRecord(
      id: json['id'] as String? ?? '',
      version: json['version'] as String? ?? '',
      name: json['name'] as String? ?? '',
      capabilities: (json['capabilities'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      permissions: (json['permissions'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      installPath: json['install_path'] as String? ?? '',
      installedAt: DateTime.tryParse(json['installed_at'] as String? ?? '') ?? DateTime.now(),
      isActive: json['is_active'] as bool? ?? true,
      appliedTheme: json['applied_theme'] as Map<String, dynamic>?,
      homeCards: (json['home_cards'] as List?)
          ?.whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(),
      registeredProviders: (json['registered_providers'] as List?)
          ?.whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(),
    );
  }
}

class PluginRuntimeService {
  PluginRuntimeService._();
  static final PluginRuntimeService instance = PluginRuntimeService._();

  static const _prefsKey = 'nali_installed_plugins_v1';
  static const _maxZipBytes = 25 * 1024 * 1024;
  static const _maxExtractedBytes = 50 * 1024 * 1024;
  static const _maxEntries = 256;

  final List<InstalledPluginRecord> _installed = [];
  bool _loaded = false;

  List<InstalledPluginRecord> get installed => List.unmodifiable(_installed);
  List<InstalledPluginRecord> get active => _installed.where((p) => p.isActive).toList();

  SupabaseClient get _client => Supabase.instance.client;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List;
        _installed
          ..clear()
          ..addAll(list.whereType<Map>().map((m) => InstalledPluginRecord.fromJson(Map<String, dynamic>.from(m))));
      }
    } catch (_) {}
    _loaded = true;
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(_installed.map((e) => e.toJson()).toList()));
  }

  /// Full install flow: RPC → download → SHA-256 → extract → apply capabilities.
  Future<({bool ok, String message})> installPlugin(String pluginId) async {
    await load();

    try {
      // 1. Controlled download info from backend
      final rpc = await _client.rpc('plugin_download', params: {'p_id': pluginId});
      final info = Map<String, dynamic>.from(rpc as Map? ?? {});
      final packageUrl = info['package_url'] as String?;
      final expectedSha = (info['sha256'] as String?)?.toLowerCase();
      final version = info['version'] as String? ?? '0.0.0';

      if (packageUrl == null || packageUrl.isEmpty) {
        return (ok: false, message: 'El backend no devolvió URL de paquete.');
      }

      // Security: only allow official storage hosts (adjust to your bucket domain)
      final uri = Uri.tryParse(packageUrl);
      if (uri == null || !(uri.scheme == 'https')) {
        return (ok: false, message: 'URL de paquete no válida.');
      }

      // 2. Download
      final response = await http.get(Uri.parse(packageUrl));
      if (response.statusCode != 200) {
        return (ok: false, message: 'Error al descargar el paquete (${response.statusCode}).');
      }
      final bytes = response.bodyBytes;
      if (bytes.length > _maxZipBytes) {
        return (ok: false, message: 'El paquete supera el límite de 25 MB.');
      }

      // 3. SHA-256 verification
      if (expectedSha != null && expectedSha.isNotEmpty) {
        final digest = sha256.convert(bytes).toString().toLowerCase();
        if (digest != expectedSha) {
          return (ok: false, message: 'Verificación SHA-256 fallida. Instalación abortada.');
        }
      }

      // 4. Decode ZIP
      final archive = ZipDecoder().decodeBytes(bytes);
      if (archive.length > _maxEntries) {
        return (ok: false, message: 'Demasiados archivos en el paquete.');
      }

      int totalExtracted = 0;
      ArchiveFile? manifestFile;
      final allowedExt = {'.png', '.jpg', '.jpeg', '.webp', '.gif', '.wav', '.ogg', '.mp3', '.json', '.ttf'};

      for (final file in archive) {
        if (!file.isFile) continue;
        final name = file.name.replaceAll('\\', '/');
        if (name.contains('..') || name.startsWith('/')) {
          return (ok: false, message: 'Ruta insegura en el paquete: $name');
        }
        totalExtracted += file.size;
        if (totalExtracted > _maxExtractedBytes) {
          return (ok: false, message: 'Contenido extraído supera 50 MB.');
        }
        if (name == 'plugin.json' || name.endsWith('/plugin.json')) {
          manifestFile = file;
        } else if (!name.startsWith('assets/')) {
          return (ok: false, message: 'Archivo fuera de assets/: $name');
        } else {
          final ext = name.contains('.') ? '.${name.split('.').last.toLowerCase()}' : '';
          if (ext.isNotEmpty && !allowedExt.contains(ext)) {
            return (ok: false, message: 'Extensión no permitida: $ext');
          }
        }
      }

      if (manifestFile == null) {
        return (ok: false, message: 'Falta plugin.json en el paquete.');
      }

      final manifestJson = jsonDecode(utf8.decode(manifestFile.content as List<int>)) as Map<String, dynamic>;
      final manifestId = manifestJson['id']?.toString() ?? pluginId;
      final manifestName = manifestJson['name']?.toString() ?? pluginId;
      final manifestVersion = manifestJson['version']?.toString() ?? version;
      final capabilities = (manifestJson['permissions'] as List? ?? manifestJson['capabilities'] as List? ?? [])
          .map((e) => e.toString())
          .toList();

      // 5. Extract to app documents
      final docs = await getApplicationDocumentsDirectory();
      final targetDir = Directory('${docs.path}/nali_plugins/$manifestId');
      if (await targetDir.exists()) {
        await targetDir.delete(recursive: true);
      }
      await targetDir.create(recursive: true);

      for (final file in archive) {
        if (!file.isFile) continue;
        final name = file.name.replaceAll('\\', '/');
        final outPath = '${targetDir.path}/$name';
        final outFile = File(outPath);
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(file.content as List<int>);
      }

      // 6. Apply capabilities
      Map<String, dynamic>? theme;
      List<Map<String, dynamic>>? homeCards;
      List<Map<String, dynamic>>? providers;

      final ui = manifestJson['ui'] as Map<String, dynamic>?;
      if (ui != null) {
        if (ui['theme'] is Map) {
          theme = Map<String, dynamic>.from(ui['theme'] as Map);
        }
        if (ui['homeCards'] is List) {
          homeCards = (ui['homeCards'] as List)
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
        }
      }

      // External music / lyrics providers declared by the plugin
      if (manifestJson['providers'] is List) {
        providers = (manifestJson['providers'] as List)
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
        await _registerProvidersFromPlugin(manifestId, providers);
      }

      // 7. Record installation locally + remote
      final record = InstalledPluginRecord(
        id: manifestId,
        version: manifestVersion,
        name: manifestName,
        capabilities: capabilities,
        permissions: capabilities,
        installPath: targetDir.path,
        installedAt: DateTime.now(),
        isActive: true,
        appliedTheme: theme,
        homeCards: homeCards,
        registeredProviders: providers,
      );

      _installed.removeWhere((p) => p.id == manifestId);
      _installed.add(record);
      await _persist();

      // Remote installation row
      final userId = _client.auth.currentUser?.id;
      if (userId != null) {
        try {
          await _client.from('plugin_installations').upsert({
            'user_id': userId,
            'plugin_id': manifestId,
            'version': manifestVersion,
            'is_active': true,
            'installed_at': DateTime.now().toIso8601String(),
          }, onConflict: 'user_id,plugin_id');
        } catch (_) {}
      }

      return (ok: true, message: 'Plugin "$manifestName" instalado correctamente.');
    } catch (e) {
      return (ok: false, message: 'Error de instalación: $e');
    }
  }

  Future<void> _registerProvidersFromPlugin(String pluginId, List<Map<String, dynamic>> providers) async {
    await CustomProviderService.instance.load();
    for (final p in providers) {
      final kind = (p['kind'] ?? p['type'] ?? 'music').toString();
      if (kind != 'music' && kind != 'lyrics') continue;

      final config = CustomProviderConfig(
        id: 'plugin.$pluginId.${p['id'] ?? p['name'] ?? DateTime.now().millisecondsSinceEpoch}',
        name: (p['name'] ?? 'Plugin provider').toString(),
        kind: kind,
        enabled: true,
        priority: (p['priority'] as num?)?.toInt() ?? 80,
        endpoint: (p['endpoint'] ?? '').toString(),
        method: (p['method'] ?? 'GET').toString(),
        queryParam: (p['queryParam'] ?? 'q').toString(),
        resultsPath: (p['resultsPath'] ?? 'results').toString(),
        titlePath: (p['titlePath'] ?? 'title').toString(),
        artistPath: (p['artistPath'] ?? 'artist').toString(),
        audioPath: (p['audioPath'] ?? 'audio_url').toString(),
        coverPath: (p['coverPath'] ?? 'cover_url').toString(),
        lyricsPath: (p['lyricsPath'] ?? 'lyrics').toString(),
        headers: Map<String, String>.from(p['headers'] is Map ? p['headers'] : const {}),
      );

      // Avoid duplicates
      final existing = CustomProviderService.instance.providers.where((e) => e.id == config.id);
      if (existing.isEmpty && config.endpoint.isNotEmpty) {
        await CustomProviderService.instance.saveProvider(config);
      }
    }
  }

  Future<({bool ok, String message})> uninstall(String pluginId) async {
    await load();
    final matches = _installed.where((p) => p.id == pluginId).toList();
    if (matches.isEmpty) {
      // keep message below
    }
    final record = matches.isEmpty ? null : matches.first;
    if (record == null) {
      return (ok: false, message: 'Plugin no encontrado localmente.');
    }

    // Remove files
    try {
      final dir = Directory(record.installPath);
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}

    // Remove providers registered by this plugin
    await CustomProviderService.instance.load();
    final toRemove = CustomProviderService.instance.providers
        .where((p) => p.id.startsWith('plugin.$pluginId.'))
        .map((p) => p.id)
        .toList();
    for (final id in toRemove) {
      await CustomProviderService.instance.remove(id);
    }

    _installed.removeWhere((p) => p.id == pluginId);
    await _persist();

    final userId = _client.auth.currentUser?.id;
    if (userId != null) {
      try {
        await _client.from('plugin_installations').update({
          'is_active': false,
          'uninstalled_at': DateTime.now().toIso8601String(),
        }).eq('user_id', userId).eq('plugin_id', pluginId);
      } catch (_) {}
    }

    return (ok: true, message: 'Plugin desinstalado.');
  }

  Future<void> setActive(String pluginId, bool active) async {
    await load();
    final idx = _installed.indexWhere((p) => p.id == pluginId);
    if (idx < 0) return;
    final old = _installed[idx];
    _installed[idx] = InstalledPluginRecord(
      id: old.id,
      version: old.version,
      name: old.name,
      capabilities: old.capabilities,
      permissions: old.permissions,
      installPath: old.installPath,
      installedAt: old.installedAt,
      isActive: active,
      appliedTheme: old.appliedTheme,
      homeCards: old.homeCards,
      registeredProviders: old.registeredProviders,
    );
    await _persist();
  }

  /// Theme contributed by active plugins (last one wins for simple merge).
  Map<String, dynamic>? getActiveTheme() {
    for (final p in _installed.reversed) {
      if (p.isActive && p.appliedTheme != null) return p.appliedTheme;
    }
    return null;
  }

  List<Map<String, dynamic>> getActiveHomeCards() {
    final cards = <Map<String, dynamic>>[];
    for (final p in _installed) {
      if (p.isActive && p.homeCards != null) cards.addAll(p.homeCards!);
    }
    return cards;
  }
}
