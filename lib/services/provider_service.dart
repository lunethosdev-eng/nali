import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/spotify_service.dart';

/// Centralized music providers manager for Nali.
///
/// Phase 2 – Full providers system.
///
/// Mandatory rules:
/// - Supabase is ALWAYS the primary / default backend. It cannot be disabled.
/// - YouTube Music starts DISABLED by default.
/// - YouTube Music is only used after the user enables it in Settings → Proveedores.
/// - Spotify toggle is independent of the OAuth link (user can enable/disable catalog use).
/// - Preferences are persisted.
class ProviderService extends ChangeNotifier {
  ProviderService._();
  static final ProviderService instance = ProviderService._();

  // ── Persistence keys ──────────────────────────────────────────────
  static const _kYoutubeEnabled = 'provider_youtube_music_enabled';
  static const _kSpotifyEnabled = 'provider_spotify_enabled';
  static const _kSoundCloudEnabled = 'provider_soundcloud_enabled';
  static const _kAppleEnabled = 'provider_apple_music_enabled';
  static const _kDeezerEnabled = 'provider_deezer_enabled';
  static const _kInternetArchiveEnabled = 'provider_internet_archive_enabled';
  static const _kAppleTapPreview = 'provider_apple_music_tap_preview';
  static const _kDeezerTapPreview = 'provider_deezer_tap_preview';
  static const _kAudiusEnabled = 'provider_audius_enabled';
  static const _kJamendoEnabled = 'provider_jamendo_enabled';
  static const _kBandcampEnabled = 'provider_bandcamp_enabled';
  static const _kJamendoClientId = 'provider_jamendo_client_id';

  // ── State ─────────────────────────────────────────────────────────
  /// Supabase is always considered enabled. Primary music source of Nali.
  bool get supabaseEnabled => true;

  /// YouTube Music – OFF by default (mandatory).
  bool youtubeMusicEnabled = false;

  /// Spotify – user can enable/disable whether its results appear in search/home.
  /// Actual OAuth connection is handled by SpotifyService.
  bool spotifyEnabled = false;

  /// SoundCloud catalog. Stream resolver lives in the Supabase Edge Function.
  bool soundCloudEnabled = false;
  bool appleMusicEnabled = false;
  bool deezerEnabled = false;
  bool internetArchiveEnabled = false;
  bool appleMusicTapPreviewEnabled = true;
  bool deezerTapPreviewEnabled = true;
  bool audiusEnabled = false;
  bool jamendoEnabled = false;
  bool bandcampEnabled = false;
  String jamendoClientId = '';

  bool get isLoaded => _loaded;
  bool _loaded = false;

  // ── Load / Save ───────────────────────────────────────────────────
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    youtubeMusicEnabled = prefs.getBool(_kYoutubeEnabled) ?? false; // default OFF
    spotifyEnabled = prefs.getBool(_kSpotifyEnabled) ?? false;
    soundCloudEnabled = prefs.getBool(_kSoundCloudEnabled) ?? false;
    appleMusicEnabled = prefs.getBool(_kAppleEnabled) ?? false;
    deezerEnabled = prefs.getBool(_kDeezerEnabled) ?? false;
    internetArchiveEnabled = prefs.getBool(_kInternetArchiveEnabled) ?? false;
    appleMusicTapPreviewEnabled = prefs.getBool(_kAppleTapPreview) ?? true;
    deezerTapPreviewEnabled = prefs.getBool(_kDeezerTapPreview) ?? true;
    audiusEnabled = prefs.getBool(_kAudiusEnabled) ?? false;
    jamendoEnabled = prefs.getBool(_kJamendoEnabled) ?? false;
    bandcampEnabled = prefs.getBool(_kBandcampEnabled) ?? false;
    jamendoClientId = prefs.getString(_kJamendoClientId) ?? '';
    _loaded = true;
    notifyListeners();
  }

  Future<void> setAppleMusicTapPreviewEnabled(bool value) async {
    if (appleMusicTapPreviewEnabled == value) return;
    appleMusicTapPreviewEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAppleTapPreview, value);
    notifyListeners();
  }

  Future<void> setDeezerTapPreviewEnabled(bool value) async {
    if (deezerTapPreviewEnabled == value) return;
    deezerTapPreviewEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDeezerTapPreview, value);
    notifyListeners();
  }

  Future<void> setYoutubeMusicEnabled(bool value) async {
    if (youtubeMusicEnabled == value) return;
    youtubeMusicEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kYoutubeEnabled, value);
    notifyListeners();
  }

  Future<void> setSpotifyEnabled(bool value) async {
    if (spotifyEnabled == value) return;
    spotifyEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSpotifyEnabled, value);
    notifyListeners();
  }

  Future<void> setAppleMusicEnabled(bool value) async {
    if (appleMusicEnabled == value) return;
    appleMusicEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAppleEnabled, value);
    notifyListeners();
  }

  Future<void> setDeezerEnabled(bool value) async {
    if (deezerEnabled == value) return;
    deezerEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDeezerEnabled, value);
    notifyListeners();
  }

  Future<void> setSoundCloudEnabled(bool value) async {
    if (soundCloudEnabled == value) return;
    soundCloudEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSoundCloudEnabled, value);
    notifyListeners();
  }

  Future<void> setInternetArchiveEnabled(bool value) async {
    if (internetArchiveEnabled == value) return;
    internetArchiveEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kInternetArchiveEnabled, value);
    notifyListeners();
  }

  Future<void> setAudiusEnabled(bool value) async {
    if (audiusEnabled == value) return;
    audiusEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAudiusEnabled, value);
    notifyListeners();
  }

  Future<void> setJamendoEnabled(bool value) async {
    if (jamendoEnabled == value) return;
    jamendoEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kJamendoEnabled, value);
    notifyListeners();
  }

  Future<void> setBandcampEnabled(bool value) async {
    if (bandcampEnabled == value) return;
    bandcampEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBandcampEnabled, value);
    notifyListeners();
  }

  Future<void> setJamendoClientId(String value) async {
    jamendoClientId = value.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kJamendoClientId, jamendoClientId);
    notifyListeners();
  }


  // ── Queries ───────────────────────────────────────────────────────

  /// Providers that are currently allowed to be queried.
  /// Supabase is always first.
  List<String> get activeProviders {
    final list = <String>['supabase'];
    if (youtubeMusicEnabled) list.add('youtube_music');
    if (spotifyEnabled) list.add('spotify');
    if (soundCloudEnabled) list.add('soundcloud');
    if (appleMusicEnabled) list.add('apple_music');
    if (deezerEnabled) list.add('deezer');
    if (internetArchiveEnabled) list.add('internet_archive');
    if (audiusEnabled) list.add('audius');
    if (jamendoEnabled) list.add('jamendo');
    if (bandcampEnabled) list.add('bandcamp');
    return list;
  }

  /// Whether a specific provider should be queried right now.
  bool isEnabled(String providerId) {
    switch (providerId.toLowerCase()) {
      case 'supabase':
      case 'nali':
      case 'primary':
        return true;
      case 'youtube_music':
      case 'youtube':
      case 'ytm':
        return youtubeMusicEnabled;
      case 'spotify':
        return spotifyEnabled;
      case 'soundcloud':
        return soundCloudEnabled;
      case 'apple_music':
      case 'apple':
        return appleMusicEnabled;
      case 'deezer':
        return deezerEnabled;
      case 'internet_archive':
      case 'archive':
        return internetArchiveEnabled;
      case 'audius':
        return audiusEnabled;
      case 'jamendo':
        return jamendoEnabled;
      case 'bandcamp':
        return bandcampEnabled;
      default:
        return false;
    }
  }

  /// Human readable status for Settings UI.
  String statusText(String providerId, {String locale = 'es'}) {
    final en = locale == 'en';
    switch (providerId.toLowerCase()) {
      case 'supabase':
        return en ? 'Primary · always active' : 'Principal · siempre activo';
      case 'youtube_music':
      case 'youtube':
        if (youtubeMusicEnabled) {
          return en
              ? 'Active · results included in search'
              : 'Activo · resultados incluidos en búsqueda';
        }
        return en
            ? 'Disabled · catalog is not queried'
            : 'Desactivado · no se consulta su catálogo';
      case 'spotify':
        final linked = SpotifyService.instance.isLinked;
        if (spotifyEnabled && linked) {
          return en ? 'Active · connected' : 'Activo · conectado';
        }
        if (spotifyEnabled && !linked) {
          return en
              ? 'Enabled but not connected'
              : 'Activado pero no conectado';
        }
        if (!spotifyEnabled && linked) {
          return en
              ? 'Connected · catalog disabled'
              : 'Conectado · catálogo desactivado';
        }
        return en ? 'Disabled' : 'Desactivado';
      case 'soundcloud':
        return soundCloudEnabled
            ? (en
                ? 'Enabled · full tracks & MP3 download'
                : 'Activado · canciones completas y descarga MP3')
            : (en ? 'Disabled' : 'Desactivado');
      case 'apple_music':
      case 'apple':
        return appleMusicEnabled
            ? (en ? 'Active · official previews' : 'Activo · avances oficiales')
            : (en ? 'Disabled' : 'Desactivado');
      case 'deezer':
        return deezerEnabled
            ? (en
                ? 'Active · 30-second previews'
                : 'Activo · avances de 30 segundos')
            : (en ? 'Disabled' : 'Desactivado');
      case 'internet_archive':
      case 'archive':
        return internetArchiveEnabled
            ? (en
                ? 'Active · openly licensed audio'
                : 'Activo · audio con licencia abierta')
            : (en ? 'Disabled' : 'Desactivado');
      case 'audius':
        return audiusEnabled
            ? (en ? 'Active · full open streams' : 'Activo · streams abiertos completos')
            : (en ? 'Disabled' : 'Desactivado');
      case 'jamendo':
        return jamendoEnabled
            ? (en
                ? (jamendoClientId.isEmpty
                    ? 'Enabled · set Client ID'
                    : 'Active · Creative Commons')
                : (jamendoClientId.isEmpty
                    ? 'Activado · configura Client ID'
                    : 'Activo · Creative Commons'))
            : (en ? 'Disabled' : 'Desactivado');
      case 'bandcamp':
        return bandcampEnabled
            ? (en ? 'Active · paste track URLs' : 'Activo · pega URLs de tracks')
            : (en ? 'Disabled' : 'Desactivado');
      default:
        return '';
    }
  }

  /// Quick check used by Search / Home later.
  bool get shouldQueryYoutube => youtubeMusicEnabled;
  bool get shouldQuerySpotify => spotifyEnabled;
  bool get shouldQuerySoundCloud => soundCloudEnabled;
  bool get shouldQueryAppleMusic => appleMusicEnabled;
  bool get shouldQueryDeezer => deezerEnabled;
  bool get shouldQueryInternetArchive => internetArchiveEnabled;
  bool get shouldQueryAudius => audiusEnabled;
  bool get shouldQueryJamendo => jamendoEnabled;
  bool get shouldQueryBandcamp => bandcampEnabled;
  bool get shouldQuerySupabase => true;
}
