import 'dart:typed_data';
import 'font_storage_stub.dart'
    if (dart.library.io) 'font_storage_io.dart' as font_storage;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/settings_service.dart';

class NaliFontOption {
  final String id;
  final String name;
  /// Rutas candidatas en el asset bundle (sin duplicar "assets/assets").
  final List<String> assetCandidates;
  final String family;
  const NaliFontOption(this.id, this.name, this.assetCandidates, this.family);

  String get asset => assetCandidates.first;
}

class FontManagerService {
  FontManagerService._();
  static final instance = FontManagerService._();
  final Set<String> _loadedFamilies = <String>{};

  static const options = <NaliFontOption>[
    NaliFontOption(
      'nothing-font-5x7.otf',
      'Nothing Font 5x7',
      [
        'assets/fonts/nothing-font-5x7.otf',
        'assets/fonts/nothing-font-5x7 (1).otf',
        'fonts/nothing-font-5x7.otf',
      ],
      'NaliNothing5x7',
    ),
    NaliFontOption(
      'Clamofte-4nB54.otf',
      'Clamofte',
      ['assets/fonts/Clamofte-4nB54.otf', 'fonts/Clamofte-4nB54.otf'],
      'NaliClamofte',
    ),
    NaliFontOption(
      'Rogbold-3llGM.otf',
      'Rogbold',
      ['assets/fonts/Rogbold-3llGM.otf', 'fonts/Rogbold-3llGM.otf'],
      'NaliRogbold',
    ),
    NaliFontOption(
      'Alkia.ttf',
      'Alkia',
      ['assets/fonts/Alkia.ttf', 'fonts/Alkia.ttf'],
      'NaliAlkia',
    ),
  ];

  Future<void> applySavedFont() async {
    final settings = SettingsService.instance;
    try {
      final custom = settings.customFontPath;
      if (custom != null && custom.isNotEmpty) {
        try {
          final bytes = await font_storage.readFont(custom);
          if (bytes != null) {
            final family =
                settings.fontFamily?.startsWith('NaliImported_') == true
                    ? settings.fontFamily!
                    : 'NaliImportedFont';
            await _loadBytes(family, bytes);
            settings.fontFamily = family;
            return;
          }
        } catch (e) {
          debugPrint('FontManager custom: $e');
        }
      }

      final option = options.firstWhere(
        (item) => item.id == settings.selectedFontId,
        orElse: () => options.first,
      );
      final data = await _loadFirstExisting(option.assetCandidates);
      if (data != null) {
        await _loadAssetFont(option.family, data);
        settings.fontFamily = option.family;
      } else {
        // Sin fuente embebida: seguir con la del sistema (no tumbar el boot).
        settings.fontFamily = null;
        debugPrint('FontManager: no asset found for ${option.id}');
      }
    } catch (e, st) {
      debugPrint('FontManager.applySavedFont: $e\n$st');
      settings.fontFamily = null;
    }
  }

  Future<ByteData?> _loadFirstExisting(List<String> candidates) async {
    for (final path in candidates) {
      try {
        return await rootBundle.load(path);
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  Future<bool> selectBuiltIn(NaliFontOption option) async {
    final settings = SettingsService.instance;
    settings.selectedFontId = option.id;
    settings.customFontPath = null;
    await applySavedFont();
    await settings.save();
    settings.notifyListeners();
    return settings.fontFamily == option.family;
  }

  Future<String?> importFont() async {
    try {
      // file_picker 12: FilePicker.pickFiles (ya no existe .platform)
      final dynamic result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['ttf', 'otf'],
        withData: true,
        allowMultiple: false,
      );
      if (result == null) return null;

      // Soporta FilePickerResult (.files) o List<PlatformFile>
      final List<dynamic> files = result is List
          ? List<dynamic>.from(result)
          : (result.files as List<dynamic>? ?? const []);
      if (files.isEmpty) return null;
      final picked = files.first;
      final bytes = await _readPlatformFileBytes(picked);
      if (bytes == null || bytes.isEmpty) {
        return 'No se pudieron leer los datos de la fuente.';
      }
      String? destination;
      try {
        final fileName = (picked.name ?? picked.path ?? 'font').toString();
        final safeFamily = fileName.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
        final family =
            'NaliImported_${safeFamily.isEmpty ? 'Font' : safeFamily}';
        await _loadBytes(family, bytes);
        destination =
            await font_storage.persistFont(fileName, Uint8List.fromList(bytes));
        final settings = SettingsService.instance;
        settings.fontFamily = family;
        settings.customFontPath = destination;
        settings.selectedFontId = 'custom:${fileName}';
        await settings.save();
        settings.notifyListeners();
        return null;
      } catch (error) {
        return 'El archivo no parece ser una fuente válida: $error';
      }
    } catch (e) {
      return 'No se pudo abrir el selector de archivos: $e';
    }
  }

  /// Compatible con file_picker 8–12 (bytes / path / xFile).
  Future<Uint8List?> _readPlatformFileBytes(dynamic picked) async {
    try {
      final dynamic d = picked;
      final dynamic b = d.bytes;
      if (b is Uint8List) return b;
      if (b is List<int>) return Uint8List.fromList(b);
      final path = d.path as String?;
      if (path != null && path.isNotEmpty && !kIsWeb) {
        // ignore: avoid_dynamic_calls
        final fileBytes = await font_storage.readFont(path);
        if (fileBytes != null) return Uint8List.fromList(fileBytes);
      }
    } catch (e) {
      debugPrint('FontManager bytes: $e');
    }
    return null;
  }

  Future<void> _loadAssetFont(String family, ByteData data) async {
    if (_loadedFamilies.contains(family)) return;
    final loader = FontLoader(family)..addFont(Future.value(data));
    await loader.load();
    _loadedFamilies.add(family);
  }

  Future<void> _loadBytes(String family, List<int> bytes) async {
    if (_loadedFamilies.contains(family)) return;
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    final loader = FontLoader(family)..addFont(Future.value(data));
    await loader.load();
    _loadedFamilies.add(family);
  }
}
