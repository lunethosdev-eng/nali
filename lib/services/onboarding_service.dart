import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Estado de onboarding / primera vez de Pokke.
class OnboardingService extends ChangeNotifier {
  OnboardingService._();
  static final instance = OnboardingService._();

  static const _kDone = 'pokke_onboarding_done_v1';
  static const _kData = 'pokke_onboarding_data_v1';

  bool done = false;
  bool loaded = false;

  // Registration / profile draft
  String username = '';
  String nickname = '';
  String? profilePath;
  String? bannerPath;
  String gender = ''; // hombre | chica | otro
  List<String> favoriteArtists = [];
  String themeMode = 'system'; // dark | light | system
  int accentColor = 0xfffc3c44;
  bool liquidGlass = true;
  int glassTint = 0x33ffffff;
  bool experimental = false;
  List<String> stickerPaths = [];
  Map<String, bool> providers = {
    'youtube_music': true,
    'soundcloud': false,
    'spotify': false,
    'deezer': true,
    'apple_music': false,
  };

  Future<void> load() async {
    if (loaded) return;
    final p = await SharedPreferences.getInstance();
    done = p.getBool(_kDone) ?? false;
    final raw = p.getString(_kData);
    if (raw != null) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        username = (m['username'] ?? '').toString();
        nickname = (m['nickname'] ?? '').toString();
        profilePath = m['profilePath'] as String?;
        bannerPath = m['bannerPath'] as String?;
        gender = (m['gender'] ?? '').toString();
        favoriteArtists = (m['favoriteArtists'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            [];
        themeMode = (m['themeMode'] ?? 'system').toString();
        accentColor = (m['accentColor'] as num?)?.toInt() ?? 0xfffc3c44;
        liquidGlass = m['liquidGlass'] as bool? ?? true;
        glassTint = (m['glassTint'] as num?)?.toInt() ?? 0x33ffffff;
        experimental = m['experimental'] as bool? ?? false;
        stickerPaths = (m['stickerPaths'] as List?)?.map((e) => e.toString()).toList() ?? [];
        if (m['providers'] is Map) {
          providers = Map<String, bool>.from(
            (m['providers'] as Map).map((k, v) => MapEntry(k.toString(), v == true)),
          );
        }
      } catch (_) {}
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> _persistDraft() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(
      _kData,
      jsonEncode({
        'username': username,
        'nickname': nickname,
        'profilePath': profilePath,
        'bannerPath': bannerPath,
        'gender': gender,
        'favoriteArtists': favoriteArtists,
        'themeMode': themeMode,
        'accentColor': accentColor,
        'liquidGlass': liquidGlass,
        'glassTint': glassTint,
        'experimental': experimental,
        'providers': providers,
        'stickerPaths': stickerPaths,
      }),
    );
  }

  Future<void> saveDraft() => _persistDraft();

  Future<void> complete() async {
    await _persistDraft();
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kDone, true);
    done = true;
    notifyListeners();
  }

  Future<void> skip() async {
    done = true;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kDone, true);
    notifyListeners();
  }

  Future<void> reset() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_kDone);
    await p.remove(_kData);
    done = false;
    loaded = false;
    await load();
  }
}
