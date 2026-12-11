import 'package:flutter/foundation.dart';
import 'package:nali/services/native_preferences_bridge.dart';
import 'package:nali/services/settings_service.dart';

/// Preferences + resolution helpers for animated Canvas / covers.
/// Preferences persist via SharedPreferences + optional native bridge.
class CanvasService extends ChangeNotifier {
  CanvasService._();
  static final instance = CanvasService._();

  bool appleMusic = false;
  bool spotify = false;
  bool external = true;
  bool repeat = false;
  bool animatedCovers = true;
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final values = await NativePreferencesBridge.instance.loadCanvasSettings();
      appleMusic = values['appleMusic'] ?? false;
      spotify = values['spotify'] ?? false;
      external = values['external'] ?? true;
      repeat = values['repeat'] ?? false;
      animatedCovers = values['animatedCovers'] ?? true;
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  Future<void> set(String key, bool enabled) async {
    switch (key) {
      case 'appleMusic':
        appleMusic = enabled;
        break;
      case 'spotify':
        spotify = enabled;
        break;
      case 'external':
        external = enabled;
        break;
      case 'repeat':
        repeat = enabled;
        break;
      case 'animatedCovers':
        animatedCovers = enabled;
        break;
    }
    notifyListeners();
    try {
      await NativePreferencesBridge.instance.setCanvasSetting(key, enabled);
    } catch (e) {
      debugPrint('canvas set: $e');
    }
  }

  /// Best canvas / motion URL for the current song map.
  String? resolveMediaUrl(Map<String, dynamic>? song) {
    if (song == null) return null;
    final candidates = <String>[];
    void add(dynamic v) {
      final s = v?.toString() ?? '';
      if (s.startsWith('http')) candidates.add(s);
    }

    if (appleMusic) {
      add(song['apple_canvas_url']);
      add(song['canvas_url']);
    }
    if (spotify) {
      add(song['spotify_canvas_url']);
      add(song['canvas_url']);
    }
    if (external) {
      add(song['motion_url']);
      add(song['video_url']);
      add(song['animated_cover_url']);
      add(song['canvas_url']);
    }
    if (animatedCovers) {
      add(song['animated_cover_url']);
      add(song['gif_url']);
    }

    for (final u in candidates) {
      final lower = u.toLowerCase();
      if (lower.endsWith('.mp4') ||
          lower.endsWith('.webm') ||
          lower.endsWith('.gif') ||
          lower.contains('canvas') ||
          lower.contains('motion')) {
        return u;
      }
    }
    return candidates.isEmpty ? null : candidates.first;
  }

  bool get anyEnabled =>
      appleMusic || spotify || external || animatedCovers;
}
